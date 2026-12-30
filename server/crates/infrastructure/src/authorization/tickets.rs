//! Atomic named ticket operations, immutable rounds/lines/units, and presets (OPS-01).

use pos_application::{
    authentication::AuthError,
    authorization::{Capability, Decision, Role},
    catalog::{MAX_LAK, SaleRoute},
    tickets::{
        AppendRoundInput, CommittedLineReceipt, CreatePresetInput, CreateTicketInput,
        DuplicateTicketConflict, MAX_PRESETS_PER_STORE, NormalizedOrderItem, ProductionSummary,
        RenameTicketInput, TicketError, TicketNamePreset, TicketPage, TicketRenameReceipt,
        TicketResult, TicketRoundReceipt, TicketStatusFilter, TicketSummary, UpdatePresetInput,
        checked_add_lak, checked_line_total_lak, normalize_search_query, normalize_ticket_name,
        short_id, validate_preset_fields, validate_round_items,
    },
};
use serde::{Deserialize, Serialize, de::DeserializeOwned};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use uuid::Uuid;

use super::{StoreAuthorization, Target, unavailable};

mod checkout;
mod finance;
mod mutations;
pub mod production;
mod transfer_allocations;
mod transfers;

const TICKET_COMMAND_LOCK_SEED: i64 = 2026122901;
const TICKET_NAME_LOCK_SEED: i64 = 2026122902;
const PRESET_LOCK_SEED: i64 = 2026122903;

const TICKET_EVENT_AUDIENCE: &str = r#"{"roles":["OWNER","STAFF"],"capability":"ticket.read_all"}"#;

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct OrderUnitDetail {
    pub unit_id: Uuid,
    pub unit_no: i32,
    pub current_ticket_id: Uuid,
    pub allocated_here: bool,
    pub voided_at: Option<String>,
    pub void_reason: Option<String>,
    pub production_status: Option<String>,
    pub production_job_id: Option<Uuid>,
    pub production_job_version: Option<i64>,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct OrderLineDetail {
    pub line_id: Uuid,
    pub product_id: Uuid,
    pub product_name: String,
    pub sku: String,
    pub quantity: i32,
    pub unit_price_lak: i64,
    pub station_id: Option<Uuid>,
    pub tax_snapshot: Value,
    pub modifiers_snapshot: Value,
    pub note: Option<String>,
    pub units: Vec<OrderUnitDetail>,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct TicketRoundDetail {
    pub round_id: Uuid,
    pub origin_ticket_id: Uuid,
    pub round_no: i32,
    pub actor_id: Uuid,
    pub command_id: Uuid,
    pub created_at: String,
    pub lines: Vec<OrderLineDetail>,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct TicketDetail {
    pub ticket_id: Uuid,
    pub short_id: String,
    pub name: String,
    pub status: String,
    pub bill_requested: bool,
    pub version: i64,
    pub opened_by: Uuid,
    pub opened_at: String,
    pub closed_at: Option<String>,
    pub merged_into_id: Option<Uuid>,
    pub active_unit_count: i64,
    pub gross_total_lak: i64,
    pub production_summary: ProductionSummary,
    pub rounds: Vec<TicketRoundDetail>,
}

struct PreparedLine {
    line_id: Uuid,
    product_id: Uuid,
    product_name: String,
    sku: String,
    quantity: u32,
    unit_price_lak: i64,
    station_id: Option<Uuid>,
    tax_snapshot: Value,
    modifiers_snapshot: Value,
    note: Option<String>,
    unit_ids: Vec<Uuid>,
}

type PresetTuple = (Uuid, String, i32, bool, i64);
type TicketHeaderTuple = (
    Uuid,
    String,
    String,
    bool,
    i64,
    Uuid,
    String,
    Option<String>,
    Option<Uuid>,
);

fn preset_from_tuple(row: PresetTuple) -> TicketNamePreset {
    TicketNamePreset {
        id: row.0,
        name: row.1,
        sort_order: row.2,
        active: row.3,
        version: row.4,
    }
}

impl StoreAuthorization<'_> {
    pub async fn create_ticket(
        &mut self,
        input: CreateTicketInput,
        request_id: Uuid,
    ) -> TicketResult<TicketRoundReceipt> {
        if input.command_id.is_nil() || input.ticket_id.is_nil() || input.catalog_version < 1 {
            return Err(AuthError::InvalidRequest.into());
        }
        let name = normalize_ticket_name(&input.name)?;
        let items = validate_round_items(&input.items)?;
        self.require_ticket_capability(Capability::TicketCreate)
            .await?;

        let action = "ticket.create";
        let hash = request_hash(&(
            input.ticket_id,
            &name,
            input.allow_duplicate_name,
            input.catalog_version,
            &items,
        ))?;
        if let Some(replayed) = self
            .lock_and_replay::<TicketRoundReceipt>(input.command_id, action, &hash)
            .await?
        {
            self.require_ticket_capability(Capability::TicketCreate)
                .await?;
            return Ok(replayed);
        }

        // Guard duplicate active names per store before checking or inserting.
        self.lock_store_ticket_names().await?;
        let exists: bool = sqlx::query_scalar(
            "SELECT EXISTS (SELECT 1 FROM pos.tickets WHERE (tenant_id, store_id, id) = ($1, $2, $3))",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(input.ticket_id)
        .fetch_one(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        if exists {
            return Err(TicketError::VersionConflict);
        }
        self.ensure_disambiguated_active_name(
            &name,
            None,
            input.allow_duplicate_name.then_some(input.ticket_id),
        )
        .await?;

        let (prepared, added_unit_count, added_total_lak) = self
            .prepare_order_lines(input.catalog_version, &items)
            .await?;

        sqlx::query(
            "INSERT INTO pos.tickets (tenant_id, store_id, id, name, normalized_name, status, bill_requested, version, opened_by)
             VALUES ($1, $2, $3, $4, lower(btrim($4)), 'OPEN', false, 1, $5)",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(input.ticket_id)
        .bind(&name)
        .bind(self.actor.membership_id)
        .execute(self.tx.as_mut())
        .await
        .map_err(ticket_write_error)?;

        let round_id = Uuid::new_v4();
        let line_receipts = self
            .insert_round_lines_units(input.ticket_id, round_id, 1, input.command_id, prepared)
            .await?;
        let production_events = self.enqueue_round_jobs(round_id).await?;

        let short = short_id(input.ticket_id);
        self.insert_audit(
            "ticket.created",
            "ticket",
            Some(input.ticket_id),
            request_id,
            None,
            json!({
                "short_id": short,
                "name": name,
                "status": "OPEN",
                "version": 1,
                "round_id": round_id,
                "round_no": 1,
                "added_unit_count": added_unit_count,
                "added_total_lak": added_total_lak,
            }),
        )
        .await?;

        let event_cursor = self
            .append_ticket_event(
                "ticket.created",
                input.ticket_id,
                1,
                json!({
                    "ticket_id": input.ticket_id,
                    "short_id": short,
                    "name": name,
                    "round_id": round_id,
                    "round_no": 1,
                    "added_unit_count": added_unit_count,
                    "ticket_total_lak": added_total_lak,
                }),
            )
            .await?;
        self.append_station_stream(&production_events).await?;

        let receipt = TicketRoundReceipt {
            status: "committed".to_owned(),
            ticket_id: input.ticket_id,
            short_id: short,
            name,
            ticket_status: "OPEN".to_owned(),
            ticket_version: 1,
            bill_requested: false,
            round_id,
            round_no: 1,
            lines: line_receipts,
            added_unit_count,
            added_total_lak,
            ticket_total_lak: added_total_lak,
            production_jobs_created: u32::try_from(production_events.len())
                .map_err(|_| AuthError::Unavailable)?,
            event_cursor,
        };
        self.record_command(input.command_id, action, &hash, &receipt)
            .await?;
        self.require_ticket_capability(Capability::TicketCreate)
            .await?;
        Ok(receipt)
    }

    pub async fn append_ticket_round(
        &mut self,
        ticket_id: Uuid,
        input: AppendRoundInput,
        request_id: Uuid,
    ) -> TicketResult<TicketRoundReceipt> {
        if input.command_id.is_nil()
            || ticket_id.is_nil()
            || input.expected_version < 1
            || input.catalog_version < 1
        {
            return Err(AuthError::InvalidRequest.into());
        }
        let items = validate_round_items(&input.items)?;
        self.require_ticket_capability(Capability::TicketAppend)
            .await?;

        let action = "ticket.append_round";
        let hash = request_hash(&(
            ticket_id,
            input.expected_version,
            input.catalog_version,
            &items,
        ))?;
        if let Some(replayed) = self
            .lock_and_replay::<TicketRoundReceipt>(input.command_id, action, &hash)
            .await?
        {
            self.require_ticket_capability(Capability::TicketAppend)
                .await?;
            return Ok(replayed);
        }

        let locked: Option<(String, String, bool, i64)> = sqlx::query_as(
            "SELECT name, status, bill_requested, version
             FROM pos.tickets
             WHERE (tenant_id, store_id, id) = ($1, $2, $3)
             FOR UPDATE",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(ticket_id)
        .fetch_optional(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        let (name, status, prev_bill_requested, current_version) =
            locked.ok_or(TicketError::NotFound)?;

        if status == "CHECKOUT" {
            return Err(TicketError::TicketLocked);
        }
        if status != "OPEN" || input.expected_version > current_version {
            return Err(TicketError::VersionConflict);
        }
        if input.expected_version < current_version
            && !self
                .can_append_from_stale_version(ticket_id, input.expected_version, current_version)
                .await?
        {
            return Err(TicketError::VersionConflict);
        }

        let (prepared, added_unit_count, added_total_lak) = self
            .prepare_order_lines(input.catalog_version, &items)
            .await?;

        let existing_total: i64 = sqlx::query_scalar(
            "SELECT COALESCE(SUM(ol.unit_price), 0)::bigint
             FROM pos.order_units u
             JOIN pos.order_lines ol
               ON (ol.tenant_id, ol.store_id, ol.id) = (u.tenant_id, u.store_id, u.order_line_id)
             WHERE (u.tenant_id, u.store_id, u.current_ticket_id) = ($1, $2, $3)
               AND u.voided_at IS NULL",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(ticket_id)
        .fetch_one(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        let ticket_total_lak = checked_add_lak(existing_total, added_total_lak)?;

        let next_round_no: i32 = sqlx::query_scalar(
            "SELECT COALESCE(MAX(round_no), 0) + 1
             FROM pos.order_rounds
             WHERE (tenant_id, store_id, origin_ticket_id) = ($1, $2, $3)",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(ticket_id)
        .fetch_one(self.tx.as_mut())
        .await
        .map_err(unavailable)?;

        let next_version = current_version
            .checked_add(1)
            .filter(|v| *v <= MAX_LAK)
            .ok_or(AuthError::InvalidRequest)?;

        sqlx::query(
            "UPDATE pos.tickets
             SET version = $4, bill_requested = false
             WHERE (tenant_id, store_id, id) = ($1, $2, $3)",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(ticket_id)
        .bind(next_version)
        .execute(self.tx.as_mut())
        .await
        .map_err(ticket_write_error)?;

        let round_id = Uuid::new_v4();
        let line_receipts = self
            .insert_round_lines_units(
                ticket_id,
                round_id,
                next_round_no,
                input.command_id,
                prepared,
            )
            .await?;
        let production_events = self.enqueue_round_jobs(round_id).await?;

        let short = short_id(ticket_id);
        self.insert_audit(
            "ticket.round_appended",
            "ticket",
            Some(ticket_id),
            request_id,
            Some(json!({
                "version": current_version,
                "bill_requested": prev_bill_requested,
            })),
            json!({
                "version": next_version,
                "bill_requested": false,
                "round_id": round_id,
                "round_no": next_round_no,
                "added_unit_count": added_unit_count,
                "added_total_lak": added_total_lak,
            }),
        )
        .await?;

        let event_cursor = self
            .append_ticket_event(
                "ticket.updated",
                ticket_id,
                next_version,
                json!({
                    "change": "round_appended",
                    "ticket_id": ticket_id,
                    "short_id": short,
                    "round_id": round_id,
                    "round_no": next_round_no,
                    "added_unit_count": added_unit_count,
                    "ticket_total_lak": ticket_total_lak,
                    "bill_requested": false,
                }),
            )
            .await?;
        self.append_station_stream(&production_events).await?;

        let receipt = TicketRoundReceipt {
            status: "committed".to_owned(),
            ticket_id,
            short_id: short,
            name,
            ticket_status: "OPEN".to_owned(),
            ticket_version: next_version,
            bill_requested: false,
            round_id,
            round_no: next_round_no,
            lines: line_receipts,
            added_unit_count,
            added_total_lak,
            ticket_total_lak,
            production_jobs_created: u32::try_from(production_events.len())
                .map_err(|_| AuthError::Unavailable)?,
            event_cursor,
        };
        self.record_command(input.command_id, action, &hash, &receipt)
            .await?;
        self.require_ticket_capability(Capability::TicketAppend)
            .await?;
        Ok(receipt)
    }

    pub async fn rename_ticket(
        &mut self,
        ticket_id: Uuid,
        input: RenameTicketInput,
        request_id: Uuid,
    ) -> TicketResult<TicketRenameReceipt> {
        if input.command_id.is_nil() || ticket_id.is_nil() || input.expected_version < 1 {
            return Err(AuthError::InvalidRequest.into());
        }
        let name = normalize_ticket_name(&input.name)?;
        self.require_ticket_capability(Capability::TicketRename)
            .await?;

        let action = "ticket.rename";
        let hash = request_hash(&(
            ticket_id,
            input.expected_version,
            &name,
            input.allow_duplicate_name,
        ))?;
        if let Some(replayed) = self
            .lock_and_replay::<TicketRenameReceipt>(input.command_id, action, &hash)
            .await?
        {
            self.require_ticket_capability(Capability::TicketRename)
                .await?;
            return Ok(replayed);
        }

        self.lock_store_ticket_names().await?;
        let locked: Option<(String, String, i64)> = sqlx::query_as(
            "SELECT name, status, version
             FROM pos.tickets
             WHERE (tenant_id, store_id, id) = ($1, $2, $3)
             FOR UPDATE",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(ticket_id)
        .fetch_optional(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        let (old_name, status, current_version) = locked.ok_or(TicketError::NotFound)?;

        if status == "CHECKOUT" {
            return Err(TicketError::TicketLocked);
        }
        if status != "OPEN" || current_version != input.expected_version {
            return Err(TicketError::VersionConflict);
        }
        self.ensure_disambiguated_active_name(
            &name,
            Some(ticket_id),
            input.allow_duplicate_name.then_some(ticket_id),
        )
        .await?;

        let next_version = current_version
            .checked_add(1)
            .filter(|v| *v <= MAX_LAK)
            .ok_or(AuthError::InvalidRequest)?;

        sqlx::query(
            "UPDATE pos.tickets
             SET name = $4, normalized_name = lower(btrim($4)), version = $5
             WHERE (tenant_id, store_id, id) = ($1, $2, $3)",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(ticket_id)
        .bind(&name)
        .bind(next_version)
        .execute(self.tx.as_mut())
        .await
        .map_err(ticket_write_error)?;

        let short = short_id(ticket_id);
        self.insert_audit(
            "ticket.renamed",
            "ticket",
            Some(ticket_id),
            request_id,
            Some(json!({ "name": old_name, "version": current_version })),
            json!({ "name": name, "version": next_version }),
        )
        .await?;

        let event_cursor = self
            .append_ticket_event(
                "ticket.renamed",
                ticket_id,
                next_version,
                json!({
                    "ticket_id": ticket_id,
                    "short_id": short,
                    "name": name,
                }),
            )
            .await?;
        self.notify_production_label(ticket_id, &name, next_version)
            .await?;

        let receipt = TicketRenameReceipt {
            status: "committed".to_owned(),
            ticket_id,
            short_id: short,
            name,
            ticket_version: next_version,
            event_cursor,
        };
        self.record_command(input.command_id, action, &hash, &receipt)
            .await?;
        self.require_ticket_capability(Capability::TicketRename)
            .await?;
        Ok(receipt)
    }

    pub async fn list_tickets(
        &mut self,
        filter: TicketStatusFilter,
        query: Option<&str>,
        after: Option<Uuid>,
        limit: u16,
    ) -> TicketResult<TicketPage> {
        self.require_ticket_capability(Capability::TicketReadAll)
            .await?;
        if !(1..=100).contains(&limit) {
            return Err(AuthError::InvalidRequest.into());
        }
        let search = normalize_search_query(query)?;
        let hex_suffix = search.as_deref().and_then(|value| {
            let stripped = value.trim_start_matches('#');
            if (1..=8).contains(&stripped.len()) && stripped.bytes().all(|b| b.is_ascii_hexdigit())
            {
                Some(stripped.to_ascii_uppercase())
            } else {
                None
            }
        });

        let after_cursor: Option<(String, Uuid)> = if let Some(after_id) = after {
            if after_id.is_nil() {
                return Err(AuthError::InvalidRequest.into());
            }
            let found: Option<String> = sqlx::query_scalar(
                "SELECT opened_at::text FROM pos.tickets WHERE (tenant_id, store_id, id) = ($1, $2, $3)",
            )
            .bind(self.actor.tenant_id)
            .bind(self.actor.store_id)
            .bind(after_id)
            .fetch_optional(self.tx.as_mut())
            .await
            .map_err(unavailable)?;
            let ts = found.ok_or(AuthError::InvalidRequest)?;
            Some((ts, after_id))
        } else {
            None
        };

        let statuses: &[&str] = match filter {
            TicketStatusFilter::Active => &["OPEN", "CHECKOUT"],
            TicketStatusFilter::Open => &["OPEN"],
            TicketStatusFilter::Checkout => &["CHECKOUT"],
            TicketStatusFilter::Closed => &["CLOSED"],
            TicketStatusFilter::Voided => &["VOIDED"],
            TicketStatusFilter::Merged => &["MERGED"],
            TicketStatusFilter::All => &["OPEN", "CHECKOUT", "CLOSED", "VOIDED", "MERGED"],
        };
        let (after_ts, after_id) = match after_cursor {
            Some((ts, id)) => (Some(ts), Some(id)),
            None => (None, None),
        };
        let fetch_limit = i64::from(limit) + 1;

        let mut rows: Vec<(Uuid, Value)> = sqlx::query_as(
            "SELECT
                 t.id,
                 jsonb_build_object(
                     'ticket_id', t.id,
                     'short_id', '',
                     'name', t.name,
                     'status', t.status,
                     'bill_requested', t.bill_requested,
                     'version', t.version,
                     'opened_by', t.opened_by,
                     'opened_at', to_char(t.opened_at AT TIME ZONE 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS.US\"Z\"'),
                     'last_changed_at', to_char(GREATEST(t.opened_at, t.closed_at, COALESCE(
                         (
                             SELECT e.committed_at FROM pos.store_event_stream e
                             WHERE (e.tenant_id, e.store_id, e.aggregate_id) = (t.tenant_id, t.store_id, t.id)
                               AND e.event_type LIKE 'ticket.%'
                             ORDER BY e.aggregate_version DESC, e.cursor DESC LIMIT 1
                         ),
                         (
                             SELECT MAX(a.created_at) FROM pos.audit_events a
                             WHERE (a.tenant_id, a.store_id, a.target_type, a.target_id) =
                                   (t.tenant_id, t.store_id, 'ticket', t.id)
                         )
                     )) AT TIME ZONE 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS.US\"Z\"'),
                     'closed_at', CASE WHEN t.closed_at IS NOT NULL
                         THEN to_char(t.closed_at AT TIME ZONE 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS.US\"Z\"')
                     END,
                     'merged_into_id', t.merged_into_id,
                     'round_count', COALESCE((
                         SELECT COUNT(DISTINCT ol.round_id)::bigint
                         FROM pos.order_units u
                         JOIN pos.order_lines ol
                           ON (ol.tenant_id, ol.store_id, ol.id) = (u.tenant_id, u.store_id, u.order_line_id)
                         WHERE (u.tenant_id, u.store_id, u.current_ticket_id) = (t.tenant_id, t.store_id, t.id)
                           AND u.voided_at IS NULL
                     ), 0)::bigint,
                     'active_unit_count', COALESCE(stats.active_unit_count, 0)::bigint,
                     'gross_total_lak', COALESCE(stats.gross_total_lak, 0)::bigint,
                     'production_summary', jsonb_build_object(
                         'untracked_units', COALESCE(stats.untracked_units, 0)::bigint,
                         'waiting_units', COALESCE(stats.waiting_units, 0)::bigint,
                         'preparing_units', COALESCE(stats.preparing_units, 0)::bigint,
                         'ready_units', COALESCE(stats.ready_units, 0)::bigint,
                         'served_units', COALESCE(stats.served_units, 0)::bigint,
                         'cancelled_units', COALESCE(stats.cancelled_units, 0)::bigint
                     )
                 )
             FROM pos.tickets t
             LEFT JOIN LATERAL (
                 SELECT
                     COUNT(*) FILTER (WHERE u.voided_at IS NULL)::bigint AS active_unit_count,
                     COALESCE(SUM(ol.unit_price) FILTER (WHERE u.voided_at IS NULL), 0)::bigint AS gross_total_lak,
                     COUNT(*) FILTER (WHERE u.voided_at IS NULL AND pj.id IS NULL)::bigint AS untracked_units,
                     COUNT(*) FILTER (WHERE pj.status = 'WAITING')::bigint AS waiting_units,
                     COUNT(*) FILTER (WHERE pj.status = 'PREPARING')::bigint AS preparing_units,
                     COUNT(*) FILTER (WHERE pj.status = 'READY')::bigint AS ready_units,
                     COUNT(*) FILTER (WHERE pj.status = 'SERVED')::bigint AS served_units,
                     COUNT(*) FILTER (WHERE pj.status = 'CANCELLED')::bigint AS cancelled_units
                 FROM pos.order_units u
                 JOIN pos.order_lines ol
                   ON (ol.tenant_id, ol.store_id, ol.id) = (u.tenant_id, u.store_id, u.order_line_id)
                 LEFT JOIN pos.production_jobs pj
                   ON (pj.tenant_id, pj.store_id, pj.order_unit_id) = (u.tenant_id, u.store_id, u.id)
                 WHERE (u.tenant_id, u.store_id, u.current_ticket_id) = (t.tenant_id, t.store_id, t.id)
             ) stats ON true
             WHERE t.tenant_id = $1
               AND t.store_id = $2
               AND t.status = ANY($3::text[])
               AND (
                   $4::text IS NULL
                   OR strpos(t.normalized_name, lower(btrim($4))) > 0
                   OR ($5::text IS NOT NULL AND upper(right(replace(t.id::text, '-', ''), length($5))) = $5)
               )
               AND (
                   $6::text IS NULL
                   OR (t.opened_at, t.id) < ($6::timestamptz, $7::uuid)
               )
             ORDER BY t.opened_at DESC, t.id DESC
             LIMIT $8",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(statuses)
        .bind(search.as_deref())
        .bind(hex_suffix.as_deref())
        .bind(after_ts.as_deref())
        .bind(after_id)
        .bind(fetch_limit)
        .fetch_all(self.tx.as_mut())
        .await
        .map_err(unavailable)?;

        let next = if rows.len() > usize::from(limit) {
            rows.pop();
            rows.last().map(|(id, _)| *id)
        } else {
            None
        };
        let mut tickets = Vec::with_capacity(rows.len());
        for (id, value) in rows {
            let mut summary: TicketSummary =
                serde_json::from_value(value).map_err(|_| AuthError::Unavailable)?;
            summary.short_id = short_id(id);
            tickets.push(summary);
        }
        Ok(TicketPage { tickets, next })
    }

    pub async fn get_ticket(&mut self, ticket_id: Uuid) -> TicketResult<TicketDetail> {
        self.require_ticket_capability(Capability::TicketReadAll)
            .await?;
        if ticket_id.is_nil() {
            return Err(AuthError::InvalidRequest.into());
        }

        let header_row: Option<TicketHeaderTuple> = sqlx::query_as(
            "SELECT
                 id,
                 name,
                 status,
                 bill_requested,
                 version,
                 opened_by,
                 to_char(opened_at AT TIME ZONE 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS.US\"Z\"'),
                 CASE WHEN closed_at IS NOT NULL
                     THEN to_char(closed_at AT TIME ZONE 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS.US\"Z\"')
                 END,
                 merged_into_id
             FROM pos.tickets
             WHERE (tenant_id, store_id, id) = ($1, $2, $3)",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(ticket_id)
        .fetch_optional(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        let (
            id,
            name,
            status,
            bill_requested,
            version,
            opened_by,
            opened_at,
            closed_at,
            merged_into_id,
        ) = header_row.ok_or(TicketError::NotFound)?;

        let stats: (i64, i64, i64, i64, i64, i64, i64, i64) = sqlx::query_as(
            "SELECT
                 COUNT(*) FILTER (WHERE u.voided_at IS NULL)::bigint,
                 COALESCE(SUM(ol.unit_price) FILTER (WHERE u.voided_at IS NULL), 0)::bigint,
                 COUNT(*) FILTER (WHERE u.voided_at IS NULL AND pj.id IS NULL)::bigint,
                 COUNT(*) FILTER (WHERE pj.status = 'WAITING')::bigint,
                 COUNT(*) FILTER (WHERE pj.status = 'PREPARING')::bigint,
                 COUNT(*) FILTER (WHERE pj.status = 'READY')::bigint,
                 COUNT(*) FILTER (WHERE pj.status = 'SERVED')::bigint,
                 COUNT(*) FILTER (WHERE pj.status = 'CANCELLED')::bigint
             FROM pos.order_units u
             JOIN pos.order_lines ol
               ON (ol.tenant_id, ol.store_id, ol.id) = (u.tenant_id, u.store_id, u.order_line_id)
             LEFT JOIN pos.production_jobs pj
               ON (pj.tenant_id, pj.store_id, pj.order_unit_id) = (u.tenant_id, u.store_id, u.id)
             WHERE (u.tenant_id, u.store_id, u.current_ticket_id) = ($1, $2, $3)",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(ticket_id)
        .fetch_one(self.tx.as_mut())
        .await
        .map_err(unavailable)?;

        let rounds_json: Value = sqlx::query_scalar(
            "SELECT COALESCE(jsonb_agg(round_obj ORDER BY round_created_at ASC, round_no ASC, round_id ASC), '[]'::jsonb)
             FROM (
                 SELECT
                     r.id AS round_id,
                     r.round_no,
                     r.created_at AS round_created_at,
                     jsonb_build_object(
                         'round_id', r.id,
                         'origin_ticket_id', r.origin_ticket_id,
                         'round_no', r.round_no,
                         'actor_id', r.actor_id,
                         'command_id', r.command_id,
                         'created_at', to_char(r.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS.US\"Z\"'),
                         'lines', COALESCE((
                             SELECT jsonb_agg(
                                 jsonb_build_object(
                                     'line_id', ol.id,
                                     'product_id', ol.product_id,
                                     'product_name', ol.product_name,
                                     'sku', ol.sku_snapshot,
                                     'quantity', ol.quantity,
                                     'unit_price_lak', ol.unit_price,
                                     'station_id', ol.station_id,
                                     'tax_snapshot', ol.tax_snapshot,
                                     'modifiers_snapshot', ol.modifiers_snapshot,
                                     'note', ol.note,
                                     'units', COALESCE((
                                         SELECT jsonb_agg(
                                             jsonb_build_object(
                                                 'unit_id', u.id,
                                                 'unit_no', u.unit_no,
                                                 'current_ticket_id', u.current_ticket_id,
                                                 'allocated_here', (u.current_ticket_id = $3),
                                                 'voided_at', CASE WHEN u.voided_at IS NOT NULL
                                                     THEN to_char(u.voided_at AT TIME ZONE 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS.US\"Z\"')
                                                 END,
                                                 'void_reason', u.void_reason,
                                                 'production_status', pj.status,
                                                 'production_job_id', pj.id,
                                                 'production_job_version', pj.version
                                             ) ORDER BY u.unit_no ASC
                                         )
                                         FROM pos.order_units u
                                         LEFT JOIN pos.production_jobs pj
                                           ON (pj.tenant_id, pj.store_id, pj.order_unit_id) = (u.tenant_id, u.store_id, u.id)
                                         WHERE (u.tenant_id, u.store_id, u.order_line_id) = (ol.tenant_id, ol.store_id, ol.id)
                                     ), '[]'::jsonb)
                                 ) ORDER BY ol.id ASC
                             )
                             FROM pos.order_lines ol
                             WHERE (ol.tenant_id, ol.store_id, ol.round_id) = (r.tenant_id, r.store_id, r.id)
                         ), '[]'::jsonb)
                     ) AS round_obj
                 FROM pos.order_rounds r
                 WHERE r.tenant_id = $1
                   AND r.store_id = $2
                   AND (
                       r.origin_ticket_id = $3
                       OR EXISTS (
                           SELECT 1
                           FROM pos.order_lines ol
                           JOIN pos.order_units u
                             ON (u.tenant_id, u.store_id, u.order_line_id) = (ol.tenant_id, ol.store_id, ol.id)
                           WHERE (ol.tenant_id, ol.store_id, ol.round_id) = (r.tenant_id, r.store_id, r.id)
                             AND u.current_ticket_id = $3
                       )
                   )
             ) rounds",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(ticket_id)
        .fetch_one(self.tx.as_mut())
        .await
        .map_err(unavailable)?;

        let rounds: Vec<TicketRoundDetail> =
            serde_json::from_value(rounds_json).map_err(|_| AuthError::Unavailable)?;

        Ok(TicketDetail {
            short_id: short_id(id),
            ticket_id: id,
            name,
            status,
            bill_requested,
            version,
            opened_by,
            opened_at,
            closed_at,
            merged_into_id,
            active_unit_count: stats.0,
            gross_total_lak: stats.1,
            production_summary: ProductionSummary {
                untracked_units: stats.2,
                waiting_units: stats.3,
                preparing_units: stats.4,
                ready_units: stats.5,
                served_units: stats.6,
                cancelled_units: stats.7,
            },
            rounds,
        })
    }

    pub async fn list_ticket_name_presets(
        &mut self,
        include_inactive: bool,
    ) -> TicketResult<Vec<TicketNamePreset>> {
        self.require_ticket_capability(Capability::TicketReadAll)
            .await?;
        if include_inactive && self.actor.role != Role::Owner {
            return Err(AuthError::Forbidden.into());
        }
        let rows: Vec<PresetTuple> = sqlx::query_as(
            "SELECT id, name, sort_order, active, version
             FROM pos.ticket_name_presets
             WHERE tenant_id = $1 AND store_id = $2 AND ($3 OR active)
             ORDER BY sort_order ASC, id ASC",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(include_inactive)
        .fetch_all(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        Ok(rows.into_iter().map(preset_from_tuple).collect())
    }

    pub async fn create_ticket_name_preset(
        &mut self,
        input: CreatePresetInput,
        request_id: Uuid,
    ) -> TicketResult<TicketNamePreset> {
        self.require_owner().await?;
        if input.command_id.is_nil() || input.id.is_nil() {
            return Err(AuthError::InvalidRequest.into());
        }
        let name = validate_preset_fields(&input.name, input.sort_order)?;

        let action = "ticket_name_preset.create";
        let hash = request_hash(&(input.id, &name, input.sort_order, input.active))?;
        if let Some(replayed) = self
            .lock_and_replay::<TicketNamePreset>(input.command_id, action, &hash)
            .await?
        {
            self.require_owner().await?;
            return Ok(replayed);
        }

        self.lock_store_presets().await?;
        let count: i64 = sqlx::query_scalar(
            "SELECT COUNT(*)::bigint FROM pos.ticket_name_presets WHERE (tenant_id, store_id) = ($1, $2)",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .fetch_one(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        if count >= MAX_PRESETS_PER_STORE {
            return Err(TicketError::BusinessRuleViolation);
        }

        let exists: bool = sqlx::query_scalar(
            "SELECT EXISTS (SELECT 1 FROM pos.ticket_name_presets WHERE (tenant_id, store_id, id) = ($1, $2, $3))",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(input.id)
        .fetch_one(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        if exists {
            return Err(TicketError::VersionConflict);
        }

        sqlx::query(
            "INSERT INTO pos.ticket_name_presets (tenant_id, store_id, id, name, sort_order, active, version)
             VALUES ($1, $2, $3, $4, $5, $6, 1)",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(input.id)
        .bind(&name)
        .bind(input.sort_order)
        .bind(input.active)
        .execute(self.tx.as_mut())
        .await
        .map_err(preset_write_error)?;

        let preset = TicketNamePreset {
            id: input.id,
            name,
            sort_order: input.sort_order,
            active: input.active,
            version: 1,
        };
        self.insert_audit(
            "ticket_name_preset.created",
            "ticket_name_preset",
            Some(preset.id),
            request_id,
            None,
            json!({
                "name": preset.name,
                "sort_order": preset.sort_order,
                "active": preset.active,
                "version": preset.version,
            }),
        )
        .await?;
        self.record_command(input.command_id, action, &hash, &preset)
            .await?;
        self.require_owner().await?;
        Ok(preset)
    }

    pub async fn update_ticket_name_preset(
        &mut self,
        id: Uuid,
        input: UpdatePresetInput,
        request_id: Uuid,
    ) -> TicketResult<TicketNamePreset> {
        self.require_owner().await?;
        if input.command_id.is_nil() || id.is_nil() || input.expected_version < 1 {
            return Err(AuthError::InvalidRequest.into());
        }
        let name = validate_preset_fields(&input.name, input.sort_order)?;

        let action = "ticket_name_preset.update";
        let hash = request_hash(&(
            id,
            input.expected_version,
            &name,
            input.sort_order,
            input.active,
        ))?;
        if let Some(replayed) = self
            .lock_and_replay::<TicketNamePreset>(input.command_id, action, &hash)
            .await?
        {
            self.require_owner().await?;
            return Ok(replayed);
        }

        self.lock_store_presets().await?;
        let existing: Option<PresetTuple> = sqlx::query_as(
            "SELECT id, name, sort_order, active, version
             FROM pos.ticket_name_presets
             WHERE (tenant_id, store_id, id) = ($1, $2, $3)
             FOR UPDATE",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(id)
        .fetch_optional(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        let before = preset_from_tuple(existing.ok_or(TicketError::NotFound)?);
        if before.version != input.expected_version {
            return Err(TicketError::VersionConflict);
        }
        let next_version = before
            .version
            .checked_add(1)
            .filter(|v| *v <= MAX_LAK)
            .ok_or(AuthError::InvalidRequest)?;

        sqlx::query(
            "UPDATE pos.ticket_name_presets
             SET name = $4, sort_order = $5, active = $6, version = $7
             WHERE (tenant_id, store_id, id) = ($1, $2, $3)",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(id)
        .bind(&name)
        .bind(input.sort_order)
        .bind(input.active)
        .bind(next_version)
        .execute(self.tx.as_mut())
        .await
        .map_err(preset_write_error)?;

        let preset = TicketNamePreset {
            id,
            name,
            sort_order: input.sort_order,
            active: input.active,
            version: next_version,
        };
        self.insert_audit(
            "ticket_name_preset.updated",
            "ticket_name_preset",
            Some(id),
            request_id,
            Some(json!({
                "name": before.name,
                "sort_order": before.sort_order,
                "active": before.active,
                "version": before.version,
            })),
            json!({
                "name": preset.name,
                "sort_order": preset.sort_order,
                "active": preset.active,
                "version": preset.version,
            }),
        )
        .await?;
        self.record_command(input.command_id, action, &hash, &preset)
            .await?;
        self.require_owner().await?;
        Ok(preset)
    }

    async fn require_ticket_capability(&mut self, capability: Capability) -> TicketResult<()> {
        if self.check(capability, Target::Store, None).await? != Decision::Allowed {
            return Err(AuthError::Forbidden.into());
        }
        Ok(())
    }

    async fn require_owner(&mut self) -> TicketResult<()> {
        self.check_current_actor().await?;
        if self.actor.role != Role::Owner {
            return Err(AuthError::Forbidden.into());
        }
        Ok(())
    }

    async fn lock_store_ticket_names(&mut self) -> TicketResult<()> {
        sqlx::query(
            "SELECT pg_advisory_xact_lock(hashtextextended($1::uuid::text || ':' || $2::uuid::text, $3))",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(TICKET_NAME_LOCK_SEED)
        .execute(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        Ok(())
    }

    async fn lock_store_presets(&mut self) -> TicketResult<()> {
        sqlx::query(
            "SELECT pg_advisory_xact_lock(hashtextextended($1::uuid::text || ':' || $2::uuid::text, $3))",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(PRESET_LOCK_SEED)
        .execute(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        Ok(())
    }

    async fn lock_and_replay<T: DeserializeOwned>(
        &mut self,
        command_id: Uuid,
        expected_action: &str,
        expected_hash: &[u8],
    ) -> TicketResult<Option<T>> {
        sqlx::query(
            "SELECT pg_advisory_xact_lock(hashtextextended($1::uuid::text || ':' || $2::uuid::text, $3))",
        )
        .bind(self.actor.tenant_id)
        .bind(command_id)
        .bind(TICKET_COMMAND_LOCK_SEED)
        .execute(self.tx.as_mut())
        .await
        .map_err(unavailable)?;

        let existing: Option<(Uuid, Uuid, String, Vec<u8>, Value)> = sqlx::query_as(
            "SELECT store_id, actor_id, action, request_hash, result
             FROM pos.processed_commands
             WHERE (tenant_id, command_id) = ($1, $2)",
        )
        .bind(self.actor.tenant_id)
        .bind(command_id)
        .fetch_optional(self.tx.as_mut())
        .await
        .map_err(unavailable)?;

        let Some((store_id, actor_id, action, hash, result)) = existing else {
            return Ok(None);
        };
        if store_id != self.actor.store_id
            || actor_id != self.actor.membership_id
            || action != expected_action
            || hash.as_slice() != expected_hash
        {
            return Err(AuthError::Conflict.into());
        }
        let decoded = serde_json::from_value(result).map_err(|_| AuthError::Unavailable)?;
        Ok(Some(decoded))
    }

    async fn record_command<T: Serialize>(
        &mut self,
        command_id: Uuid,
        action: &str,
        hash: &[u8],
        receipt: &T,
    ) -> TicketResult<()> {
        let result = serde_json::to_value(receipt).map_err(|_| AuthError::Unavailable)?;
        let inserted = sqlx::query(
            "INSERT INTO pos.processed_commands (tenant_id, store_id, actor_id, command_id, action, request_hash, result)
             VALUES ($1, $2, $3, $4, $5, $6, $7)
             ON CONFLICT (tenant_id, command_id) DO NOTHING",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(self.actor.membership_id)
        .bind(command_id)
        .bind(action)
        .bind(hash)
        .bind(result)
        .execute(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        if inserted.rows_affected() != 1 {
            return Err(AuthError::Conflict.into());
        }
        Ok(())
    }

    async fn ensure_disambiguated_active_name(
        &mut self,
        name: &str,
        exclude_ticket_id: Option<Uuid>,
        allow_duplicate_for: Option<Uuid>,
    ) -> TicketResult<()> {
        // The display code is the last four hexadecimal digits of the ticket UUID.
        let duplicate: Option<(Uuid, String)> = sqlx::query_as(
            "SELECT id, name
             FROM pos.tickets
             WHERE tenant_id = $1
               AND store_id = $2
               AND normalized_name = lower(btrim($3))
               AND status IN ('OPEN', 'CHECKOUT')
               AND ($4::uuid IS NULL OR id <> $4)
               AND ($5::uuid IS NULL OR right(id::text, 4) = right($5::text, 4))
             ORDER BY opened_at ASC, id ASC
             LIMIT 1",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(name)
        .bind(exclude_ticket_id)
        .bind(allow_duplicate_for)
        .fetch_optional(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        if let Some((existing_ticket_id, existing_name)) = duplicate {
            return Err(TicketError::DuplicateTicketName(Some(
                DuplicateTicketConflict {
                    existing_short_id: short_id(existing_ticket_id),
                    existing_ticket_id,
                    existing_name,
                },
            )));
        }
        Ok(())
    }

    async fn can_append_from_stale_version(
        &mut self,
        ticket_id: Uuid,
        expected_version: i64,
        current_version: i64,
    ) -> TicketResult<bool> {
        let intervening = current_version - expected_version;
        let allowed: bool = sqlx::query_scalar(
            "SELECT (
                 SELECT COUNT(*)::bigint
                 FROM pos.store_event_stream
                 WHERE tenant_id = $1
                   AND store_id = $2
                   AND aggregate_id = $3
                   AND aggregate_version > $4
                   AND aggregate_version <= $5
                   AND event_type = 'ticket.updated'
                   AND payload->>'change' = 'round_appended'
             ) = $6
             AND NOT EXISTS (
                 SELECT 1 FROM pos.ticket_adjustments
                 WHERE (tenant_id, store_id, origin_ticket_id) = ($1, $2, $3)
             )
             AND NOT EXISTS (
                 SELECT 1 FROM pos.ticket_transfers
                 WHERE tenant_id = $1 AND store_id = $2
                   AND (from_ticket_id = $3 OR to_ticket_id = $3)
             )",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(ticket_id)
        .bind(expected_version)
        .bind(current_version)
        .bind(intervening)
        .fetch_one(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        Ok(allowed)
    }

    async fn prepare_order_lines(
        &mut self,
        catalog_version: i64,
        items: &[NormalizedOrderItem],
    ) -> TicketResult<(Vec<PreparedLine>, u32, i64)> {
        let catalog = self.read_sales_catalog(None).await?;
        let mut prepared = Vec::with_capacity(items.len());
        let mut total_units: u32 = 0;
        let mut total_lak: i64 = 0;
        for item in items {
            let line = catalog.resolve(catalog_version, &item.as_sale_item())?;
            let line_total = checked_line_total_lak(line.unit_price_lak, line.quantity)?;
            total_lak = checked_add_lak(total_lak, line_total)?;
            total_units = total_units
                .checked_add(line.quantity)
                .ok_or(AuthError::InvalidRequest)?;
            let station_id = match line.route {
                SaleRoute::Station { station_id, .. } => Some(station_id),
                SaleRoute::NoProduction { .. } => None,
                SaleRoute::Unconfigured { .. } => {
                    return Err(pos_application::catalog::CatalogError::RouteChanged.into());
                }
            };
            let tax_snapshot = line
                .tax_profile
                .map(|tax| serde_json::to_value(tax).map_err(|_| AuthError::Unavailable))
                .transpose()?
                .unwrap_or_else(|| json!({}));
            let modifiers_snapshot =
                serde_json::to_value(&line.modifiers).map_err(|_| AuthError::Unavailable)?;
            let unit_ids = (0..line.quantity).map(|_| Uuid::new_v4()).collect();
            prepared.push(PreparedLine {
                line_id: Uuid::new_v4(),
                product_id: line.product_id,
                product_name: line.product_name,
                sku: line.sku,
                quantity: line.quantity,
                unit_price_lak: line.unit_price_lak,
                station_id,
                tax_snapshot,
                modifiers_snapshot,
                note: item.note.clone(),
                unit_ids,
            });
        }
        Ok((prepared, total_units, total_lak))
    }

    async fn insert_round_lines_units(
        &mut self,
        ticket_id: Uuid,
        round_id: Uuid,
        round_no: i32,
        command_id: Uuid,
        lines: Vec<PreparedLine>,
    ) -> TicketResult<Vec<CommittedLineReceipt>> {
        sqlx::query(
            "INSERT INTO pos.order_rounds (tenant_id, store_id, id, origin_ticket_id, round_no, actor_id, command_id)
             VALUES ($1, $2, $3, $4, $5, $6, $7)",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(round_id)
        .bind(ticket_id)
        .bind(round_no)
        .bind(self.actor.membership_id)
        .bind(command_id)
        .execute(self.tx.as_mut())
        .await
        .map_err(ticket_write_error)?;

        let mut receipts = Vec::with_capacity(lines.len());
        for line in lines {
            let quantity_i32 =
                i32::try_from(line.quantity).map_err(|_| AuthError::InvalidRequest)?;
            sqlx::query(
                "INSERT INTO pos.order_lines (
                     tenant_id, store_id, id, round_id, product_id, product_name, sku_snapshot,
                     quantity, unit_price, station_id, tax_snapshot, modifiers_snapshot, note
                 ) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13)",
            )
            .bind(self.actor.tenant_id)
            .bind(self.actor.store_id)
            .bind(line.line_id)
            .bind(round_id)
            .bind(line.product_id)
            .bind(&line.product_name)
            .bind(&line.sku)
            .bind(quantity_i32)
            .bind(line.unit_price_lak)
            .bind(line.station_id)
            .bind(&line.tax_snapshot)
            .bind(&line.modifiers_snapshot)
            .bind(line.note.as_deref())
            .execute(self.tx.as_mut())
            .await
            .map_err(ticket_write_error)?;

            for (index, unit_id) in line.unit_ids.iter().enumerate() {
                let unit_no = i32::try_from(index + 1).map_err(|_| AuthError::InvalidRequest)?;
                sqlx::query(
                    "INSERT INTO pos.order_units (tenant_id, store_id, id, order_line_id, unit_no, current_ticket_id)
                     VALUES ($1, $2, $3, $4, $5, $6)",
                )
                .bind(self.actor.tenant_id)
                .bind(self.actor.store_id)
                .bind(*unit_id)
                .bind(line.line_id)
                .bind(unit_no)
                .bind(ticket_id)
                .execute(self.tx.as_mut())
                .await
                .map_err(ticket_write_error)?;
            }

            receipts.push(CommittedLineReceipt {
                line_id: line.line_id,
                product_id: line.product_id,
                quantity: line.quantity,
                unit_price_lak: line.unit_price_lak,
                station_id: line.station_id,
                unit_ids: line.unit_ids,
            });
        }
        Ok(receipts)
    }

    async fn insert_audit(
        &mut self,
        action: &str,
        target_type: &str,
        target_id: Option<Uuid>,
        request_id: Uuid,
        before_redacted: Option<Value>,
        after_redacted: Value,
    ) -> TicketResult<()> {
        sqlx::query(
            "INSERT INTO pos.audit_events (
                 tenant_id, store_id, id, actor_id, device_id, action,
                 target_type, target_id, request_id, before_redacted, after_redacted
             ) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11)",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(Uuid::new_v4())
        .bind(self.actor.membership_id)
        .bind(self.actor.device_id)
        .bind(action)
        .bind(target_type)
        .bind(target_id)
        .bind(request_id)
        .bind(before_redacted)
        .bind(after_redacted)
        .execute(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        Ok(())
    }

    async fn append_ticket_event(
        &mut self,
        event_type: &str,
        ticket_id: Uuid,
        aggregate_version: i64,
        payload: Value,
    ) -> TicketResult<i64> {
        let audience =
            serde_json::from_str(TICKET_EVENT_AUDIENCE).map_err(|_| AuthError::Unavailable)?;
        self.append_store_event(event_type, ticket_id, aggregate_version, audience, payload)
            .await
    }

    async fn append_store_event(
        &mut self,
        event_type: &str,
        aggregate_id: Uuid,
        aggregate_version: i64,
        audience: Value,
        payload: Value,
    ) -> TicketResult<i64> {
        let cursor: i64 = sqlx::query_scalar(
            "INSERT INTO pos.store_stream_counters AS counter (tenant_id, store_id, last_cursor)
             VALUES ($1, $2, 1)
             ON CONFLICT (tenant_id, store_id) DO UPDATE SET last_cursor = counter.last_cursor + 1
             RETURNING last_cursor",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .fetch_one(self.tx.as_mut())
        .await
        .map_err(unavailable)?;

        let event_id = Uuid::new_v4();
        sqlx::query(
            "INSERT INTO pos.store_event_stream (
                 tenant_id, store_id, cursor, event_id, event_type, aggregate_id,
                 aggregate_version, schema_version, audience, payload, committed_at
             ) VALUES ($1, $2, $3, $4, $5, $6, $7, 1, $8, $9, clock_timestamp())",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(cursor)
        .bind(event_id)
        .bind(event_type)
        .bind(aggregate_id)
        .bind(aggregate_version)
        .bind(audience)
        .bind(payload)
        .execute(self.tx.as_mut())
        .await
        .map_err(unavailable)?;

        sqlx::query(
            "INSERT INTO pos.outbox_events (tenant_id, store_id, id, event_id, consumer)
             VALUES ($1, $2, $3, $4, 'store_notifications')",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(Uuid::new_v4())
        .bind(event_id)
        .execute(self.tx.as_mut())
        .await
        .map_err(unavailable)?;

        Ok(cursor)
    }
}

fn request_hash<T: Serialize>(value: &T) -> TicketResult<Vec<u8>> {
    let bytes = serde_json::to_vec(value).map_err(|_| AuthError::Unavailable)?;
    Ok(Sha256::digest(bytes).to_vec())
}

fn ticket_write_error(error: sqlx::Error) -> TicketError {
    match error.as_database_error().and_then(|e| e.code()).as_deref() {
        Some("23503") => TicketError::NotFound,
        Some("23505" | "23514") => TicketError::BusinessRuleViolation,
        _ => AuthError::Unavailable.into(),
    }
}

fn preset_write_error(error: sqlx::Error) -> TicketError {
    match error.as_database_error().and_then(|e| e.code()).as_deref() {
        Some("23505") => TicketError::DuplicateTicketName(None),
        Some("23503") => TicketError::NotFound,
        Some("23514") => TicketError::BusinessRuleViolation,
        _ => AuthError::Unavailable.into(),
    }
}
