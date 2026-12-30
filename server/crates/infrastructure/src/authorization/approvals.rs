//! Persist exact, short-lived approval decisions within the authorized store.

use pos_application::{
    approval::{APPROVAL_SECONDS, ExactCancellation, OwnerDecision},
    authentication::AuthError,
    authorization::{Capability, Decision, Resource, Role, authorize},
};
use serde::Serialize;
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use sqlx::{PgConnection, Row};
use uuid::Uuid;

use super::StoreAuthorization;

const ACTION: &str = "ticket.cancel_started";
const MAX_JSON_LAK: i64 = 9_007_199_254_740_991;

pub type Result<T> = std::result::Result<T, ApprovalError>;

#[derive(Debug)]
pub enum ApprovalError {
    Auth(AuthError),
    NotFound,
    VersionConflict,
    ApprovalUnavailable,
}

impl From<AuthError> for ApprovalError {
    fn from(value: AuthError) -> Self {
        Self::Auth(value)
    }
}

#[derive(Serialize)]
pub struct ApprovalView {
    pub approval_id: Uuid,
    pub requester_id: Uuid,
    pub approver_id: Option<Uuid>,
    pub action: String,
    pub payload_hash: String,
    pub status: String,
    pub expires_at_unix: i64,
    pub details: Value,
}

type UnitRow = (
    Uuid,
    Option<Uuid>,
    Option<i64>,
    Option<String>,
    String,
    i64,
    Option<Uuid>,
);

pub(super) struct LockedCancellation {
    details: Value,
    pub(super) started_lak: i64,
    pub(super) has_started: bool,
    pub(super) waiting_lak: Option<i64>,
}

impl StoreAuthorization<'_> {
    pub async fn list_approvals(
        &mut self,
        after: Option<Uuid>,
        limit: u16,
    ) -> Result<Vec<ApprovalView>> {
        self.check_current_actor().await?;
        if !matches!(self.actor.role, Role::Owner | Role::Staff) {
            return Err(AuthError::Forbidden.into());
        }
        if !(1..=50).contains(&limit) {
            return Err(AuthError::InvalidRequest.into());
        }
        let rows = sqlx::query(
            "SELECT id, requester_id, approver_id, action, encode(payload_hash, 'hex') AS payload_hash,
                    cancellation, floor(extract(epoch FROM expires_at))::bigint AS expires_at_unix,
                    CASE WHEN expires_at <= statement_timestamp() AND status IN ('PENDING', 'APPROVED')
                         THEN 'EXPIRED' ELSE status END AS visible_status
             FROM pos.approval_requests WHERE (tenant_id, store_id) = ($1, $2)
                 AND ($3::uuid IS NULL OR id > $3)
             ORDER BY id LIMIT $4",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(after)
        .bind(i64::from(limit) + 1)
        .fetch_all(self.tx.as_mut())
        .await
        .map_err(db_error)?;
        rows.into_iter()
            .map(|row| {
                Ok(ApprovalView {
                    approval_id: row.try_get("id").map_err(db_error)?,
                    requester_id: row.try_get("requester_id").map_err(db_error)?,
                    approver_id: row.try_get("approver_id").map_err(db_error)?,
                    action: row.try_get("action").map_err(db_error)?,
                    payload_hash: row.try_get("payload_hash").map_err(db_error)?,
                    status: row.try_get("visible_status").map_err(db_error)?,
                    expires_at_unix: row.try_get("expires_at_unix").map_err(db_error)?,
                    details: row.try_get("cancellation").map_err(db_error)?,
                })
            })
            .collect()
    }

    pub async fn request_cancellation_approval(
        &mut self,
        command: Uuid,
        operation: &ExactCancellation,
        request: Uuid,
    ) -> Result<Uuid> {
        self.require_staff().await?;
        let action_hash = operation.payload_hash();
        if !self
            .reserve(command, "approval.request", &action_hash, command)
            .await?
        {
            self.require_staff().await?;
            let replayable: bool = sqlx::query_scalar(
                "SELECT EXISTS (
                     SELECT 1 FROM pos.approval_requests
                     WHERE (tenant_id,store_id,id) = ($1,$2,$3) AND requester_id = $4
                       AND requester_epoch = $5 AND payload_hash = $6
                 )",
            )
            .bind(self.actor.tenant_id)
            .bind(self.actor.store_id)
            .bind(command)
            .bind(self.actor.membership_id)
            .bind(self.actor.permission_epoch)
            .bind(action_hash.as_slice())
            .fetch_one(self.tx.as_mut())
            .await
            .map_err(db_error)?;
            if !replayable {
                return Err(ApprovalError::ApprovalUnavailable);
            }
            return Ok(command);
        }
        let locked = self.lock_cancellation_target(operation).await?;
        self.require_staff().await?;
        if !self
            .requester_can_cancel(self.actor.membership_id, &locked)
            .await?
        {
            return Err(AuthError::Forbidden.into());
        }
        let operation = operation.request();
        let inserted = sqlx::query(
            "INSERT INTO pos.approval_requests
                (tenant_id,store_id,id,requester_id,action,target_id,target_version,payload_hash,status,
                 reason,expires_at,cancellation,requester_epoch)
             SELECT $1,$2,$3,$4,$5,$6,$7,$8,'PENDING',$9,
                    clock_timestamp() + make_interval(secs => $10::int),$11,$12
             WHERE pos_private.active_approval_member($1,$2,$4,'STAFF',$12)
               AND EXISTS (
                   SELECT 1 FROM pos.devices
                   WHERE (tenant_id,store_id,id,membership_id) = ($1,$2,$13,$4) AND status = 'ACTIVE'
               )",
        )
        .bind(self.actor.tenant_id).bind(self.actor.store_id).bind(command).bind(self.actor.membership_id)
        .bind(ACTION).bind(operation.target_id).bind(operation.target_version).bind(action_hash.as_slice())
        .bind(&operation.reason).bind(APPROVAL_SECONDS).bind(locked.details).bind(self.actor.permission_epoch)
        .bind(self.actor.device_id)
        .execute(self.tx.as_mut()).await.map_err(db_error)?;
        if inserted.rows_affected() != 1 {
            return Err(AuthError::Rejected.into());
        }
        self.audit("approval.requested", command, request).await?;
        Ok(command)
    }

    pub async fn decide_cancellation_approval(
        &mut self,
        approval: Uuid,
        command: Uuid,
        payload_hash: &str,
        decision: OwnerDecision,
        request: Uuid,
    ) -> Result<()> {
        self.check_current_actor().await?;
        if self.actor.role != Role::Owner {
            return Err(AuthError::Forbidden.into());
        }
        if self.actor.approval_authority.is_none() {
            return Err(AuthError::ReauthenticationRequired.into());
        }
        if payload_hash.len() != 64
            || !payload_hash
                .bytes()
                .all(|byte| byte.is_ascii_digit() || (b'a'..=b'f').contains(&byte))
        {
            return Err(AuthError::InvalidRequest.into());
        }
        let record: Option<(Value, Uuid, i64)> = sqlx::query_as(
            "SELECT cancellation, requester_id, requester_epoch
             FROM pos.approval_requests
             WHERE (tenant_id,store_id,id) = ($1,$2,$3) AND payload_hash = decode($4,'hex')",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(approval)
        .bind(payload_hash)
        .fetch_optional(self.tx.as_mut())
        .await
        .map_err(db_error)?;
        let (details, requester, epoch) = record.ok_or(ApprovalError::NotFound)?;
        let (status, audit) = match decision {
            OwnerDecision::Approve => ("APPROVED", "approval.approved"),
            OwnerDecision::Deny => ("DENIED", "approval.denied"),
        };
        let mut digest = Sha256::new();
        digest.update(approval.as_bytes());
        digest.update(payload_hash);
        digest.update(status);
        let command_hash: [u8; 32] = digest.finalize().into();
        if !self
            .reserve(command, "approval.decision", &command_hash, approval)
            .await?
        {
            self.lock_current_owner().await?;
            return Ok(());
        }
        let operation = serde_json::from_value(details["operation"].clone())
            .map_err(|_| AuthError::Unavailable)?;
        let operation = ExactCancellation::new(operation)?;
        let locked = self.lock_cancellation_target(&operation).await?;
        if locked.details != details {
            return Err(ApprovalError::VersionConflict);
        }
        self.lock_approval_transition(approval, "PENDING").await?;
        if !self.requester_can_cancel(requester, &locked).await? {
            return Err(ApprovalError::ApprovalUnavailable);
        }
        let (session_deadline_ms, mfa_deadline_ms) = self.lock_current_owner().await?;
        let changed = sqlx::query(
            "UPDATE pos.approval_requests SET status = $4, approver_id = $5
             WHERE (tenant_id,store_id,id) = ($1,$2,$3) AND status = 'PENDING'
               AND expires_at > clock_timestamp()
               AND pos_private.active_approval_member($1,$2,$6,'STAFF',$7)
               AND pos_private.active_approval_member($1,$2,$5,'OWNER',$8)
               AND floor(extract(epoch FROM clock_timestamp()) * 1000)::bigint < LEAST($9::bigint,$10::bigint)
               AND cancellation = $11 AND payload_hash = decode($12,'hex')",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(approval)
        .bind(status)
        .bind(self.actor.membership_id)
        .bind(requester)
        .bind(epoch)
        .bind(self.actor.permission_epoch)
        .bind(session_deadline_ms)
        .bind(mfa_deadline_ms)
        .bind(details)
        .bind(payload_hash)
        .execute(self.tx.as_mut())
        .await
        .map_err(db_error)?;
        if changed.rows_affected() != 1 {
            self.check_owner_deadlines(session_deadline_ms, mfa_deadline_ms)
                .await?;
            return Err(ApprovalError::ApprovalUnavailable);
        }
        self.audit(audit, approval, request).await
    }

    /// Consume authority only in the transaction that will apply the actual
    /// cancellation. The caller commits this transaction after the domain write.
    pub async fn consume_cancellation_approval(
        &mut self,
        approval: Uuid,
        operation: &ExactCancellation,
        request: Uuid,
    ) -> Result<()> {
        self.require_staff().await?;
        let locked = self.lock_cancellation_target(operation).await?;
        self.lock_approval_transition(approval, "APPROVED").await?;
        self.require_staff().await?;
        if !self
            .requester_can_cancel(self.actor.membership_id, &locked)
            .await?
        {
            return Err(AuthError::Forbidden.into());
        }
        let changed = sqlx::query(
            "UPDATE pos.approval_requests SET status = 'CONSUMED', consumed_at = clock_timestamp()
             WHERE (tenant_id,store_id,id) = ($1,$2,$3) AND requester_id = $4 AND requester_epoch = $5
               AND action = $6 AND target_id = $7 AND target_version = $8 AND payload_hash = $9
               AND cancellation = $10 AND status = 'APPROVED' AND expires_at > clock_timestamp()
               AND pos_private.active_approval_member($1,$2,approver_id,'OWNER',NULL)
               AND pos_private.active_approval_member($1,$2,$4,'STAFF',$5)
               AND EXISTS (
                   SELECT 1 FROM pos.devices
                   WHERE (tenant_id,store_id,id,membership_id) = ($1,$2,$11,$4) AND status = 'ACTIVE'
               )",
        )
        .bind(self.actor.tenant_id).bind(self.actor.store_id).bind(approval).bind(self.actor.membership_id)
        .bind(self.actor.permission_epoch).bind(ACTION).bind(operation.request().target_id)
        .bind(operation.request().target_version).bind(operation.payload_hash().as_slice())
        .bind(locked.details).bind(self.actor.device_id)
        .execute(self.tx.as_mut()).await.map_err(db_error)?;
        if changed.rows_affected() != 1 {
            return Err(ApprovalError::ApprovalUnavailable);
        }
        self.audit("approval.consumed", approval, request).await
    }

    /// Share the locked scope with a downstream business write.
    pub fn connection(&mut self) -> &mut PgConnection {
        self.tx.as_mut()
    }

    async fn require_staff(&mut self) -> Result<()> {
        self.check_current_actor().await?;
        if self.actor.role != Role::Staff {
            return Err(AuthError::Forbidden.into());
        }
        Ok(())
    }

    async fn requester_can_cancel(
        &mut self,
        member: Uuid,
        target: &LockedCancellation,
    ) -> Result<bool> {
        let started = Capability::TicketCancelStarted;
        let can_start = authorize(
            Role::Staff,
            started,
            self.staff_grant(member, started).await?,
            Resource::Store,
            Some(target.started_lak),
        ) == Decision::OwnerApprovalRequired;
        let Some(waiting_lak) = target.waiting_lak else {
            return Ok(can_start);
        };
        let waiting = Capability::TicketCancelWaiting;
        let can_wait = authorize(
            Role::Staff,
            waiting,
            self.staff_grant(member, waiting).await?,
            Resource::Store,
            Some(waiting_lak),
        ) == Decision::Allowed;
        Ok(can_start && can_wait)
    }

    pub(super) async fn require_recent_owner_for_ticket(
        &mut self,
    ) -> std::result::Result<(), AuthError> {
        self.lock_current_owner()
            .await
            .map(|_| ())
            .map_err(|error| match error {
                ApprovalError::Auth(auth) => auth,
                _ => AuthError::Unavailable,
            })
    }

    async fn lock_current_owner(&mut self) -> Result<(i64, i64)> {
        if self.owner_guard.is_none() {
            let authority = self
                .actor
                .approval_authority
                .as_ref()
                .ok_or(AuthError::ReauthenticationRequired)?;
            self.owner_guard = Some(authority.lock().await?);
        }
        self.check_current_actor().await?;
        let guard = self
            .owner_guard
            .as_ref()
            .ok_or(AuthError::ReauthenticationRequired)?;
        let deadlines = (guard.session_deadline_ms, guard.mfa_deadline_ms);
        self.check_owner_deadlines(deadlines.0, deadlines.1).await?;
        Ok(deadlines)
    }

    async fn check_owner_deadlines(
        &mut self,
        session_deadline_ms: i64,
        mfa_deadline_ms: i64,
    ) -> Result<()> {
        let now: i64 = sqlx::query_scalar(
            "SELECT floor(extract(epoch FROM clock_timestamp()) * 1000)::bigint",
        )
        .fetch_one(self.tx.as_mut())
        .await
        .map_err(db_error)?;
        if now >= session_deadline_ms {
            return Err(AuthError::Rejected.into());
        }
        if now >= mfa_deadline_ms {
            return Err(AuthError::ReauthenticationRequired.into());
        }
        Ok(())
    }

    async fn lock_approval_transition(&mut self, approval: Uuid, status: &str) -> Result<()> {
        sqlx::query_scalar::<_, Uuid>(
            "SELECT id FROM pos.approval_requests
             WHERE (tenant_id,store_id,id) = ($1,$2,$3) AND status = $4 FOR UPDATE",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(approval)
        .bind(status)
        .fetch_optional(self.tx.as_mut())
        .await
        .map_err(db_error)?
        .ok_or(ApprovalError::ApprovalUnavailable)?;
        Ok(())
    }

    async fn lock_cancellation_target(
        &mut self,
        exact: &ExactCancellation,
    ) -> Result<LockedCancellation> {
        let locked = self.lock_selected_cancellation(exact).await?;
        if !locked.has_started {
            return Err(ApprovalError::VersionConflict);
        }
        Ok(locked)
    }

    pub(super) async fn lock_selected_cancellation(
        &mut self,
        exact: &ExactCancellation,
    ) -> Result<LockedCancellation> {
        let operation = exact.request();
        let ticket: Option<(i64, String)> = sqlx::query_as(
            "SELECT version, status FROM pos.tickets
             WHERE (tenant_id, store_id, id) = ($1,$2,$3) FOR UPDATE",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(operation.target_id)
        .fetch_optional(self.tx.as_mut())
        .await
        .map_err(db_error)?;
        let (version, status) = ticket.ok_or(ApprovalError::NotFound)?;
        if version != operation.target_version || status != "OPEN" {
            return Err(ApprovalError::VersionConflict);
        }
        let unit_ids: Vec<Uuid> = operation.units.iter().map(|unit| unit.unit_id).collect();
        // Acquire production rows in the same UUID order as KDS transitions,
        // then unit rows. The ticket lock prevents transfer/cancellation races.
        sqlx::query(
            "SELECT j.id FROM pos.production_jobs j
             JOIN pos.order_units u ON (u.tenant_id,u.store_id,u.id) = (j.tenant_id,j.store_id,j.order_unit_id)
             WHERE (u.tenant_id,u.store_id,u.current_ticket_id) = ($1,$2,$3)
               AND u.id = ANY($4) AND u.voided_at IS NULL
             ORDER BY j.id FOR UPDATE OF j",
        )
        .bind(self.actor.tenant_id).bind(self.actor.store_id).bind(operation.target_id).bind(&unit_ids)
        .fetch_all(self.tx.as_mut()).await.map_err(db_error)?;
        let mut rows: Vec<UnitRow> = sqlx::query_as(
            "SELECT u.id,j.id,j.version,j.status,l.product_name,l.unit_price,l.station_id
             FROM pos.order_units u
             JOIN pos.order_lines l ON (l.tenant_id,l.store_id,l.id) = (u.tenant_id,u.store_id,u.order_line_id)
             LEFT JOIN pos.production_jobs j ON (j.tenant_id,j.store_id,j.order_unit_id) = (u.tenant_id,u.store_id,u.id)
             WHERE (u.tenant_id,u.store_id,u.current_ticket_id) = ($1,$2,$3)
               AND u.id = ANY($4) AND u.voided_at IS NULL
             ORDER BY u.id FOR UPDATE OF u",
        )
        .bind(self.actor.tenant_id).bind(self.actor.store_id).bind(operation.target_id).bind(&unit_ids)
        .fetch_all(self.tx.as_mut()).await.map_err(db_error)?;
        if rows.len() != operation.units.len() {
            return Err(ApprovalError::VersionConflict);
        }
        // Approval details retain the canonical unit order used by existing requests.
        rows.sort_unstable_by_key(|row| row.0);
        let mut units = Vec::with_capacity(rows.len());
        let mut gross_lak = 0i64;
        let mut started_lak = 0i64;
        let mut has_started = false;
        let mut waiting_lak = None;
        for ((unit, job, version, status, name, price, line_station), expected) in
            rows.into_iter().zip(&operation.units)
        {
            if (unit, job, version) != (expected.unit_id, expected.job_id, expected.job_version) {
                return Err(ApprovalError::VersionConflict);
            }
            let is_waiting = match (job, version, status.as_deref(), line_station) {
                (None, None, None, None) => true,
                (Some(_), Some(_), Some("WAITING"), Some(_)) => true,
                (Some(_), Some(_), Some("PREPARING" | "READY"), Some(_)) => false,
                _ => return Err(ApprovalError::VersionConflict),
            };
            gross_lak = gross_lak
                .checked_add(price)
                .filter(|total| *total <= MAX_JSON_LAK)
                .ok_or(AuthError::InvalidRequest)?;
            if is_waiting {
                *waiting_lak.get_or_insert(0) += price;
            } else {
                has_started = true;
                started_lak += price;
            }
            units.push(json!({"unit_id": unit, "product_name": name, "unit_price_lak": price}));
        }
        Ok(LockedCancellation {
            details: json!({"operation": operation, "affected_units": units, "affected_gross_lak": gross_lak}),
            started_lak,
            has_started,
            waiting_lak,
        })
    }

    async fn reserve(
        &mut self,
        command: Uuid,
        action: &str,
        hash: &[u8; 32],
        approval: Uuid,
    ) -> Result<bool> {
        if command.is_nil() {
            return Err(AuthError::InvalidRequest.into());
        }
        let actor = &self.actor;
        let claimed = sqlx::query(
            "INSERT INTO pos.processed_commands (tenant_id,store_id,actor_id,command_id,action,request_hash,result)
             VALUES ($1,$2,$3,$4,$5,$6,jsonb_build_object('approval_id',$7::uuid))
             ON CONFLICT (tenant_id,command_id) DO NOTHING",
        )
        .bind(actor.tenant_id).bind(actor.store_id).bind(actor.membership_id)
        .bind(command).bind(action).bind(hash.as_slice()).bind(approval)
        .execute(self.tx.as_mut()).await.map_err(db_error)?;
        if claimed.rows_affected() == 1 {
            return Ok(true);
        }
        let prior: Option<Vec<u8>> = sqlx::query_scalar(
            "SELECT request_hash FROM pos.processed_commands
             WHERE (tenant_id,store_id,actor_id,command_id,action) = ($1,$2,$3,$4,$5)",
        )
        .bind(actor.tenant_id)
        .bind(actor.store_id)
        .bind(actor.membership_id)
        .bind(command)
        .bind(action)
        .fetch_optional(self.tx.as_mut())
        .await
        .map_err(db_error)?;
        if prior.as_deref() != Some(hash.as_slice()) {
            return Err(AuthError::Conflict.into());
        }
        Ok(false)
    }

    async fn audit(&mut self, action: &str, approval: Uuid, request: Uuid) -> Result<()> {
        sqlx::query(
            "INSERT INTO pos.audit_events
                (tenant_id,store_id,id,actor_id,device_id,action,target_type,target_id,request_id)
             VALUES ($1,$2,$3,$4,$5,$6,'APPROVAL',$7,$8)",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(Uuid::new_v4())
        .bind(self.actor.membership_id)
        .bind(self.actor.device_id)
        .bind(action)
        .bind(approval)
        .bind(request)
        .execute(self.tx.as_mut())
        .await
        .map_err(db_error)?;
        Ok(())
    }
}

fn db_error(error: sqlx::Error) -> ApprovalError {
    if error
        .as_database_error()
        .and_then(|error| error.constraint())
        == Some("approval_transition_available")
    {
        ApprovalError::ApprovalUnavailable
    } else {
        AuthError::Unavailable.into()
    }
}
