//! Versioned non-financial ticket mutations (OPS-02).
use pos_application::tickets::{BillRequestInput, BillRequestReceipt};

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
}
