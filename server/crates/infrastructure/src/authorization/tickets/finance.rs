//! FIN-03 uses the checkout ticket transaction, authorization and event primitives.
use pos_application::{
    finance::{
        CURRENCY_LAK, CashMovementEntry, CashMovementKind, Lak, ShiftReconciliation, SignedLak,
        operations::{CloseShift, ManualMovement, MoveCash, OpenShift},
        reconcile_shift_cash,
    },
    tickets::checkout::reason,
};

use super::*;

mod refund;

struct ShiftState {
    id: Uuid,
    register_id: Uuid,
    version: i64,
    opening_cash: i64,
}

fn validate_command(command: Uuid, id: Uuid, version: i64) -> TicketResult<()> {
    if command.is_nil() || id.is_nil() || !(1..=MAX_LAK).contains(&version) {
        return Err(AuthError::InvalidRequest.into());
    }
    Ok(())
}

impl StoreAuthorization<'_> {
    pub(super) async fn lock_finance_store_time(&mut self) -> TicketResult<()> {
        // Same store key as edit_owner_store_profile. Take this before register,
        // shift, ticket or receipt locks, and hold it through the ledger commit.
        sqlx::query(
            "SELECT pg_advisory_xact_lock_shared(hashtextextended(
            $1::uuid::text||':'||$2::uuid::text,202612310042))",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .execute(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        Ok(())
    }

    async fn finance_grant(
        &mut self,
        capability: Capability,
        amount: Option<i64>,
    ) -> TicketResult<()> {
        if self.check(capability, Target::Store, amount).await? != Decision::Allowed {
            return Err(AuthError::Forbidden.into());
        }
        Ok(())
    }

    async fn active_finance_register(&mut self, register: Uuid) -> TicketResult<()> {
        self.require_register_binding(register).await?;
        let found: Option<Uuid> = sqlx::query_scalar(
            "SELECT id FROM pos.registers WHERE (tenant_id,store_id,id)=($1,$2,$3) AND active FOR UPDATE",
        ).bind(self.actor.tenant_id).bind(self.actor.store_id).bind(register)
            .fetch_optional(self.tx.as_mut()).await.map_err(unavailable)?;
        if found.is_none() {
            return Err(TicketError::NotFound);
        }
        Ok(())
    }

    async fn locked_finance_shift(&mut self, shift: Uuid) -> TicketResult<ShiftState> {
        let (id, register_id, version, opening_cash, closed) = sqlx::query_as(
            "SELECT id,register_id,version,opening_cash,closed_at IS NOT NULL AS closed
              FROM pos.shifts WHERE (tenant_id,store_id,id)=($1,$2,$3) FOR UPDATE",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(shift)
        .fetch_optional(self.tx.as_mut())
        .await
        .map_err(unavailable)?
        .ok_or(TicketError::NotFound)?;
        self.require_register_binding(register_id).await?;
        if closed {
            return Err(TicketError::TicketLocked);
        }
        Ok(ShiftState {
            id,
            register_id,
            version,
            opening_cash,
        })
    }

    pub(super) async fn validate_finance_cash(&mut self, shift: Uuid) -> TicketResult<()> {
        let state = self.locked_finance_shift(shift).await?;
        self.reconcile_finance_shift(&state, Lak::ZERO).await?;
        Ok(())
    }

    pub(super) async fn advance_finance_shift(&mut self, shift: Uuid) -> TicketResult<i64> {
        sqlx::query_scalar(
            "UPDATE pos.shifts SET version=version+1 WHERE (tenant_id,store_id,id)=($1,$2,$3)
             AND closed_at IS NULL AND version<$4 RETURNING version",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(shift)
        .bind(MAX_LAK)
        .fetch_optional(self.tx.as_mut())
        .await
        .map_err(ticket_write_error)?
        .ok_or(TicketError::BusinessRuleViolation)
    }

    pub async fn finance_shifts(
        &mut self,
        register: Option<Uuid>,
        after: Option<Uuid>,
        limit: u16,
    ) -> TicketResult<Value> {
        if !(1..=100).contains(&limit) || after.is_some_and(|id| id.is_nil()) {
            return Err(AuthError::InvalidRequest.into());
        }
        let expected = self
            .check(Capability::ShiftExpectedCashRead, Target::Store, None)
            .await?
            == Decision::Allowed;
        if !expected
            && self
                .check(Capability::ShiftOpen, Target::Store, None)
                .await?
                != Decision::Allowed
            && self
                .check(Capability::ShiftClose, Target::Store, None)
                .await?
                != Decision::Allowed
            && self
                .check(Capability::ShiftCashMove, Target::Store, Some(0))
                .await?
                != Decision::Allowed
        {
            return Err(AuthError::Forbidden.into());
        }
        let register = if let Some(device) = self.actor.device_id {
            let bound: Option<Uuid> = sqlx::query_scalar(
                "SELECT register_id FROM pos.devices WHERE (tenant_id,store_id,id)=($1,$2,$3) AND status='ACTIVE'",
            ).bind(self.actor.tenant_id).bind(self.actor.store_id).bind(device)
                .fetch_optional(self.tx.as_mut()).await.map_err(unavailable)?.flatten();
            let bound = bound.ok_or(AuthError::Forbidden)?;
            if register.is_some_and(|id| id != bound) {
                return Err(AuthError::Forbidden.into());
            }
            Some(bound)
        } else {
            register
        };
        if let Some(after) = after {
            let exists: bool = sqlx::query_scalar(
                "SELECT EXISTS (SELECT 1 FROM pos.shifts WHERE (tenant_id,store_id,id)=($1,$2,$3)
                    AND ($4::uuid IS NULL OR register_id=$4))",
            )
            .bind(self.actor.tenant_id)
            .bind(self.actor.store_id)
            .bind(after)
            .bind(register)
            .fetch_one(self.tx.as_mut())
            .await
            .map_err(unavailable)?;
            if !exists {
                return Err(TicketError::NotFound);
            }
        }
        let mut rows: Vec<(Uuid, Value)> = sqlx::query_as(
            "SELECT id,jsonb_build_object('shift_id',id,'register_id',register_id,'version',version,
                  'opening_cash_lak',opening_cash,'opened_at',opened_at,'closed_at',closed_at,
                  'opened_business_date',opened_business_date,'closed_business_date',closed_business_date)
                 || CASE WHEN $6 THEN jsonb_build_object('expected_cash_lak',expected_at_close,
                         'actual_cash_lak',actual_cash,'variance_lak',actual_cash-expected_at_close) ELSE '{}'::jsonb END
             FROM pos.shifts WHERE (tenant_id,store_id)=($1,$2) AND ($3::uuid IS NULL OR register_id=$3)
               AND ($4::uuid IS NULL OR (opened_at,id)<(SELECT opened_at,id FROM pos.shifts
                   WHERE (tenant_id,store_id,id)=($1,$2,$4)))
             ORDER BY opened_at DESC,id DESC LIMIT $5",
        ).bind(self.actor.tenant_id).bind(self.actor.store_id).bind(register).bind(after)
            .bind(i64::from(limit)+1).bind(expected).fetch_all(self.tx.as_mut()).await.map_err(unavailable)?;
        let has_more = rows.len() > usize::from(limit);
        rows.truncate(usize::from(limit));
        let next = if has_more {
            rows.last().map(|(id, _)| *id)
        } else {
            None
        };
        Ok(
            json!({"items":rows.into_iter().map(|(_,row)|row).collect::<Vec<_>>(),"next_after":next}),
        )
    }

    pub async fn open_finance_shift(
        &mut self,
        input: OpenShift,
        request: Uuid,
    ) -> TicketResult<Value> {
        validate_command(input.command_id, input.shift_id, 1)?;
        self.finance_grant(Capability::ShiftOpen, None).await?;
        self.require_register_binding(input.register_id).await?;
        let action = "shift.open";
        let hash = request_hash(&input)?;
        if let Some(view) = self
            .lock_and_replay::<Value>(input.command_id, action, &hash)
            .await?
        {
            return Ok(view);
        }
        self.lock_finance_store_time().await?;
        self.active_finance_register(input.register_id).await?;
        let view: Option<Value> = sqlx::query_scalar(
            "WITH time AS MATERIALIZED (SELECT clock_timestamp() AS at)
             INSERT INTO pos.shifts (tenant_id,store_id,id,register_id,opened_by,opening_cash,opened_at,
                 opened_business_date,business_time_snapshot)
             SELECT $1,$2,$3,$4,$5,$6,time.at,
               ((time.at AT TIME ZONE s.timezone)-(s.day_cutoff-time '00:00'))::date,
               jsonb_build_object('timezone',s.timezone,'day_cutoff',s.day_cutoff,'version',s.business_time_version)
             FROM pos.stores s CROSS JOIN time WHERE (s.tenant_id,s.id)=($1,$2)
             ON CONFLICT (tenant_id,store_id,register_id) WHERE closed_at IS NULL DO NOTHING
             RETURNING jsonb_build_object('shift_id',id,'register_id',register_id,'version',version,
                 'opening_cash_lak',opening_cash,'opened_at',opened_at,'opened_business_date',opened_business_date)",
        ).bind(self.actor.tenant_id).bind(self.actor.store_id).bind(input.shift_id).bind(input.register_id)
            .bind(self.actor.membership_id).bind(input.opening_cash_lak.get())
            .fetch_optional(self.tx.as_mut()).await.map_err(ticket_write_error)?;
        let view = view.ok_or(TicketError::BusinessRuleViolation)?;
        self.finish_shift_change(input.shift_id, 1, action, request, &view)
            .await?;
        self.finance_grant(Capability::ShiftOpen, None).await?;
        self.require_register_binding(input.register_id).await?;
        self.record_command(input.command_id, action, &hash, &view)
            .await?;
        Ok(view)
    }

    pub async fn move_finance_cash(
        &mut self,
        shift: Uuid,
        input: MoveCash,
        request: Uuid,
    ) -> TicketResult<Value> {
        validate_command(input.command_id, shift, input.expected_version)?;
        let signed = input.signed_amount_lak.get();
        let kind = match input.kind {
            ManualMovement::In if signed > 0 => "IN",
            ManualMovement::Out if signed < 0 => "OUT",
            ManualMovement::Adjustment if signed != 0 => "ADJUSTMENT",
            _ => return Err(AuthError::InvalidRequest.into()),
        };
        let note = reason(&input.reason)?;
        self.finance_grant(Capability::ShiftCashMove, Some(signed.abs()))
            .await?;
        self.check_shift_binding(shift).await?;
        let action = "shift.cash_move";
        let hash = request_hash(&(shift, &input))?;
        if let Some(view) = self
            .lock_and_replay::<Value>(input.command_id, action, &hash)
            .await?
        {
            if kind == "ADJUSTMENT" {
                self.require_recent_owner_for_ticket().await?;
            }
            return Ok(view);
        }
        self.lock_finance_store_time().await?;
        let state = self.locked_finance_shift(shift).await?;
        if state.version != input.expected_version {
            return Err(TicketError::VersionConflict);
        }
        if kind == "ADJUSTMENT" {
            self.require_recent_owner_for_ticket().await?;
        }
        sqlx::query(
            "INSERT INTO pos.cash_movements (tenant_id,store_id,id,shift_id,type,signed_amount,source_type,source_id,actor_id,reason,created_at)
             VALUES ($1,$2,$3,$4,$5,$6,'SHIFT_COMMAND',$3,$7,$8,clock_timestamp())",
        ).bind(self.actor.tenant_id).bind(self.actor.store_id).bind(input.command_id).bind(shift)
            .bind(kind).bind(signed).bind(self.actor.membership_id).bind(note)
            .execute(self.tx.as_mut()).await.map_err(ticket_write_error)?;
        // Validate that a pending ledger can still be represented before accepting the write.
        self.reconcile_finance_shift(&state, Lak::ZERO).await?;
        let version = self.advance_finance_shift(shift).await?;
        let view = json!({"shift_id":shift,"version":version,"movement_id":input.command_id,"kind":kind,
            "signed_amount_lak":signed,"reason":note});
        self.finish_shift_change(shift, version, action, request, &view)
            .await?;
        self.finance_grant(Capability::ShiftCashMove, Some(signed.abs()))
            .await?;
        self.check_shift_binding(shift).await?;
        if kind == "ADJUSTMENT" {
            self.require_recent_owner_for_ticket().await?;
        }
        self.record_command(input.command_id, action, &hash, &view)
            .await?;
        Ok(view)
    }

    pub async fn close_finance_shift(
        &mut self,
        shift: Uuid,
        input: CloseShift,
        request: Uuid,
    ) -> TicketResult<Value> {
        validate_command(input.command_id, shift, input.expected_version)?;
        if !input.confirmed {
            return Err(AuthError::InvalidRequest.into());
        }
        self.finance_grant(Capability::ShiftClose, None).await?;
        self.check_shift_binding(shift).await?;
        let action = "shift.close";
        let hash = request_hash(&(shift, &input))?;
        if let Some(view) = self
            .lock_and_replay::<Value>(input.command_id, action, &hash)
            .await?
        {
            return Ok(view);
        }
        self.lock_finance_store_time().await?;
        let state = self.locked_finance_shift(shift).await?;
        if state.version != input.expected_version {
            return Err(TicketError::VersionConflict);
        }
        let unresolved: bool=sqlx::query_scalar(
            "SELECT EXISTS(SELECT 1 FROM pos.checkout_sessions WHERE (tenant_id,store_id)=($1,$2)
                AND (shift_id=$3 OR shift_id IS NULL) AND (status IN ('ACTIVE','REVIEW') OR funds_review))
             OR EXISTS(SELECT 1 FROM pos.refund_return_requests WHERE (tenant_id,store_id,shift_id)=($1,$2,$3)
                AND status IN ('PENDING','REVIEW'))",
        ).bind(self.actor.tenant_id).bind(self.actor.store_id).bind(shift)
            .fetch_one(self.tx.as_mut()).await.map_err(unavailable)?;
        if unresolved {
            return Err(TicketError::PaymentReviewRequired);
        }
        let reconciliation = self
            .reconcile_finance_shift(&state, input.actual_cash_lak)
            .await?;
        let version = self.advance_finance_shift(shift).await?;
        let mut view: Value=sqlx::query_scalar(
            "WITH time AS MATERIALIZED (SELECT clock_timestamp() AS at)
             UPDATE pos.shifts sh SET closed_at=GREATEST(time.at,sh.opened_at),
                  expected_at_close=$4,actual_cash=$5,closed_by=$6,
                  closed_business_date=((GREATEST(time.at,sh.opened_at) AT TIME ZONE s.timezone)
                      -(s.day_cutoff-time '00:00'))::date
             FROM pos.stores s CROSS JOIN time
             WHERE (sh.tenant_id,sh.store_id,sh.id)=($1,$2,$3) AND (s.tenant_id,s.id)=($1,$2)
             RETURNING jsonb_build_object('shift_id',sh.id,'version',sh.version,'register_id',sh.register_id,
                   'closed_at',sh.closed_at,'closed_business_date',sh.closed_business_date)",
        ).bind(self.actor.tenant_id).bind(self.actor.store_id).bind(shift)
            .bind(reconciliation.expected_cash_lak.get()).bind(input.actual_cash_lak.get()).bind(self.actor.membership_id)
            .fetch_one(self.tx.as_mut()).await.map_err(ticket_write_error)?;
        view["reconciliation"] = json!(reconciliation);
        self.finish_shift_change(shift, version, action, request, &view)
            .await?;
        self.finance_grant(Capability::ShiftClose, None).await?;
        self.check_shift_binding(shift).await?;
        self.record_command(input.command_id, action, &hash, &view)
            .await?;
        Ok(view)
    }

    async fn check_shift_binding(&mut self, shift: Uuid) -> TicketResult<()> {
        let register: Uuid = sqlx::query_scalar(
            "SELECT register_id FROM pos.shifts WHERE (tenant_id,store_id,id)=($1,$2,$3)",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(shift)
        .fetch_optional(self.tx.as_mut())
        .await
        .map_err(unavailable)?
        .ok_or(TicketError::NotFound)?;
        self.require_register_binding(register).await
    }

    async fn reconcile_finance_shift(
        &mut self,
        shift: &ShiftState,
        counted: Lak,
    ) -> TicketResult<ShiftReconciliation> {
        let sums: Vec<(String,String)>=sqlx::query_as(
            "SELECT type,sum(signed_amount)::text FROM pos.cash_movements WHERE (tenant_id,store_id,shift_id)=($1,$2,$3) GROUP BY type",
        ).bind(self.actor.tenant_id).bind(self.actor.store_id).bind(shift.id)
            .fetch_all(self.tx.as_mut()).await.map_err(unavailable)?;
        let mut entries = Vec::with_capacity(sums.len());
        for (kind, amount) in sums {
            let kind = match kind.as_str() {
                "SALE" => CashMovementKind::Sale,
                "REFUND" => CashMovementKind::Refund,
                "IN" => CashMovementKind::CashIn,
                "OUT" => CashMovementKind::CashOut,
                "ADJUSTMENT" => CashMovementKind::Adjustment,
                _ => return Err(TicketError::BusinessRuleViolation),
            };
            let signed = SignedLak::new(
                amount
                    .parse()
                    .map_err(|_| TicketError::BusinessRuleViolation)?,
            )
            .map_err(|_| TicketError::BusinessRuleViolation)?;
            if kind == CashMovementKind::Adjustment && signed.get() == 0 {
                continue;
            }
            entries.push(CashMovementEntry {
                kind,
                signed_amount_lak: signed,
            });
        }
        let opening =
            Lak::new(shift.opening_cash).map_err(|_| TicketError::BusinessRuleViolation)?;
        reconcile_shift_cash(opening, &entries, counted)
            .map_err(|_| TicketError::BusinessRuleViolation)
    }

    async fn finish_shift_change(
        &mut self,
        id: Uuid,
        version: i64,
        action: &str,
        request: Uuid,
        details: &Value,
    ) -> TicketResult<()> {
        self.insert_audit(action, "shift", Some(id), request, None, details.clone())
            .await?;
        self.append_store_event(
            "shift.changed",
            id,
            version,
            json!({"roles":["OWNER","STAFF"],"capability":"shift.expected_cash.read"}),
            json!({"shift_id":id,"change":action}),
        )
        .await?;
        Ok(())
    }
}
