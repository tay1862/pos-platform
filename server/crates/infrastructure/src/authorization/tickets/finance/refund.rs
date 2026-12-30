//! A durable return request precedes physical refund work. Only a confirmed
//! full return creates immutable financial rows.
use std::collections::{BTreeMap, BTreeSet};

use pos_application::finance::{
    FullRefundPlan, TenderMethod, ValidatedTender,
    operations::{RefundReturn, TransferReturn},
    plan_full_refund,
};

use super::*;

struct ReturnRequest {
    id: Uuid,
    register_id: Uuid,
    shift_id: Uuid,
    reason: String,
    status: String,
    version: i64,
}

fn return_references<'a>(
    plan: &FullRefundPlan,
    cash_returned: bool,
    transfers: &'a [TransferReturn],
) -> TicketResult<BTreeMap<Uuid, &'a str>> {
    let required: BTreeSet<_> = plan
        .tenders
        .iter()
        .filter(|tender| tender.method == TenderMethod::Transfer)
        .map(|tender| tender.original_tender_id)
        .collect();
    if cash_returned == plan.cash_refund_lak.is_zero() || transfers.len() != required.len() {
        return Err(TicketError::BusinessRuleViolation);
    }
    let mut references = BTreeMap::new();
    let mut distinct = BTreeSet::new();
    for transfer in transfers {
        let reference = reason(&transfer.reference)?;
        if !required.contains(&transfer.original_tender_id)
            || references
                .insert(transfer.original_tender_id, reference)
                .is_some()
            || !distinct.insert(reference.to_lowercase())
        {
            return Err(TicketError::BusinessRuleViolation);
        }
    }
    Ok(references)
}

impl StoreAuthorization<'_> {
    pub async fn read_refund_return(&mut self, receipt: Uuid, refund: Uuid) -> TicketResult<Value> {
        self.finance_grant(Capability::PaymentRefund, None).await?;
        let state = self.refund_request(receipt, refund).await?;
        self.refund_request_view(receipt, &state).await
    }

    pub async fn current_refund_return(&mut self, receipt: Uuid) -> TicketResult<Value> {
        self.finance_grant(Capability::PaymentRefund, None).await?;
        let refund: Uuid = sqlx::query_scalar(
            "SELECT id FROM pos.refund_return_requests
             WHERE (tenant_id,store_id,receipt_id)=($1,$2,$3)
                AND status IN ('PENDING','REVIEW','COMMITTED')
             ORDER BY CASE WHEN status='COMMITTED' THEN 0 ELSE 1 END,id LIMIT 1",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(receipt)
        .fetch_optional(self.tx.as_mut())
        .await
        .map_err(unavailable)?
        .ok_or(TicketError::NotFound)?;
        let state = self.refund_request(receipt, refund).await?;
        self.refund_request_view(receipt, &state).await
    }

    pub async fn change_refund_return(
        &mut self,
        receipt: Uuid,
        input: RefundReturn,
        request: Uuid,
    ) -> TicketResult<Value> {
        self.finance_grant(Capability::PaymentRefund, None).await?;
        let (refund, version, action) = match &input {
            RefundReturn::Prepare { refund_id, .. } => (*refund_id, 1, "refund.prepare"),
            RefundReturn::Review {
                refund_id,
                expected_version,
                ..
            } => (*refund_id, *expected_version, "refund.review"),
            RefundReturn::Cancel {
                refund_id,
                expected_version,
                ..
            } => (*refund_id, *expected_version, "refund.cancel"),
            RefundReturn::Commit {
                refund_id,
                expected_version,
                ..
            } => (*refund_id, *expected_version, "refund.commit"),
        };
        validate_command(input.command_id(), refund, version)?;
        if receipt.is_nil() {
            return Err(AuthError::InvalidRequest.into());
        }
        let hash = request_hash(&(receipt, &input))?;
        if self
            .lock_and_replay::<Value>(input.command_id(), action, &hash)
            .await?
            .is_some()
        {
            self.require_recent_owner_for_ticket().await?;
            let current = self.refund_request(receipt, refund).await?;
            return self.refund_request_view(receipt, &current).await;
        }
        self.lock_finance_store_time().await?;

        let (register, shift) = if let RefundReturn::Prepare {
            register_id,
            shift_id,
            ..
        } = &input
        {
            (*register_id, *shift_id)
        } else {
            let current = self.refund_request(receipt, refund).await?;
            (current.register_id, current.shift_id)
        };
        self.active_finance_register(register).await?;
        let shift_state = self.locked_finance_shift(shift).await?;
        if shift_state.register_id != register {
            return Err(TicketError::NotFound);
        }
        // Receipt and payment are immutable and have no runtime UPDATE grant.
        // Serialize their reversal by receipt identity without widening that grant.
        sqlx::query(
            "SELECT pg_advisory_xact_lock(hashtextextended(
            $1::uuid::text||':'||$2::uuid::text||':'||$3::uuid::text,202701010047))",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(receipt)
        .execute(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        self.require_recent_owner_for_ticket().await?;
        let plan = self.plan_refund_receipt(receipt, true).await?;

        let mut snapshot = None;
        let (status, note) = match &input {
            RefundReturn::Prepare { reason: why, .. } => {
                let note = reason(why)?;
                let inserted=sqlx::query("INSERT INTO pos.refund_return_requests
                    (tenant_id,store_id,id,receipt_id,register_id,shift_id,requested_by,reason)
                    VALUES ($1,$2,$3,$4,$5,$6,$7,$8)
                    ON CONFLICT (tenant_id,store_id,receipt_id) WHERE status IN ('PENDING','REVIEW') DO NOTHING")
                    .bind(self.actor.tenant_id).bind(self.actor.store_id).bind(refund).bind(receipt)
                    .bind(register).bind(shift).bind(self.actor.membership_id).bind(note)
                    .execute(self.tx.as_mut()).await.map_err(ticket_write_error)?.rows_affected();
                if inserted == 0 {
                    return Err(TicketError::PaymentReviewRequired);
                }
                ("PENDING", Some(note))
            }
            _ => {
                let current = self.refund_request(receipt, refund).await?;
                if current.version != version {
                    return Err(TicketError::VersionConflict);
                }
                if !matches!(current.status.as_str(), "PENDING" | "REVIEW") {
                    return Err(TicketError::TicketLocked);
                }
                let next = match &input {
                    RefundReturn::Review { reason: why, .. } => ("REVIEW", Some(reason(why)?)),
                    RefundReturn::Cancel {
                        no_funds_returned: true,
                        reason: why,
                        ..
                    } => ("CANCELLED", Some(reason(why)?)),
                    RefundReturn::Cancel { .. } => return Err(TicketError::PaymentReviewRequired),
                    RefundReturn::Commit {
                        confirmed,
                        cash_returned,
                        transfer_returns,
                        reconciliation_reason,
                        ..
                    } => {
                        if !confirmed {
                            return Err(AuthError::InvalidRequest.into());
                        }
                        let resolution =
                            reconciliation_reason.as_deref().map(reason).transpose()?;
                        if current.status == "REVIEW" && resolution.is_none() {
                            return Err(TicketError::PaymentReviewRequired);
                        }
                        let references =
                            return_references(&plan, *cash_returned, transfer_returns)?;
                        snapshot = Some(
                            self.commit_refund(receipt, &current, &plan, &references)
                                .await?,
                        );
                        self.reconcile_finance_shift(&shift_state, Lak::ZERO)
                            .await?;
                        self.advance_finance_shift(shift).await?;
                        ("COMMITTED", resolution)
                    }
                    RefundReturn::Prepare { .. } => unreachable!(),
                };
                let updated = sqlx::query(
                    "UPDATE pos.refund_return_requests SET version=version+1,status=$4
                    WHERE (tenant_id,store_id,id)=($1,$2,$3) AND version<$5",
                )
                .bind(self.actor.tenant_id)
                .bind(self.actor.store_id)
                .bind(refund)
                .bind(next.0)
                .bind(MAX_LAK)
                .execute(self.tx.as_mut())
                .await
                .map_err(ticket_write_error)?
                .rows_affected();
                if updated != 1 {
                    return Err(TicketError::VersionConflict);
                }
                next
            }
        };
        let current = self.refund_request(receipt, refund).await?;
        let mut view = self.refund_request_view(receipt, &current).await?;
        self.insert_audit(action,"refund",Some(refund),request,None,
            json!({"receipt_id":receipt,"shift_id":shift,"status":status,"version":current.version,"reason":note})).await?;
        let event = if status == "COMMITTED" {
            "refund.committed"
        } else {
            "refund.changed"
        };
        let audience = if status == "COMMITTED" {
            json!({"roles":["OWNER","STAFF"],"capability":"receipt.read"})
        } else {
            json!({"roles":["OWNER"],"capability":"payment.refund"})
        };
        let cursor = self
            .append_store_event(
                event,
                refund,
                current.version,
                audience,
                json!({"refund_id":refund,"receipt_id":receipt,"shift_id":shift,"status":status}),
            )
            .await?;
        if let Some(document) = snapshot {
            self.plan_refund_print(document, cursor).await?;
        }
        self.record_command(input.command_id(), action, &hash, &view)
            .await?;
        self.require_recent_owner_for_ticket().await?;
        // Only the original successful prepare response can invite the
        // operator to start external work. Recovery never repeats that invitation.
        view["start_return_allowed"] = json!(status == "PENDING");
        Ok(view)
    }

    async fn refund_request(&mut self, receipt: Uuid, refund: Uuid) -> TicketResult<ReturnRequest> {
        let (id, register_id, shift_id, reason, status, version) = sqlx::query_as(
            "SELECT id,register_id,shift_id,reason,status,version FROM pos.refund_return_requests
            WHERE (tenant_id,store_id,receipt_id,id)=($1,$2,$3,$4)",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(receipt)
        .bind(refund)
        .fetch_optional(self.tx.as_mut())
        .await
        .map_err(unavailable)?
        .ok_or(TicketError::NotFound)?;
        Ok(ReturnRequest {
            id,
            register_id,
            shift_id,
            reason,
            status,
            version,
        })
    }

    async fn refund_request_view(
        &mut self,
        receipt: Uuid,
        state: &ReturnRequest,
    ) -> TicketResult<Value> {
        let plan = self.plan_refund_receipt(receipt, false).await?;
        let document: Option<Value> = sqlx::query_scalar(
            "SELECT snapshot FROM pos.refund_receipts
            WHERE (tenant_id,store_id,refund_id)=($1,$2,$3)",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(state.id)
        .fetch_optional(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        Ok(
            json!({"refund_id":state.id,"receipt_id":receipt,"register_id":state.register_id,"shift_id":state.shift_id,
            "version":state.version,"status":state.status,"reason":state.reason,"plan":plan,"refund_receipt":document,
            "start_return_allowed":false}),
        )
    }

    async fn plan_refund_receipt(
        &mut self,
        receipt: Uuid,
        reject_reversed: bool,
    ) -> TicketResult<FullRefundPlan> {
        let (payment,total,original_total,already):(Uuid,i64,i64,bool)=sqlx::query_as(
            "SELECT p.id,r.total,p.amount,EXISTS(SELECT 1 FROM pos.refunds f WHERE
                 (f.tenant_id,f.store_id,f.receipt_id)=(r.tenant_id,r.store_id,r.id))
             FROM pos.receipts r JOIN pos.payments p ON (p.tenant_id,p.store_id,p.id)=(r.tenant_id,r.store_id,r.payment_id)
             WHERE (r.tenant_id,r.store_id,r.id)=($1,$2,$3)"
        ).bind(self.actor.tenant_id).bind(self.actor.store_id).bind(receipt)
            .fetch_optional(self.tx.as_mut()).await.map_err(unavailable)?.ok_or(TicketError::NotFound)?;
        if total != original_total {
            return Err(TicketError::PaymentReviewRequired);
        }
        if reject_reversed && already {
            return Err(TicketError::TicketLocked);
        }
        let rows: Vec<(Uuid, String, i64, Option<i64>, i64)> = sqlx::query_as(
            "SELECT id,method,amount_applied,received_amount,change_amount FROM pos.payment_tenders
                WHERE (tenant_id,store_id,payment_id)=($1,$2,$3) ORDER BY id",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(payment)
        .fetch_all(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        let checked = |raw| Lak::new(raw).map_err(|_| TicketError::PaymentReviewRequired);
        let mut tenders = Vec::with_capacity(rows.len());
        for (tender_id, method, applied, received, change) in rows {
            let (method, received) = match (method.as_str(), received) {
                ("CASH", Some(value)) => (TenderMethod::Cash, value),
                ("TRANSFER", received) => (TenderMethod::Transfer, received.unwrap_or(applied)),
                _ => return Err(TicketError::PaymentReviewRequired),
            };
            tenders.push(ValidatedTender {
                tender_id,
                method,
                amount_applied_lak: checked(applied)?,
                received_lak: checked(received)?,
                change_lak: checked(change)?,
            });
        }
        plan_full_refund(checked(total)?, &tenders, false)
            .map_err(|_| TicketError::PaymentReviewRequired)
    }

    async fn commit_refund(
        &mut self,
        receipt: Uuid,
        state: &ReturnRequest,
        plan: &FullRefundPlan,
        references: &BTreeMap<Uuid, &str>,
    ) -> TicketResult<Uuid> {
        let tenant = self.actor.tenant_id;
        let store = self.actor.store_id;
        let by = self.actor.membership_id;
        let document = Uuid::new_v4();
        let series = self.refund_series(state.register_id).await?;
        let number: i64 = sqlx::query_scalar(
            "UPDATE pos.receipt_series SET next_no=next_no+1,version=version+1
            WHERE (tenant_id,store_id,id)=($1,$2,$3) AND document_type='REFUND'
              AND next_no<$4 AND version<$4 RETURNING next_no-1",
        )
        .bind(tenant)
        .bind(store)
        .bind(series)
        .bind(MAX_LAK)
        .fetch_optional(self.tx.as_mut())
        .await
        .map_err(ticket_write_error)?
        .ok_or(TicketError::BusinessRuleViolation)?;
        sqlx::query(
            "INSERT INTO pos.refunds
            (tenant_id,store_id,id,receipt_id,shift_id,amount,reason,approved_by,committed_at)
            VALUES ($1,$2,$3,$4,$5,$6,$7,$8,clock_timestamp())",
        )
        .bind(tenant)
        .bind(store)
        .bind(state.id)
        .bind(receipt)
        .bind(state.shift_id)
        .bind(plan.refund_total_lak.get())
        .bind(&state.reason)
        .bind(by)
        .execute(self.tx.as_mut())
        .await
        .map_err(ticket_write_error)?;
        for tender in &plan.tenders {
            let method = match tender.method {
                TenderMethod::Cash => "CASH",
                TenderMethod::Transfer => "TRANSFER",
            };
            sqlx::query(
                "INSERT INTO pos.refund_tenders
                (tenant_id,store_id,id,refund_id,original_tender_id,method,amount,reference)
                VALUES ($1,$2,gen_random_uuid(),$3,$4,$5,$6,$7)",
            )
            .bind(tenant)
            .bind(store)
            .bind(state.id)
            .bind(tender.original_tender_id)
            .bind(method)
            .bind(tender.refund_amount_lak.get())
            .bind(references.get(&tender.original_tender_id).copied())
            .execute(self.tx.as_mut())
            .await
            .map_err(ticket_write_error)?;
        }
        if plan.cash_ledger_delta_lak.get() != 0 {
            sqlx::query("INSERT INTO pos.cash_movements
                (tenant_id,store_id,id,shift_id,type,signed_amount,source_type,source_id,actor_id,reason,created_at)
                SELECT $1,$2,gen_random_uuid(),shift_id,'REFUND',$4,'REFUND',id,$5,reason,committed_at
                FROM pos.refunds WHERE (tenant_id,store_id,id)=($1,$2,$3)")
                .bind(tenant).bind(store).bind(state.id).bind(plan.cash_ledger_delta_lak.get()).bind(by)
                .execute(self.tx.as_mut()).await.map_err(ticket_write_error)?;
        }
        let snapshot = json!({"schema_version":1,"refund_id":state.id,"refund_receipt_id":document,
            "original_receipt_id":receipt,"series_id":series,"document_no":number,"currency":CURRENCY_LAK,"plan":plan});
        let written=sqlx::query("WITH document_basis AS (
              SELECT f.committed_at,s.timezone,s.day_cutoff,s.business_time_version,
                     ((f.committed_at AT TIME ZONE s.timezone)-(s.day_cutoff-time '00:00'))::date AS date
              FROM pos.refunds f JOIN pos.stores s ON (s.tenant_id,s.id)=(f.tenant_id,f.store_id)
              WHERE (f.tenant_id,f.store_id,f.id)=($1,$2,$3))
            INSERT INTO pos.refund_receipts(tenant_id,store_id,id,refund_id,series_id,document_no,business_date,snapshot)
            SELECT $1,$2,$4,$3,$5,$6,date,$7::jsonb || jsonb_build_object('business_date',date,
                'committed_at',committed_at,'business_timezone',timezone,'business_day_cutoff',day_cutoff,
                'business_time_version',business_time_version) FROM document_basis")
            .bind(tenant).bind(store).bind(state.id).bind(document).bind(series).bind(number).bind(snapshot)
            .execute(self.tx.as_mut()).await.map_err(ticket_write_error)?.rows_affected();
        if written != 1 {
            return Err(AuthError::Unavailable.into());
        }
        Ok(document)
    }

    async fn refund_series(&mut self, register: Uuid) -> TicketResult<Uuid> {
        let tenant = self.actor.tenant_id;
        let store = self.actor.store_id;
        let existing: Option<Uuid> = sqlx::query_scalar(
            "SELECT refund_series_id FROM pos.registers
            WHERE (tenant_id,store_id,id)=($1,$2,$3)",
        )
        .bind(tenant)
        .bind(store)
        .bind(register)
        .fetch_one(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        if let Some(existing) = existing {
            return Ok(existing);
        }
        let id = Uuid::new_v4();
        sqlx::query("INSERT INTO pos.receipt_series (tenant_id,store_id,id,document_type) VALUES ($1,$2,$3,'REFUND')")
            .bind(tenant).bind(store).bind(id).execute(self.tx.as_mut()).await.map_err(ticket_write_error)?;
        sqlx::query(
            "UPDATE pos.registers SET refund_series_id=$4 WHERE (tenant_id,store_id,id)=($1,$2,$3)",
        )
        .bind(tenant)
        .bind(store)
        .bind(register)
        .bind(id)
        .execute(self.tx.as_mut())
        .await
        .map_err(ticket_write_error)?;
        Ok(id)
    }

    async fn plan_refund_print(&mut self, document: Uuid, cursor: i64) -> TicketResult<()> {
        let tenant = self.actor.tenant_id;
        let store = self.actor.store_id;
        let jobs=sqlx::query("INSERT INTO pos.print_jobs
              (tenant_id,store_id,id,route_id,printer_id,document_key,revision,payload,status)
            SELECT $1,$2,gen_random_uuid(),r.id,r.printer_id,'refund:'||$3::uuid::text,1,
                jsonb_build_object('schema_version',1,'document_type','REFUND','refund_receipt_id',$3::uuid),'PENDING'
            FROM pos.printer_routes r JOIN pos.printers p ON (p.tenant_id,p.store_id,p.id)=(r.tenant_id,r.store_id,r.printer_id)
            WHERE (r.tenant_id,r.store_id)=($1,$2) AND r.active AND p.active
              AND r.station_id IS NULL AND r.document_type='REFUND' ORDER BY r.id")
            .bind(tenant).bind(store).bind(document).execute(self.tx.as_mut()).await.map_err(ticket_write_error)?.rows_affected();
        if jobs == 0 {
            sqlx::query(
                "INSERT INTO pos.outbox_events (tenant_id,store_id,id,event_id,consumer)
                SELECT $1,$2,gen_random_uuid(),event_id,'receipt_print' FROM pos.store_event_stream
                WHERE (tenant_id,store_id,cursor)=($1,$2,$3)",
            )
            .bind(tenant)
            .bind(store)
            .bind(cursor)
            .execute(self.tx.as_mut())
            .await
            .map_err(ticket_write_error)?;
        }
        Ok(())
    }
}
