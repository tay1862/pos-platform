//! Atomic merge/split using immutable whole units and conserved FIN-01 allocations.
use pos_application::{
    finance::{TicketFinancialQuote, merge_ticket_quotes, split_ticket_quote},
    tickets::{
        MAX_UNITS_PER_ROUND, MergeTicketsInput, SplitTicketInput, TicketTransferReceipt,
        TransferAmounts,
    },
};

use super::{transfer_allocations::unit_ids, *};

type LockedTicket = (Uuid, String, String, i64);

fn amounts(quote: &TicketFinancialQuote) -> TransferAmounts {
    TransferAmounts {
        gross_lak: quote.gross_lak.get(),
        discount_lak: quote.discount_lak.get(),
        tax_lak: quote.tax_lak.get(),
        total_due_lak: quote.total_due_lak.get(),
    }
}

fn next_version(version: i64) -> TicketResult<i64> {
    version
        .checked_add(1)
        .filter(|v| *v <= MAX_LAK)
        .ok_or(AuthError::InvalidRequest.into())
}

fn validate_open(row: &LockedTicket, expected: i64) -> TicketResult<()> {
    if row.2 == "CHECKOUT" {
        return Err(TicketError::TicketLocked);
    }
    if row.2 != "OPEN" || row.3 != expected {
        return Err(TicketError::VersionConflict);
    }
    Ok(())
}

impl StoreAuthorization<'_> {
    async fn lock_transfer_tickets(&mut self, ids: &[Uuid]) -> TicketResult<Vec<LockedTicket>> {
        // Name lock before ticket locks, matching create/rename. Ticket UUID
        // order is independent of requested source/target direction.
        self.lock_store_ticket_names().await?;
        let rows: Vec<LockedTicket> = sqlx::query_as(
            "SELECT id,name,status,version FROM pos.tickets
             WHERE (tenant_id,store_id)=($1,$2) AND id=ANY($3::uuid[])
             ORDER BY id FOR UPDATE",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(ids)
        .fetch_all(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        if rows.len() != ids.len() {
            return Err(TicketError::NotFound);
        }
        Ok(rows)
    }

    async fn lock_transfer_jobs(&mut self, ids: &[Uuid]) -> TicketResult<()> {
        sqlx::query(
            "SELECT j.id FROM pos.production_jobs j
             JOIN pos.order_units u ON (u.tenant_id,u.store_id,u.id)=(j.tenant_id,j.store_id,j.order_unit_id)
             WHERE (u.tenant_id,u.store_id)=($1,$2) AND u.current_ticket_id=ANY($3::uuid[])
             ORDER BY j.id FOR UPDATE OF j",
        )
        .bind(self.actor.tenant_id).bind(self.actor.store_id).bind(ids)
        .fetch_all(self.tx.as_mut()).await.map_err(unavailable)?;
        Ok(())
    }

    async fn transfer_units(
        &mut self,
        transfer_id: Uuid,
        source: Uuid,
        target: Uuid,
        kind: &str,
        command: Uuid,
        selected: &[Uuid],
    ) -> TicketResult<()> {
        sqlx::query(
            "INSERT INTO pos.ticket_transfers
             (tenant_id,store_id,id,from_ticket_id,to_ticket_id,type,actor_id,command_id)
             VALUES ($1,$2,$3,$4,$5,$6,$7,$8)",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(transfer_id)
        .bind(source)
        .bind(target)
        .bind(kind)
        .bind(self.actor.membership_id)
        .bind(command)
        .execute(self.tx.as_mut())
        .await
        .map_err(ticket_write_error)?;
        let changed = sqlx::query(
            "WITH moved AS (
                UPDATE pos.order_units SET current_ticket_id=$4
                WHERE (tenant_id,store_id,current_ticket_id)=($1,$2,$3)
                  AND id=ANY($5::uuid[]) AND voided_at IS NULL RETURNING id
             )
             INSERT INTO pos.ticket_transfer_units (tenant_id,store_id,transfer_id,order_unit_id)
             SELECT $1,$2,$6,id FROM moved",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(source)
        .bind(target)
        .bind(selected)
        .bind(transfer_id)
        .execute(self.tx.as_mut())
        .await
        .map_err(ticket_write_error)?
        .rows_affected();
        if changed != selected.len() as u64 {
            return Err(TicketError::VersionConflict);
        }
        Ok(())
    }

    pub async fn merge_tickets(
        &mut self,
        input: MergeTicketsInput,
        request_id: Uuid,
    ) -> TicketResult<TicketTransferReceipt> {
        if input.command_id.is_nil()
            || input.source_id.is_nil()
            || input.target_id.is_nil()
            || input.source_id == input.target_id
            || input.source_version < 1
            || input.target_version < 1
        {
            return Err(AuthError::InvalidRequest.into());
        }
        self.require_ticket_capability(Capability::TicketMerge)
            .await?;
        let action = "ticket.merge";
        let hash = request_hash(&(
            input.source_id,
            input.source_version,
            input.target_id,
            input.target_version,
        ))?;
        if let Some(receipt) = self
            .lock_and_replay::<TicketTransferReceipt>(input.command_id, action, &hash)
            .await?
        {
            self.require_ticket_capability(Capability::TicketMerge)
                .await?;
            return Ok(receipt);
        }
        let ids = [input.source_id, input.target_id];
        let tickets = self.lock_transfer_tickets(&ids).await?;
        let source = tickets
            .iter()
            .find(|r| r.0 == input.source_id)
            .ok_or(TicketError::NotFound)?;
        let target = tickets
            .iter()
            .find(|r| r.0 == input.target_id)
            .ok_or(TicketError::NotFound)?;
        validate_open(source, input.source_version)?;
        validate_open(target, input.target_version)?;
        self.ensure_no_financial_lock(input.source_id).await?;
        self.ensure_no_financial_lock(input.target_id).await?;
        self.lock_transfer_jobs(&ids).await?;
        let source_quote = self.transfer_quote(input.source_id).await?;
        let target_quote = self.transfer_quote(input.target_id).await?;
        let selected: Vec<_> = unit_ids(&source_quote.quote).into_iter().collect();
        if selected.is_empty() {
            return Err(TicketError::BusinessRuleViolation);
        }
        let merged = merge_ticket_quotes(&[source_quote.quote.clone(), target_quote.quote.clone()])
            .map_err(|_| TicketError::BusinessRuleViolation)?;
        self.freeze_transfer_units(input.source_id, &source_quote)
            .await?;
        self.freeze_transfer_units(input.target_id, &target_quote)
            .await?;
        let transfer = Uuid::new_v4();
        self.transfer_units(
            transfer,
            input.source_id,
            input.target_id,
            "MERGE",
            input.command_id,
            &selected,
        )
        .await?;
        let source_version = next_version(input.source_version)?;
        let target_version = next_version(input.target_version)?;
        sqlx::query(
            "UPDATE pos.tickets SET status='MERGED',merged_into_id=$4,
            closed_at=GREATEST(opened_at,clock_timestamp()),bill_requested=false,version=$5
            WHERE (tenant_id,store_id,id)=($1,$2,$3)",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(input.source_id)
        .bind(input.target_id)
        .bind(source_version)
        .execute(self.tx.as_mut())
        .await
        .map_err(ticket_write_error)?;
        sqlx::query("UPDATE pos.tickets SET bill_requested=false,version=$4 WHERE (tenant_id,store_id,id)=($1,$2,$3)")
            .bind(self.actor.tenant_id).bind(self.actor.store_id).bind(input.target_id).bind(target_version)
            .execute(self.tx.as_mut()).await.map_err(ticket_write_error)?;
        let empty = TicketFinancialQuote::from_conserved_units("LAK", Vec::new(), Vec::new())
            .map_err(|_| TicketError::BusinessRuleViolation)?;
        let receipt = self
            .finish_transfer(
                action,
                "ticket.merged",
                transfer,
                input.source_id,
                source_version,
                "MERGED",
                input.target_id,
                target_version,
                &target.1,
                &selected,
                &empty,
                &merged,
                request_id,
            )
            .await?;
        self.record_command(input.command_id, action, &hash, &receipt)
            .await?;
        self.require_ticket_capability(Capability::TicketMerge)
            .await?;
        Ok(receipt)
    }

    pub async fn split_ticket(
        &mut self,
        source_id: Uuid,
        mut input: SplitTicketInput,
        request_id: Uuid,
    ) -> TicketResult<TicketTransferReceipt> {
        if input.command_id.is_nil()
            || source_id.is_nil()
            || input.target_id.is_nil()
            || source_id == input.target_id
            || input.expected_version < 1
            || input.unit_ids.is_empty()
            || input.unit_ids.len() > MAX_UNITS_PER_ROUND as usize
            || input.unit_ids.iter().any(Uuid::is_nil)
        {
            return Err(AuthError::InvalidRequest.into());
        }
        input.unit_ids.sort_unstable();
        if input.unit_ids.windows(2).any(|pair| pair[0] == pair[1]) {
            return Err(AuthError::InvalidRequest.into());
        }
        let name = normalize_ticket_name(&input.target_name)?;
        self.require_owner().await?;
        let action = "ticket.split";
        let hash = request_hash(&(
            source_id,
            input.expected_version,
            input.target_id,
            &name,
            input.allow_duplicate_name,
            &input.unit_ids,
        ))?;
        if let Some(receipt) = self
            .lock_and_replay::<TicketTransferReceipt>(input.command_id, action, &hash)
            .await?
        {
            self.require_recent_owner_for_ticket().await?;
            return Ok(receipt);
        }
        let tickets = self.lock_transfer_tickets(&[source_id]).await?;
        validate_open(&tickets[0], input.expected_version)?;
        self.ensure_no_financial_lock(source_id).await?;
        let exists: bool = sqlx::query_scalar(
            "SELECT EXISTS (SELECT 1 FROM pos.tickets WHERE (tenant_id,store_id,id)=($1,$2,$3))",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(input.target_id)
        .fetch_one(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        if exists {
            return Err(TicketError::VersionConflict);
        }
        self.ensure_disambiguated_active_name(
            &name,
            None,
            input.allow_duplicate_name.then_some(input.target_id),
        )
        .await?;
        self.lock_transfer_jobs(&[source_id]).await?;
        let quote = self.transfer_quote(source_id).await?;
        let (remaining, moved) = split_ticket_quote(&quote.quote, &input.unit_ids)
            .map_err(|_| TicketError::BusinessRuleViolation)?;
        self.freeze_transfer_units(source_id, &quote).await?;
        sqlx::query("INSERT INTO pos.tickets (tenant_id,store_id,id,name,normalized_name,status,bill_requested,version,opened_by)
                     VALUES ($1,$2,$3,$4,lower(btrim($4)),'OPEN',false,1,$5)")
            .bind(self.actor.tenant_id).bind(self.actor.store_id).bind(input.target_id).bind(&name).bind(self.actor.membership_id)
            .execute(self.tx.as_mut()).await.map_err(ticket_write_error)?;
        let transfer = Uuid::new_v4();
        self.transfer_units(
            transfer,
            source_id,
            input.target_id,
            "SPLIT",
            input.command_id,
            &input.unit_ids,
        )
        .await?;
        let source_version = next_version(input.expected_version)?;
        sqlx::query("UPDATE pos.tickets SET bill_requested=false,version=$4 WHERE (tenant_id,store_id,id)=($1,$2,$3)")
            .bind(self.actor.tenant_id).bind(self.actor.store_id).bind(source_id).bind(source_version)
            .execute(self.tx.as_mut()).await.map_err(ticket_write_error)?;
        self.require_recent_owner_for_ticket().await?;
        let receipt = self
            .finish_transfer(
                action,
                "ticket.split",
                transfer,
                source_id,
                source_version,
                "OPEN",
                input.target_id,
                1,
                &name,
                &input.unit_ids,
                &remaining,
                &moved,
                request_id,
            )
            .await?;
        self.record_command(input.command_id, action, &hash, &receipt)
            .await?;
        self.require_recent_owner_for_ticket().await?;
        Ok(receipt)
    }

    #[allow(clippy::too_many_arguments)]
    async fn finish_transfer(
        &mut self,
        action: &str,
        event: &str,
        transfer: Uuid,
        source: Uuid,
        source_version: i64,
        source_status: &str,
        target: Uuid,
        target_version: i64,
        target_name: &str,
        units: &[Uuid],
        source_quote: &TicketFinancialQuote,
        target_quote: &TicketFinancialQuote,
        request_id: Uuid,
    ) -> TicketResult<TicketTransferReceipt> {
        let payload = json!({"transfer_id":transfer,"source_id":source,"source_version":source_version,
            "source_status":source_status,"target_id":target,"target_version":target_version,
            "unit_ids":units,"bill_requested":false});
        self.insert_audit(
            action,
            "ticket_transfer",
            Some(transfer),
            request_id,
            None,
            payload.clone(),
        )
        .await?;
        self.append_ticket_event(event, source, source_version, payload.clone())
            .await?;
        let cursor = self
            .append_ticket_event(event, target, target_version, payload)
            .await?;
        self.notify_production_transfer(
            source,
            target,
            source_version,
            target_version,
            target_name,
            units,
        )
        .await?;
        Ok(TicketTransferReceipt {
            status: "committed".to_owned(),
            transfer_id: transfer,
            source_id: source,
            source_version,
            source_status: source_status.to_owned(),
            target_id: target,
            target_version,
            moved_unit_ids: units.to_vec(),
            source_amounts: amounts(source_quote),
            target_amounts: amounts(target_quote),
            event_cursor: cursor,
        })
    }
}
