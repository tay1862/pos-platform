//! Versioned non-financial ticket mutations (OPS-02).
use pos_application::tickets::{
    BillRequestInput, BillRequestReceipt, VoidTicketInput, VoidTicketReceipt, normalize_void_reason,
};

use super::*;

impl StoreAuthorization<'_> {
    /// Record a request for a bill, not a payment or print job.
    /// Printing is a separate durable workflow (OPS-07/FIN-05).
    pub async fn request_bill(
        &mut self,
        ticket_id: Uuid,
        input: BillRequestInput,
        request_id: Uuid,
    ) -> TicketResult<BillRequestReceipt> {
        if input.command_id.is_nil() || ticket_id.is_nil() || input.expected_version < 1 {
            return Err(AuthError::InvalidRequest.into());
        }
        self.require_ticket_capability(Capability::TicketBillRequest)
            .await?;
        let action = "ticket.bill_request";
        let hash = request_hash(&(ticket_id, input.expected_version))?;
        if let Some(receipt) = self
            .lock_and_replay::<BillRequestReceipt>(input.command_id, action, &hash)
            .await?
        {
            self.require_ticket_capability(Capability::TicketBillRequest)
                .await?;
            return Ok(receipt);
        }

        let locked: Option<(String, bool, i64)> = sqlx::query_as(
            "SELECT status, bill_requested, version FROM pos.tickets
             WHERE (tenant_id, store_id, id) = ($1, $2, $3) FOR UPDATE",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(ticket_id)
        .fetch_optional(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        let (status, previous_flag, current_version) = locked.ok_or(TicketError::NotFound)?;
        if status == "CHECKOUT" {
            return Err(TicketError::TicketLocked);
        }
        if status != "OPEN" || current_version != input.expected_version {
            return Err(TicketError::VersionConflict);
        }
        let next_version = current_version
            .checked_add(1)
            .filter(|v| *v <= MAX_LAK)
            .ok_or(AuthError::InvalidRequest)?;

        sqlx::query(
            "UPDATE pos.tickets SET bill_requested = true, version = $4
             WHERE (tenant_id, store_id, id) = ($1, $2, $3)",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(ticket_id)
        .bind(next_version)
        .execute(self.tx.as_mut())
        .await
        .map_err(ticket_write_error)?;

        self.insert_audit(
            action,
            "ticket",
            Some(ticket_id),
            request_id,
            Some(json!({"bill_requested": previous_flag, "version": current_version})),
            json!({"bill_requested": true, "version": next_version}),
        )
        .await?;
        let event_cursor = self
            .append_ticket_event(
                "ticket.updated",
                ticket_id,
                next_version,
                json!({"change": "bill_requested", "ticket_id": ticket_id,
                   "short_id": short_id(ticket_id), "bill_requested": true}),
            )
            .await?;
        let receipt = BillRequestReceipt {
            status: "committed".to_owned(),
            ticket_id,
            ticket_version: next_version,
            bill_requested: true,
            event_cursor,
        };
        self.record_command(input.command_id, action, &hash, &receipt)
            .await?;
        self.require_ticket_capability(Capability::TicketBillRequest)
            .await?;
        Ok(receipt)
    }

    /// Owner-confirmed void of an unpaid ticket. Do not modify payment rows,
    /// receipts, original order lines or served job history.
    pub async fn void_ticket(
        &mut self,
        ticket_id: Uuid,
        input: VoidTicketInput,
        request_id: Uuid,
    ) -> TicketResult<VoidTicketReceipt> {
        if input.command_id.is_nil()
            || ticket_id.is_nil()
            || input.expected_version < 1
            || !input.confirmed
        {
            return Err(AuthError::InvalidRequest.into());
        }
        let reason = normalize_void_reason(&input.reason)?;
        self.require_owner().await?;
        let action = "ticket.void";
        let hash = request_hash(&(ticket_id, input.expected_version, &reason, input.confirmed))?;
        if let Some(receipt) = self
            .lock_and_replay::<VoidTicketReceipt>(input.command_id, action, &hash)
            .await?
        {
            self.require_recent_owner_for_ticket().await?;
            return Ok(receipt);
        }
        let locked: Option<(String, i64)> = sqlx::query_as(
            "SELECT status,version FROM pos.tickets
             WHERE (tenant_id,store_id,id) = ($1,$2,$3) FOR UPDATE",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(ticket_id)
        .fetch_optional(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        let (status, version) = locked.ok_or(TicketError::NotFound)?;
        if status == "CHECKOUT" {
            return Err(TicketError::TicketLocked);
        }
        if status != "OPEN" || version != input.expected_version {
            return Err(TicketError::VersionConflict);
        }
        // A matching ticket row lock is required by future checkout commands.
        // Refuse even an inconsistent OPEN row if money or unresolved checkout exists.
        let financially_locked: bool = sqlx::query_scalar(
            "SELECT EXISTS (SELECT 1 FROM pos.payments WHERE (tenant_id,store_id,ticket_id) = ($1,$2,$3))
                OR EXISTS (SELECT 1 FROM pos.checkout_sessions
                    WHERE (tenant_id,store_id,ticket_id) = ($1,$2,$3)
                      AND (status IN ('ACTIVE','REVIEW','COMMITTED') OR funds_review))",
        )
        .bind(self.actor.tenant_id).bind(self.actor.store_id).bind(ticket_id)
        .fetch_one(self.tx.as_mut()).await.map_err(unavailable)?;
        if financially_locked {
            return Err(TicketError::TicketLocked);
        }
        let next = version
            .checked_add(1)
            .filter(|v| *v <= MAX_LAK)
            .ok_or(AuthError::InvalidRequest)?;
        let events = self.cancel_ticket_jobs(ticket_id, &reason).await?;
        let voided_unit_count = sqlx::query(
            "UPDATE pos.order_units SET voided_at = clock_timestamp(), void_reason = $4
             WHERE (tenant_id,store_id,current_ticket_id) = ($1,$2,$3) AND voided_at IS NULL",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(ticket_id)
        .bind(&reason)
        .execute(self.tx.as_mut())
        .await
        .map_err(ticket_write_error)?
        .rows_affected();
        sqlx::query(
            "UPDATE pos.tickets SET status = 'VOIDED', closed_at = GREATEST(opened_at,clock_timestamp()),
             bill_requested = false, version = $4 WHERE (tenant_id,store_id,id) = ($1,$2,$3)",
        )
        .bind(self.actor.tenant_id).bind(self.actor.store_id).bind(ticket_id).bind(next)
        .execute(self.tx.as_mut()).await.map_err(ticket_write_error)?;
        self.require_recent_owner_for_ticket().await?;
        self.insert_audit(
            action,
            "ticket",
            Some(ticket_id),
            request_id,
            Some(json!({"status": "OPEN", "version": version})),
            json!({"status": "VOIDED", "version": next, "reason": reason,
                   "voided_unit_count": voided_unit_count, "cancelled_job_count": events.len()}),
        )
        .await?;
        let event_cursor = self
            .append_ticket_event(
                "ticket.voided",
                ticket_id,
                next,
                json!({"ticket_id": ticket_id, "short_id": short_id(ticket_id), "status": "VOIDED",
                   "voided_unit_count": voided_unit_count, "bill_requested": false}),
            )
            .await?;
        self.append_station_stream(&events).await?;
        let receipt = VoidTicketReceipt {
            status: "committed".to_owned(),
            ticket_id,
            ticket_status: "VOIDED".to_owned(),
            ticket_version: next,
            voided_unit_count,
            cancelled_job_count: events.len(),
            event_cursor,
        };
        self.record_command(input.command_id, action, &hash, &receipt)
            .await?;
        self.require_recent_owner_for_ticket().await?;
        Ok(receipt)
    }
}
