//! Commit a checked settlement and durable receipt work in the existing SQL transaction.
use super::*;
use sqlx::{Acquire, PgConnection};

#[derive(Serialize)]
pub struct ReceiptSummary {
    pub receipt_id: Uuid,
    pub series_id: Uuid,
    pub receipt_no: i64,
    pub ticket_id: Uuid,
    pub business_date: String,
    pub committed_at: String,
    pub currency: &'static str,
    pub subtotal_lak: i64,
    pub discount_lak: i64,
    pub tax_lak: i64,
    pub total_lak: i64,
}

#[derive(Serialize)]
pub struct ReceiptPage {
    pub items: Vec<ReceiptSummary>,
    pub next_after: Option<Uuid>,
}

pub(super) enum SettlementOutcome {
    Applied { needs_route: bool },
    TransferReferenceConflict,
}

impl StoreAuthorization<'_> {
    pub(super) async fn settle_checkout(
        &mut self,
        checkout: &CheckoutView,
        name: &str,
        series: Uuid,
        input: &CommitCheckout,
        plan: &SettlementPlan,
    ) -> TicketResult<SettlementOutcome> {
        // A known duplicate cancels every tentative financial write while
        // retaining the outer ticket lock for the durable REVIEW transition.
        let mut attempt = self.tx.begin().await.map_err(unavailable)?;
        match Self::write_settlement(
            attempt.as_mut(),
            &self.actor,
            checkout,
            name,
            series,
            input,
            plan,
        )
        .await
        {
            Ok(needs_route) => {
                attempt.commit().await.map_err(unavailable)?;
                if !plan.cash_applied_lak.is_zero() {
                    self.validate_finance_cash(checkout.shift_id).await?;
                }
                self.advance_finance_shift(checkout.shift_id).await?;
                Ok(SettlementOutcome::Applied { needs_route })
            }
            Err(TicketError::PaymentReviewRequired) => {
                attempt.rollback().await.map_err(unavailable)?;
                Ok(SettlementOutcome::TransferReferenceConflict)
            }
            Err(error) => Err(error),
        }
    }

    async fn write_settlement(
        connection: &mut PgConnection,
        actor: &crate::authorization::StoreActor,
        checkout: &CheckoutView,
        name: &str,
        series: Uuid,
        input: &CommitCheckout,
        plan: &SettlementPlan,
    ) -> TicketResult<bool> {
        let tenant = actor.tenant_id;
        let store = actor.store_id;
        let payment = Uuid::new_v4();
        let receipt = Uuid::new_v4();
        let number: i64 = sqlx::query_scalar(
            "UPDATE pos.receipt_series SET next_no=next_no+1, version=version+1
             WHERE (tenant_id,store_id,id)=($1,$2,$3) AND document_type='RECEIPT'
             AND next_no<$4 AND version<$4 RETURNING next_no-1",
        )
        .bind(tenant)
        .bind(store)
        .bind(series)
        .bind(MAX_LAK)
        .fetch_optional(&mut *connection)
        .await
        .map_err(ticket_write_error)?
        .ok_or(TicketError::BusinessRuleViolation)?;

        sqlx::query(
            "INSERT INTO pos.payments (tenant_id,store_id,id,ticket_id,checkout_id,shift_id,amount,committed_at)
                     VALUES ($1,$2,$3,$4,$5,$6,$7,clock_timestamp())",
        )
        .bind(tenant)
        .bind(store)
        .bind(payment)
        .bind(checkout.ticket_id)
        .bind(checkout.checkout_id)
        .bind(checkout.shift_id)
        .bind(plan.total_due_lak.get())
        .execute(&mut *connection)
        .await
        .map_err(ticket_write_error)?;
        for (tender, original) in plan.tenders.iter().zip(&input.tenders) {
            let (method, verification, verified_by, reference) = match (tender.method, original) {
                (TenderMethod::Cash, CheckoutTender::Cash { .. }) => {
                    ("CASH", "CASH_COUNTED", None, None)
                }
                (TenderMethod::Transfer, CheckoutTender::Transfer { reference, .. }) => (
                    "TRANSFER",
                    "MANUAL_VERIFIED",
                    Some(actor.membership_id),
                    Some(reference.trim()),
                ),
                _ => return Err(TicketError::BusinessRuleViolation),
            };
            sqlx::query("INSERT INTO pos.payment_tenders
              (tenant_id,store_id,id,payment_id,method,amount_applied,received_amount,change_amount,
               verification_type,verified_by,reference) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11)")
                .bind(tenant).bind(store).bind(tender.tender_id).bind(payment).bind(method)
                .bind(tender.amount_applied_lak.get()).bind(tender.received_lak.get())
                .bind(tender.change_lak.get()).bind(verification).bind(verified_by).bind(reference)
                .execute(&mut *connection).await.map_err(|error| {
                    if error.as_database_error().and_then(|e|e.constraint()) == Some("payment_tenders_unique_transfer_ref") {
                        TicketError::PaymentReviewRequired
                    } else {ticket_write_error(error)}
                })?;
        }
        if !plan.cash_applied_lak.is_zero() {
            let movement_count = sqlx::query(
                "INSERT INTO pos.cash_movements
              (tenant_id,store_id,id,shift_id,type,signed_amount,source_type,source_id,actor_id,created_at)
              SELECT $1,$2,gen_random_uuid(),$3,'SALE',$4,'PAYMENT',$5,$6,committed_at
              FROM pos.payments WHERE (tenant_id,store_id,id)=($1,$2,$5)",
            )
            .bind(tenant)
            .bind(store)
            .bind(checkout.shift_id)
            .bind(plan.cash_applied_lak.get())
            .bind(payment)
            .bind(actor.membership_id)
            .execute(&mut *connection)
            .await
            .map_err(ticket_write_error)?.rows_affected();
            if movement_count != 1 {
                return Err(AuthError::Unavailable.into());
            }
        }
        let snapshot = json!({"schema_version":1, "currency":CURRENCY_LAK, "ticket_id":checkout.ticket_id,
            "ticket_name":name, "payment_id":payment, "receipt_id":receipt, "receipt_no":number,
            "checkout_id":checkout.checkout_id, "quote":checkout.quote, "checkout_discount":checkout.discount, "settlement":plan});
        let written = sqlx::query("INSERT INTO pos.receipts
                  (tenant_id,store_id,id,payment_id,series_id,receipt_no,subtotal,discount,tax,total,business_date,snapshot)
              SELECT $1,$2,$3,$4,$5,$6,$7,$8,$9,$10,
                     ((p.committed_at AT TIME ZONE s.timezone) - (s.day_cutoff-time '00:00'))::date,
                     $11::jsonb || jsonb_build_object('store_name',s.name,'committed_at',p.committed_at,
                         'business_timezone',s.timezone,'business_day_cutoff',s.day_cutoff,
                         'business_time_version',s.business_time_version)
              FROM pos.stores s JOIN pos.payments p ON (p.tenant_id,p.store_id,p.id)=(s.tenant_id,s.id,$4)
              WHERE (s.tenant_id,s.id)=($1,$2)")
            .bind(tenant).bind(store).bind(receipt).bind(payment).bind(series).bind(number)
            .bind(checkout.quote.gross_lak.get()).bind(checkout.quote.discount_lak.get())
            .bind(checkout.quote.tax_lak.get()).bind(plan.total_due_lak.get()).bind(snapshot)
            .execute(&mut *connection).await.map_err(ticket_write_error)?.rows_affected();
        if written != 1 {
            return Err(AuthError::Unavailable.into());
        }
        let count = sqlx::query(
            "INSERT INTO pos.receipt_lines (tenant_id,store_id,id,receipt_id,order_unit_id,gross,discount,tax,total,snapshot)
             SELECT $1,$2,gen_random_uuid(),$3,u.id,(a->>'gross_lak')::bigint,(a->>'discount_lak')::bigint,
                   (a->>'tax_lak')::bigint,(a->>'total_due_lak')::bigint,
                   jsonb_build_object('allocation',a,'order_line_id',l.id,'unit_no',u.unit_no,
                       'product_name',l.product_name,'sku',l.sku_snapshot,'modifiers',l.modifiers_snapshot,
                       'tax_snapshot',l.tax_snapshot)
             FROM jsonb_array_elements($4) a
             JOIN pos.order_units u ON (u.tenant_id,u.store_id,u.id)=($1,$2,(a->>'unit_id')::uuid)
             JOIN pos.order_lines l ON (l.tenant_id,l.store_id,l.id)=(u.tenant_id,u.store_id,u.order_line_id)
             WHERE u.current_ticket_id=$5 AND u.voided_at IS NULL",
        )
        .bind(tenant).bind(store).bind(receipt).bind(json!(checkout.quote.active_units))
        .bind(checkout.ticket_id).execute(&mut *connection).await.map_err(ticket_write_error)?.rows_affected();
        if count != checkout.quote.active_units.len() as u64 {
            return Err(TicketError::VersionConflict);
        }
        let routes = sqlx::query("INSERT INTO pos.print_jobs
                  (tenant_id,store_id,id,route_id,printer_id,document_key,revision,payload,status)
              SELECT $1,$2,gen_random_uuid(),r.id,r.printer_id,'receipt:' || $3::uuid::text,1,
                    jsonb_build_object('schema_version',1,'document_type','RECEIPT','receipt_id',$3::uuid), 'PENDING'
              FROM pos.printer_routes r
              JOIN pos.printers p ON (p.tenant_id,p.store_id,p.id)=(r.tenant_id,r.store_id,r.printer_id)
              WHERE (r.tenant_id,r.store_id)=($1,$2) AND r.active AND p.active
                AND r.station_id IS NULL AND r.document_type='RECEIPT'
              ORDER BY r.id")
            .bind(tenant).bind(store).bind(receipt)
            .execute(&mut *connection).await.map_err(ticket_write_error)?.rows_affected();
        Ok(routes == 0)
    }

    pub async fn list_receipts(
        &mut self,
        after: Option<Uuid>,
        limit: u16,
    ) -> TicketResult<ReceiptPage> {
        if self
            .check(Capability::ReceiptRead, Target::Store, None)
            .await?
            != Decision::Allowed
        {
            return Err(AuthError::Forbidden.into());
        }
        if !(1..=100).contains(&limit) || after.is_some_and(|id| id.is_nil()) {
            return Err(AuthError::InvalidRequest.into());
        }
        if let Some(cursor) = after {
            let exists:bool=sqlx::query_scalar(
                "SELECT EXISTS(SELECT 1 FROM pos.receipts WHERE (tenant_id,store_id,id)=($1,$2,$3))"
            ).bind(self.actor.tenant_id).bind(self.actor.store_id).bind(cursor)
                .fetch_one(self.tx.as_mut()).await.map_err(unavailable)?;
            if !exists {
                return Err(TicketError::NotFound);
            }
        }
        // Immutable stored receipt totals only, not live catalog or current
        // business timezone. Receipt numbers are unique within their series.
        type Row = (
            Uuid,
            Uuid,
            i64,
            Uuid,
            String,
            String,
            i64,
            i64,
            i64,
            i64,
            i64,
        );
        let rows: Vec<Row> = sqlx::query_as(
            r#"SELECT r.id,r.series_id,r.receipt_no,p.ticket_id,
                    to_char(r.business_date,'YYYY-MM-DD'),
                    to_char(p.committed_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
                    r.subtotal,r.discount,r.tax,r.total,p.amount
               FROM pos.payments p JOIN pos.receipts r
                 ON (r.tenant_id,r.store_id,r.payment_id)=(p.tenant_id,p.store_id,p.id)
              WHERE (p.tenant_id,p.store_id)=($1,$2)
                AND ($3::uuid IS NULL OR (p.committed_at,p.id)<(
                   SELECT cp.committed_at,cp.id FROM pos.receipts cr JOIN pos.payments cp
                     ON (cr.tenant_id,cr.store_id,cr.payment_id)=(cp.tenant_id,cp.store_id,cp.id)
                    WHERE (cr.tenant_id,cr.store_id,cr.id)=($1,$2,$3)
                ))
              ORDER BY p.committed_at DESC,p.id DESC LIMIT $4"#,
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(after)
        .bind(i64::from(limit) + 1)
        .fetch_all(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        let has_more = rows.len() > usize::from(limit);
        let mut items = Vec::with_capacity(rows.len());
        for (
            receipt_id,
            series_id,
            receipt_no,
            ticket_id,
            business_date,
            committed_at,
            subtotal_lak,
            discount_lak,
            tax_lak,
            total_lak,
            payment_amount,
        ) in rows.into_iter().take(usize::from(limit))
        {
            if !(1..=MAX_LAK).contains(&receipt_no)
                || [
                    subtotal_lak,
                    discount_lak,
                    tax_lak,
                    total_lak,
                    payment_amount,
                ]
                .iter()
                .any(|v| !(0..=MAX_LAK).contains(v))
                || total_lak != payment_amount
            {
                return Err(TicketError::PaymentReviewRequired);
            }
            items.push(ReceiptSummary {
                receipt_id,
                series_id,
                receipt_no,
                ticket_id,
                business_date,
                committed_at,
                currency: CURRENCY_LAK,
                subtotal_lak,
                discount_lak,
                tax_lak,
                total_lak,
            });
        }
        let next_after = if has_more {
            items.last().map(|v| v.receipt_id)
        } else {
            None
        };
        Ok(ReceiptPage { items, next_after })
    }

    pub async fn checkout_receipt(&mut self, id: Uuid) -> TicketResult<Value> {
        if self
            .check(Capability::ReceiptRead, Target::Store, None)
            .await?
            != Decision::Allowed
        {
            return Err(AuthError::Forbidden.into());
        }
        sqlx::query_scalar(
            "SELECT r.snapshot || jsonb_build_object('business_date',r.business_date,
                  'lines',COALESCE((SELECT jsonb_agg(l.snapshot ORDER BY l.order_unit_id)
                         FROM pos.receipt_lines l WHERE (l.tenant_id,l.store_id,l.receipt_id)=(r.tenant_id,r.store_id,r.id)),
                        '[]'::jsonb))
             FROM pos.receipts r WHERE (r.tenant_id,r.store_id,r.id)=($1,$2,$3)",
        ).bind(self.actor.tenant_id).bind(self.actor.store_id).bind(id)
            .fetch_optional(self.tx.as_mut()).await.map_err(unavailable)?.ok_or(TicketError::NotFound)
    }
}
