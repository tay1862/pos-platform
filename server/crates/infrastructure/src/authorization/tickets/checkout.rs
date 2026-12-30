//! Authoritative FIN-02 checkout transactions. Transport never runs inside a settlement.
use pos_application::{
    finance::{
        CURRENCY_LAK, DiscountPolicy, Lak, SettlementPlan, TenderMethod, TicketFinancialQuote,
    },
    tickets::checkout::{
        AppliedCheckoutDiscount, CheckoutChange, CheckoutTender, CheckoutView, CommitCheckout,
        CreateCheckout, reason,
    },
};

use super::*;

mod settlement;

use settlement::SettlementOutcome;

type TicketLock = (String, i64, String);
type CheckoutRow = (
    Uuid,
    i64,
    i64,
    i64,
    String,
    String,
    Option<Uuid>,
    Option<Uuid>,
    Uuid,
    Value,
    Option<Uuid>,
    Option<Uuid>,
    bool,
    i64,
);

// Preserve the existing persisted command-view shape for pre-correction replays.
#[derive(Deserialize, Serialize)]
pub struct CheckoutCommandResult {
    #[serde(flatten)]
    pub view: CheckoutView,
    #[serde(default)]
    pub transfer_reference_conflict: bool,
}

struct CheckoutRecord {
    view: CheckoutView,
    actor_id: Uuid,
    frozen_ticket_version: i64,
    expired: bool,
}

fn bump(version: i64) -> TicketResult<i64> {
    version
        .checked_add(1)
        .filter(|n| *n <= MAX_LAK)
        .ok_or(TicketError::BusinessRuleViolation)
}

impl StoreAuthorization<'_> {
    async fn require_collect(&mut self, amount: i64) -> TicketResult<()> {
        if self
            .check(Capability::PaymentCollect, Target::Store, Some(amount))
            .await?
            != Decision::Allowed
        {
            return Err(AuthError::Forbidden.into());
        }
        Ok(())
    }

    async fn require_discount(&mut self, discount: &AppliedCheckoutDiscount) -> TicketResult<()> {
        if self
            .check(
                Capability::DiscountApply,
                Target::Store,
                Some(discount.amount_lak.get()),
            )
            .await?
            != Decision::Allowed
        {
            return Err(AuthError::Forbidden.into());
        }
        Ok(())
    }

    async fn checkout_ticket(&mut self, id: Uuid) -> TicketResult<TicketLock> {
        sqlx::query_as(
            "SELECT status, version, name FROM pos.tickets
             WHERE (tenant_id, store_id, id) = ($1,$2,$3) FOR UPDATE",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(id)
        .fetch_optional(self.tx.as_mut())
        .await
        .map_err(unavailable)?
        .ok_or(TicketError::NotFound)
    }

    pub(super) async fn require_register_binding(&mut self, register_id: Uuid) -> TicketResult<()> {
        if let Some(device) = self.actor.device_id {
            let bound: Option<Uuid> = sqlx::query_scalar(
                "SELECT register_id FROM pos.devices
                 WHERE (tenant_id,store_id,id,membership_id)=($1,$2,$3,$4) AND status='ACTIVE'",
            )
            .bind(self.actor.tenant_id)
            .bind(self.actor.store_id)
            .bind(device)
            .bind(self.actor.membership_id)
            .fetch_optional(self.tx.as_mut())
            .await
            .map_err(unavailable)?
            .flatten();
            if bound != Some(register_id) {
                return Err(AuthError::Forbidden.into());
            }
        }
        Ok(())
    }

    // Ticket -> checkout -> register -> shift -> receipt series. No update to
    // production jobs is needed: they independently retain their current states.
    async fn lock_checkout_shift(
        &mut self,
        register_id: Uuid,
        shift_id: Uuid,
    ) -> TicketResult<Uuid> {
        self.require_register_binding(register_id).await?;
        let series = sqlx::query_scalar(
            "SELECT receipt_series_id FROM pos.registers
             WHERE (tenant_id,store_id,id)=($1,$2,$3) AND active FOR SHARE",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(register_id)
        .fetch_optional(self.tx.as_mut())
        .await
        .map_err(unavailable)?
        .ok_or(TicketError::BusinessRuleViolation)?;
        let active: Option<Uuid> = sqlx::query_scalar(
            "SELECT id FROM pos.shifts WHERE (tenant_id,store_id,register_id,id)=($1,$2,$3,$4)
             AND closed_at IS NULL FOR UPDATE",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(register_id)
        .bind(shift_id)
        .fetch_optional(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        if active.is_none() {
            return Err(TicketError::BusinessRuleViolation);
        }
        Ok(series)
    }

    async fn checkout_record(&mut self, id: Uuid, lock: bool) -> TicketResult<CheckoutRecord> {
        if lock {
            sqlx::query(
                "SELECT id FROM pos.checkout_sessions
                         WHERE (tenant_id,store_id,id)=($1,$2,$3) FOR UPDATE",
            )
            .bind(self.actor.tenant_id)
            .bind(self.actor.store_id)
            .bind(id)
            .fetch_optional(self.tx.as_mut())
            .await
            .map_err(unavailable)?
            .ok_or(TicketError::NotFound)?;
        }
        let query =
            "SELECT c.ticket_id,c.version,c.ticket_version,t.version,c.status,
                    to_char(c.expires_at AT TIME ZONE 'UTC','YYYY-MM-DD\"T\"HH24:MI:SS.US\"Z\"'),
                    c.register_id,c.shift_id,c.actor_id,c.quote_snapshot,p.id,r.id,
                    c.expires_at <= clock_timestamp(),c.total_due
             FROM pos.checkout_sessions c
             JOIN pos.tickets t ON (t.tenant_id,t.store_id,t.id)=(c.tenant_id,c.store_id,c.ticket_id)
             LEFT JOIN pos.payments p ON (p.tenant_id,p.store_id,p.checkout_id)=(c.tenant_id,c.store_id,c.id)
             LEFT JOIN pos.receipts r ON (r.tenant_id,r.store_id,r.payment_id)=(p.tenant_id,p.store_id,p.id)
             WHERE (c.tenant_id,c.store_id,c.id)=($1,$2,$3)";
        let (
            ticket_id,
            checkout_version,
            frozen_ticket_version,
            ticket_version,
            status,
            expires_at,
            register_id,
            shift_id,
            actor_id,
            snapshot,
            payment_id,
            receipt_id,
            expired,
            due,
        ): CheckoutRow = sqlx::query_as(query)
            .bind(self.actor.tenant_id)
            .bind(self.actor.store_id)
            .bind(id)
            .fetch_optional(self.tx.as_mut())
            .await
            .map_err(unavailable)?
            .ok_or(TicketError::NotFound)?;
        let (Some(register_id), Some(shift_id)) = (register_id, shift_id) else {
            return Err(TicketError::PaymentReviewRequired);
        };
        let discount: Option<AppliedCheckoutDiscount> = serde_json::from_value(
            snapshot
                .get("checkout_discount")
                .cloned()
                .unwrap_or(Value::Null),
        )
        .map_err(|_| TicketError::PaymentReviewRequired)?;
        let quote: TicketFinancialQuote =
            serde_json::from_value(snapshot).map_err(|_| TicketError::PaymentReviewRequired)?;
        // Verify every recovered allocation and aggregate, not only the due,
        // against the immutable typed quote using the conserved-unit validator.
        let reconstructed = TicketFinancialQuote::from_conserved_units(
            &quote.currency,
            quote.active_units.clone(),
            quote.excluded_voided_unit_ids.clone(),
        )
        .map_err(|_| TicketError::PaymentReviewRequired)?;
        if reconstructed != quote {
            return Err(TicketError::PaymentReviewRequired);
        }
        if quote.total_due_lak.get() != due
            || quote.currency != CURRENCY_LAK
            || discount
                .as_ref()
                .is_some_and(|d| d.amount_lak.is_zero() || d.amount_lak > quote.discount_lak)
        {
            return Err(TicketError::PaymentReviewRequired);
        }
        Ok(CheckoutRecord {
            view: CheckoutView {
                checkout_id: id,
                ticket_id,
                checkout_version,
                ticket_version,
                collection_allowed: status == "ACTIVE" && !expired,
                status,
                expires_at,
                register_id,
                shift_id,
                quote,
                discount,
                payment_id,
                receipt_id,
            },
            actor_id,
            frozen_ticket_version,
            expired,
        })
    }

    async fn authorize_checkout(&mut self, row: &CheckoutRecord) -> TicketResult<()> {
        if self.actor.role != Role::Owner && row.actor_id != self.actor.membership_id {
            return Err(TicketError::NotFound);
        }
        self.require_collect(row.view.quote.total_due_lak.get())
            .await?;
        self.require_register_binding(row.view.register_id).await
    }

    /// Recovery must not present an offer to collect that the current actor
    /// cannot settle. Keep the authorized quote visible so it can be reviewed
    /// or cancelled without inventing a new quote or collecting money again.
    async fn recover_checkout(&mut self, mut row: CheckoutRecord) -> TicketResult<CheckoutView> {
        self.authorize_checkout(&row).await?;
        if row.view.collection_allowed {
            if let Some(discount) = &row.view.discount {
                row.view.collection_allowed = self
                    .check(
                        Capability::DiscountApply,
                        Target::Store,
                        Some(discount.amount_lak.get()),
                    )
                    .await?
                    == Decision::Allowed;
            }
            if row.view.collection_allowed {
                let current: bool = sqlx::query_scalar(
                    "SELECT EXISTS (SELECT 1 FROM pos.registers r JOIN pos.shifts s
                      ON (s.tenant_id,s.store_id,s.register_id)=(r.tenant_id,r.store_id,r.id)
                     WHERE (r.tenant_id,r.store_id,r.id)=($1,$2,$3) AND r.active
                       AND s.id=$4 AND s.closed_at IS NULL)
                     AND EXISTS (SELECT 1 FROM pos.tickets t
                     WHERE (t.tenant_id,t.store_id,t.id)=($1,$2,$5) AND t.status='CHECKOUT'
                       AND t.version=$6)",
                )
                .bind(self.actor.tenant_id)
                .bind(self.actor.store_id)
                .bind(row.view.register_id)
                .bind(row.view.shift_id)
                .bind(row.view.ticket_id)
                .bind(row.frozen_ticket_version)
                .fetch_one(self.tx.as_mut())
                .await
                .map_err(unavailable)?;
                row.view.collection_allowed = current;
            }
        }
        Ok(row.view)
    }

    pub async fn get_checkout(&mut self, id: Uuid) -> TicketResult<CheckoutView> {
        self.require_collect(0).await?;
        let row = self.checkout_record(id, false).await?;
        self.recover_checkout(row).await
    }

    pub async fn create_checkout(
        &mut self,
        ticket: Uuid,
        input: CreateCheckout,
        request: Uuid,
    ) -> TicketResult<CheckoutView> {
        self.require_collect(0).await?;
        if [
            ticket,
            input.command_id,
            input.checkout_id,
            input.register_id,
            input.shift_id,
        ]
        .iter()
        .any(Uuid::is_nil)
            || input.expected_version < 1
        {
            return Err(AuthError::InvalidRequest.into());
        }
        let action = "checkout.create";
        let hash = request_hash(&(ticket, &input))?;
        if let Some(view) = self
            .lock_and_replay::<CheckoutView>(input.command_id, action, &hash)
            .await?
        {
            self.require_collect(view.quote.total_due_lak.get()).await?;
            self.require_register_binding(view.register_id).await?;
            // A replay never creates a new quote. Return its current state, not
            // a historical ACTIVE command result which could prompt collection.
            let current = self.checkout_record(view.checkout_id, false).await?;
            return self.recover_checkout(current).await;
        }
        self.lock_finance_store_time().await?;
        let (status, version, _) = self.checkout_ticket(ticket).await?;
        if status != "OPEN" {
            return Err(TicketError::TicketLocked);
        }
        if version != input.expected_version {
            return Err(TicketError::VersionConflict);
        }
        self.ensure_no_financial_lock(ticket).await?;
        self.lock_checkout_shift(input.register_id, input.shift_id)
            .await?;
        let timezone_valid:bool=sqlx::query_scalar("SELECT EXISTS(SELECT 1 FROM pos.stores s
            JOIN pg_catalog.pg_timezone_names tz ON tz.name=s.timezone WHERE (s.tenant_id,s.id)=($1,$2))")
            .bind(self.actor.tenant_id).bind(self.actor.store_id)
            .fetch_one(self.tx.as_mut()).await.map_err(unavailable)?;
        if !timezone_valid {
            return Err(TicketError::BusinessRuleViolation);
        }
        // The only currently supported synthetic discount rounding is the
        // reviewed half-up algorithm. Deployment still requires owner/tax approval.
        if input.discount.as_ref().is_some_and(|d| {
            matches!(d.policy,
            pos_application::tickets::checkout::CheckoutDiscountPolicy::Percent{rounding,..}
            if rounding != pos_application::finance::RoundingMode::HalfUp)
        }) {
            return Err(TicketError::BusinessRuleViolation);
        }
        let proposed_policy = input
            .discount
            .as_ref()
            .map(|d| DiscountPolicy::from(d.policy))
            .unwrap_or_default();
        let calculated = self
            .transfer_quote_with_discount(ticket, proposed_policy)
            .await?;
        let new_discount =
            Lak::checked_sum(calculated.newly_frozen.iter().map(|u| u.new_discount_lak))
                .map_err(|_| TicketError::BusinessRuleViolation)?;
        let discount = if let Some(proposed) = &input.discount {
            if new_discount.is_zero() {
                return Err(TicketError::BusinessRuleViolation);
            }
            let applied = AppliedCheckoutDiscount {
                policy: proposed.policy,
                reason: reason(&proposed.reason)?.to_owned(),
                amount_lak: new_discount,
            };
            self.require_discount(&applied).await?;
            Some(applied)
        } else {
            None
        };
        let quote = calculated.quote;
        if quote.active_units.is_empty() {
            return Err(TicketError::BusinessRuleViolation);
        }
        self.require_collect(quote.total_due_lak.get()).await?;
        let next = bump(version)?;
        let mut snapshot = json!(quote);
        if let Some(applied) = &discount {
            snapshot["checkout_discount"] = json!(applied);
        }
        sqlx::query(
            "INSERT INTO pos.checkout_sessions
             (tenant_id,store_id,id,ticket_id,ticket_version,total_due,status,actor_id,expires_at,quote_snapshot,register_id,shift_id)
             VALUES ($1,$2,$3,$4,$5,$6,'ACTIVE',$7,clock_timestamp()+interval '10 minutes',$8,$9,$10)",
        )
        .bind(self.actor.tenant_id).bind(self.actor.store_id).bind(input.checkout_id).bind(ticket).bind(next)
        .bind(quote.total_due_lak.get()).bind(self.actor.membership_id).bind(snapshot)
        .bind(input.register_id).bind(input.shift_id)
        .execute(self.tx.as_mut()).await.map_err(ticket_write_error)?;
        self.set_checkout_ticket_state(ticket, "CHECKOUT", next)
            .await?;
        let stored = self.checkout_record(input.checkout_id, false).await?;
        self.finish_checkout_change(&stored.view, action, request, None, false)
            .await?;
        self.record_command(input.command_id, action, &hash, &stored.view)
            .await?;
        self.authorize_checkout(&stored).await?;
        if let Some(discount) = &stored.view.discount {
            self.require_discount(discount).await?;
        }
        Ok(stored.view)
    }

    pub async fn change_checkout(
        &mut self,
        id: Uuid,
        change: CheckoutChange,
        request: Uuid,
    ) -> TicketResult<CheckoutCommandResult> {
        self.require_collect(0).await?;
        let (command, expected, action) = change.identity();
        if id.is_nil() || command.is_nil() || expected < 1 {
            return Err(AuthError::InvalidRequest.into());
        }
        let hash = match &change {
            CheckoutChange::Cancel(input) => request_hash(&(id, input))?,
            CheckoutChange::Review(input) => request_hash(&(id, input))?,
            CheckoutChange::Commit(input) => request_hash(&(id, input))?,
        };
        let first = self.checkout_record(id, false).await?;
        self.authorize_checkout(&first).await?;
        if let Some(result) = self
            .lock_and_replay::<CheckoutCommandResult>(command, action, &hash)
            .await?
        {
            if self.actor.role == Role::Owner {
                self.require_recent_owner_for_ticket().await?;
            }
            return Ok(result);
        }
        self.lock_finance_store_time().await?;
        let (ticket_status, ticket_version, name) =
            self.checkout_ticket(first.view.ticket_id).await?;
        let row = self.checkout_record(id, true).await?;
        self.authorize_checkout(&row).await?;
        if row.view.checkout_version != expected {
            return Err(TicketError::VersionConflict);
        }
        if ticket_status != "CHECKOUT" || !matches!(row.view.status.as_str(), "ACTIVE" | "REVIEW") {
            return Err(TicketError::TicketLocked);
        }
        if row.frozen_ticket_version.checked_add(expected - 1) != Some(ticket_version) {
            return Err(TicketError::VersionConflict);
        }
        let reviewing = row.view.status == "REVIEW";
        let next = bump(ticket_version)?;
        let (checkout_status, next_ticket, note, outcome, needs_route) = match change {
            CheckoutChange::Review(input) => {
                if reviewing {
                    return Err(TicketError::PaymentReviewRequired);
                }
                (
                    "REVIEW",
                    "CHECKOUT",
                    Some(reason(&input.reason)?.to_owned()),
                    "FUNDS_UNCERTAIN",
                    false,
                )
            }
            CheckoutChange::Cancel(input) => {
                if !input.no_funds_collected {
                    return Err(TicketError::PaymentReviewRequired);
                }
                if reviewing {
                    self.require_recent_owner_for_ticket().await?;
                }
                let status = if row.expired { "EXPIRED" } else { "CANCELLED" };
                (
                    status,
                    "OPEN",
                    Some(reason(&input.reason)?.to_owned()),
                    "NO_FUNDS",
                    false,
                )
            }
            CheckoutChange::Commit(input) => {
                if let Some(discount) = &row.view.discount {
                    self.require_discount(discount).await?;
                }
                if row.expired && !reviewing {
                    return Err(TicketError::PaymentReviewRequired);
                }
                let resolution = match (reviewing, input.review_resolution.as_deref()) {
                    (true, Some(why)) => {
                        self.require_recent_owner_for_ticket().await?;
                        Some(reason(why)?.to_owned())
                    }
                    (true, None) => return Err(TicketError::PaymentReviewRequired),
                    (false, Some(_)) => return Err(AuthError::InvalidRequest.into()),
                    (false, None) => None,
                };
                if input.authorize_zero_total {
                    self.require_recent_owner_for_ticket().await?;
                }
                let plan = input.settlement(row.view.quote.total_due_lak)?;
                let series = self
                    .lock_checkout_shift(row.view.register_id, row.view.shift_id)
                    .await?;
                match self
                    .settle_checkout(&row.view, &name, series, &input, &plan)
                    .await?
                {
                    SettlementOutcome::Applied { needs_route } => {
                        ("COMMITTED", "CLOSED", resolution, "COMMITTED", needs_route)
                    }
                    SettlementOutcome::TransferReferenceConflict => (
                        "REVIEW",
                        "CHECKOUT",
                        Some(
                            "Confirmed transfer reference already recorded; reconcile funds"
                                .to_owned(),
                        ),
                        "TRANSFER_REFERENCE_CONFLICT",
                        false,
                    ),
                }
            }
        };
        sqlx::query(
            "UPDATE pos.checkout_sessions SET status=$4, version=$5, funds_review=($4='REVIEW')
                     WHERE (tenant_id,store_id,id)=($1,$2,$3)",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(id)
        .bind(checkout_status)
        .bind(bump(expected)?)
        .execute(self.tx.as_mut())
        .await
        .map_err(ticket_write_error)?;
        self.set_checkout_ticket_state(row.view.ticket_id, next_ticket, next)
            .await?;
        let stored = self.checkout_record(id, false).await?;
        self.finish_checkout_change(&stored.view, action, request, note.as_deref(), needs_route)
            .await?;
        sqlx::query(
            "INSERT INTO pos.payment_attempts
              (tenant_id,store_id,id,checkout_id,command_id,outcome,review_reason)
              VALUES ($1,$2,gen_random_uuid(),$3,$4,$5,$6)",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(id)
        .bind(command)
        .bind(outcome)
        .bind(note)
        .execute(self.tx.as_mut())
        .await
        .map_err(ticket_write_error)?;
        if self.actor.role == Role::Owner {
            self.require_recent_owner_for_ticket().await?;
        }
        self.authorize_checkout(&stored).await?;
        if stored.view.status == "COMMITTED"
            && let Some(discount) = &stored.view.discount
        {
            self.require_discount(discount).await?;
        }
        let result = CheckoutCommandResult {
            view: stored.view,
            transfer_reference_conflict: outcome == "TRANSFER_REFERENCE_CONFLICT",
        };
        self.record_command(command, action, &hash, &result).await?;
        Ok(result)
    }

    async fn set_checkout_ticket_state(
        &mut self,
        id: Uuid,
        status: &str,
        version: i64,
    ) -> TicketResult<()> {
        sqlx::query(
            "UPDATE pos.tickets SET status=$4, version=$5, bill_requested=false,
            closed_at=CASE WHEN $4='CLOSED' THEN GREATEST(clock_timestamp(),opened_at) END
            WHERE (tenant_id,store_id,id)=($1,$2,$3)",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(id)
        .bind(status)
        .bind(version)
        .execute(self.tx.as_mut())
        .await
        .map_err(ticket_write_error)?;
        Ok(())
    }

    async fn finish_checkout_change(
        &mut self,
        view: &CheckoutView,
        action: &str,
        request: Uuid,
        note: Option<&str>,
        needs_route: bool,
    ) -> TicketResult<()> {
        let payload =
            json!({"ticket_id":view.ticket_id,"checkout_id":view.checkout_id,"status":view.status});
        self.insert_audit(
            action,
            "checkout",
            Some(view.checkout_id),
            request,
            None,
            json!({"state":payload,"reason":note,"version":view.checkout_version,"checkout_discount":view.discount}),
        )
        .await?;
        self.append_ticket_event(
            "ticket.checkout_changed",
            view.ticket_id,
            view.ticket_version,
            payload,
        )
        .await?;
        if view.status == "COMMITTED" {
            let payment = view.payment_id.ok_or(AuthError::Unavailable)?;
            let receipt = view.receipt_id.ok_or(AuthError::Unavailable)?;
            let cursor = self.append_store_event("payment.committed", payment, 1,
                json!({"roles":["OWNER","STAFF"],"capability":"receipt.read"}),
                json!({"ticket_id":view.ticket_id,"checkout_id":view.checkout_id,"payment_id":payment,"receipt_id":receipt}),
            ).await?;
            if needs_route {
                // Deferred routing can resolve the immutable receipt without repeating the sale.
                sqlx::query("INSERT INTO pos.outbox_events (tenant_id,store_id,id,event_id,consumer)
                             SELECT $1,$2,gen_random_uuid(),event_id,'receipt_print'
                             FROM pos.store_event_stream WHERE (tenant_id,store_id,cursor)=($1,$2,$3)")
                    .bind(self.actor.tenant_id).bind(self.actor.store_id).bind(cursor)
                    .execute(self.tx.as_mut()).await.map_err(ticket_write_error)?;
            }
        }
        Ok(())
    }
}
