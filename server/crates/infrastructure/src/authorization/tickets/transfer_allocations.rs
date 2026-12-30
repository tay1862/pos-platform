//! Preserve historical per-unit financial allocations when ticket ownership moves.
//! A transfer is not a payment or a price change.
use std::collections::{BTreeMap, BTreeSet};

use pos_application::finance::{
    CURRENCY_LAK, DiscountPolicy, Lak, SignedLak, StoredTaxSnapshot, TicketFinancialQuote,
    UnitAllocation, UnitInput, money::MAX_UNITS_PER_CALCULATION, quote_ticket,
};

use super::*;

const FREEZE_KIND: &str = "UNIT_QUOTE_V1";

#[derive(Deserialize)]
struct SnapshotModifier {
    option: pos_application::catalog::Modifier,
}

pub(super) struct TransferQuote {
    pub(super) quote: TicketFinancialQuote,
    pub(super) newly_frozen: Vec<UnitAllocation>,
}

type UnitRow = (Uuid, bool, i64, Value, Value);
type AdjustmentRow = (Uuid, String, i64, Value, Option<Uuid>, i64, i64);
type AllocationRow = (Uuid, Uuid, i64);

fn finance_error(_: pos_application::finance::MoneyError) -> TicketError {
    TicketError::BusinessRuleViolation
}

fn historical_input(id: Uuid, gross: i64, tax: Value, modifiers: Value) -> TicketResult<UnitInput> {
    let tax = serde_json::from_value::<StoredTaxSnapshot>(tax)
        .map_err(|_| TicketError::BusinessRuleViolation)?
        .into_tax_policy()
        .map_err(finance_error)?;
    let modifiers: Vec<SnapshotModifier> =
        serde_json::from_value(modifiers).map_err(|_| TicketError::BusinessRuleViolation)?;
    let deltas = modifiers
        .into_iter()
        .map(|m| SignedLak::new(m.option.price_delta_lak).map_err(finance_error))
        .collect::<TicketResult<Vec<_>>>()?;
    let delta = SignedLak::checked_sum(deltas.iter().copied()).map_err(finance_error)?;
    let base = gross
        .checked_sub(delta.get())
        .ok_or(TicketError::BusinessRuleViolation)?;
    Ok(UnitInput::active(
        id,
        Lak::new(base).map_err(finance_error)?,
        deltas,
        tax,
    ))
}

impl StoreAuthorization<'_> {
    /// Caller holds the OPEN ticket row lock. Unknown or incompatible retained
    /// adjustment types fail closed instead of silently losing financial value.
    pub(super) async fn transfer_quote(&mut self, ticket: Uuid) -> TicketResult<TransferQuote> {
        self.transfer_quote_with_discount(ticket, DiscountPolicy::None)
            .await
    }

    /// Apply an explicit checkout-only discount to units that have no prior
    /// allocation. Frozen allocations and previously discounted units remain unchanged.
    pub(super) async fn transfer_quote_with_discount(
        &mut self,
        ticket: Uuid,
        discount: DiscountPolicy,
    ) -> TicketResult<TransferQuote> {
        let rows: Vec<UnitRow> = sqlx::query_as(
            "SELECT u.id,u.voided_at IS NOT NULL,l.unit_price,l.tax_snapshot,l.modifiers_snapshot
             FROM pos.order_units u JOIN pos.order_lines l
                ON (u.tenant_id,u.store_id,u.order_line_id)=(l.tenant_id,l.store_id,l.id)
             WHERE (u.tenant_id,u.store_id,u.current_ticket_id)=($1,$2,$3)
             ORDER BY u.id LIMIT $4 FOR UPDATE OF u",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(ticket)
        .bind((MAX_UNITS_PER_CALCULATION + 1) as i64)
        .fetch_all(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        if rows.len() > MAX_UNITS_PER_CALCULATION {
            return Err(TicketError::BusinessRuleViolation);
        }
        let ids: Vec<_> = rows.iter().map(|r| r.0).collect();

        // Include origin adjustments even when they have no unit allocations;
        // a malformed orphan adjustment must not disappear in a transfer.
        let adjustments: Vec<AdjustmentRow> = sqlx::query_as(
            "SELECT a.id,a.kind,a.amount,a.policy_snapshot,a.supersedes_id,
                    COALESCE(SUM(ua.allocated_amount),0)::bigint, COUNT(ua.order_unit_id)::bigint
             FROM pos.ticket_adjustments a
             LEFT JOIN pos.unit_adjustments ua
               ON (ua.tenant_id,ua.store_id,ua.adjustment_id)=(a.tenant_id,a.store_id,a.id)
             WHERE (a.tenant_id,a.store_id)=($1,$2) AND (a.origin_ticket_id=$3 OR EXISTS (
                SELECT 1 FROM pos.unit_adjustments link
                WHERE (link.tenant_id,link.store_id,link.adjustment_id)=(a.tenant_id,a.store_id,a.id)
                  AND link.order_unit_id=ANY($4::uuid[])
             ))
             GROUP BY a.id,a.kind,a.amount,a.policy_snapshot,a.supersedes_id
             LIMIT $5",
        )
        .bind(self.actor.tenant_id).bind(self.actor.store_id).bind(ticket).bind(&ids)
        .bind((MAX_UNITS_PER_CALCULATION * 2 + 1) as i64)
        .fetch_all(self.tx.as_mut()).await.map_err(unavailable)?;
        if adjustments.len() > MAX_UNITS_PER_CALCULATION * 2 {
            return Err(TicketError::BusinessRuleViolation);
        }

        let mut meta = BTreeMap::new();
        for (id, kind, amount, snapshot, supersedes, sum, count) in adjustments {
            let amount = Lak::new(amount).map_err(finance_error)?;
            if supersedes.is_some() || sum != amount.get() || count < 1 {
                return Err(TicketError::BusinessRuleViolation);
            }
            match kind.as_str() {
                FREEZE_KIND if count == 1 => {}
                "DISCOUNT" => {
                    let policy: DiscountPolicy = serde_json::from_value(snapshot.clone())
                        .map_err(|_| TicketError::BusinessRuleViolation)?;
                    match policy {
                        DiscountPolicy::None if !amount.is_zero() => {
                            return Err(TicketError::BusinessRuleViolation);
                        }
                        DiscountPolicy::Fixed { amount_lak } if amount > amount_lak => {
                            return Err(TicketError::BusinessRuleViolation);
                        }
                        _ => {}
                    }
                }
                _ => return Err(TicketError::BusinessRuleViolation),
            }
            meta.insert(id, (kind, amount, snapshot));
        }
        let allocation_rows: Vec<AllocationRow> = sqlx::query_as(
            "SELECT order_unit_id,adjustment_id,allocated_amount
             FROM pos.unit_adjustments WHERE (tenant_id,store_id)=($1,$2)
             AND order_unit_id=ANY($3::uuid[]) ORDER BY order_unit_id,adjustment_id LIMIT $4",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(&ids)
        .bind((MAX_UNITS_PER_CALCULATION * 2 + 1) as i64)
        .fetch_all(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        if allocation_rows.len() > MAX_UNITS_PER_CALCULATION * 2 {
            return Err(TicketError::BusinessRuleViolation);
        }
        let mut frozen = BTreeMap::new();
        let mut discounts = BTreeMap::new();
        for (unit, adjustment, amount) in allocation_rows {
            let (kind, total, snapshot) = meta
                .get(&adjustment)
                .ok_or(TicketError::BusinessRuleViolation)?;
            let amount = Lak::new(amount).map_err(finance_error)?;
            if kind == FREEZE_KIND {
                let allocation: UnitAllocation = serde_json::from_value(snapshot.clone())
                    .map_err(|_| TicketError::BusinessRuleViolation)?;
                if serde_json::to_value(allocation).map_err(|_| AuthError::Unavailable)?
                    != *snapshot
                    || allocation.unit_id != unit
                    || allocation.discount_lak != amount
                    || *total != amount
                    || frozen.insert(unit, allocation).is_some()
                {
                    return Err(TicketError::BusinessRuleViolation);
                }
            } else if discounts.insert(unit, amount).is_some() {
                // V1 allows only one active ticket discount. Superseding versions
                // require the future checked repricing workflow.
                return Err(TicketError::BusinessRuleViolation);
            }
        }

        let mut conserved = Vec::new();
        let mut new_inputs = Vec::new();
        let mut voided = Vec::new();
        for (id, is_voided, gross, tax, modifiers) in rows {
            if is_voided {
                voided.push(id);
                continue;
            }
            let mut input = historical_input(id, gross, tax, modifiers)?;
            let prior_discount = discounts.get(&id).copied();
            if let Some(allocation) = frozen.get(&id) {
                let delta = SignedLak::checked_sum(input.modifier_deltas_lak.iter().copied())
                    .map_err(finance_error)?;
                if allocation.gross_lak.get() != gross
                    || allocation.base_price_lak != input.base_price_lak
                    || allocation.modifier_delta_lak != delta
                    || allocation.tax_policy != input.tax_policy
                    || prior_discount.is_some_and(|d| d != allocation.discount_lak)
                {
                    return Err(TicketError::BusinessRuleViolation);
                }
                conserved.push(*allocation);
            } else {
                input.prior_discount_lak = prior_discount.unwrap_or(Lak::ZERO);
                input.eligible_for_new_discount =
                    prior_discount.is_none() && discount != DiscountPolicy::None;
                new_inputs.push(input);
            }
        }
        let new = quote_ticket(CURRENCY_LAK, &new_inputs, discount).map_err(finance_error)?;
        let newly_frozen = new.active_units;
        conserved.extend(newly_frozen.iter().copied());
        let quote = TicketFinancialQuote::from_conserved_units(CURRENCY_LAK, conserved, voided)
            .map_err(finance_error)?;
        Ok(TransferQuote {
            quote,
            newly_frozen,
        })
    }

    /// Append exact allocation rows before moving units; retain original
    /// origin ticket and complete immutable typed policy snapshot.
    pub(super) async fn freeze_transfer_units(
        &mut self,
        origin_ticket: Uuid,
        quote: &TransferQuote,
    ) -> TicketResult<()> {
        if quote.newly_frozen.is_empty() {
            return Ok(());
        }
        let entries: Vec<Value> = quote.newly_frozen.iter().map(|unit| {
            json!({"id":Uuid::new_v4(),"unit_id":unit.unit_id,"amount":unit.discount_lak.get(),"policy_snapshot":unit})
        }).collect();
        let count = sqlx::query(
            "WITH input AS MATERIALIZED (SELECT * FROM jsonb_to_recordset($4) AS x(id uuid,unit_id uuid,amount bigint,policy_snapshot jsonb)),
             inserted AS (
               INSERT INTO pos.ticket_adjustments (tenant_id,store_id,id,origin_ticket_id,kind,amount,policy_snapshot,actor_id)
               SELECT $1,$2,id,$3,'UNIT_QUOTE_V1',amount,policy_snapshot,$5 FROM input ORDER BY unit_id
               RETURNING id
             )
             INSERT INTO pos.unit_adjustments (tenant_id,store_id,adjustment_id,order_unit_id,allocated_amount)
             SELECT $1,$2,i.id,i.unit_id,i.amount FROM input i JOIN inserted a ON a.id=i.id",
        )
        .bind(self.actor.tenant_id).bind(self.actor.store_id).bind(origin_ticket)
        .bind(json!(entries)).bind(self.actor.membership_id)
        .execute(self.tx.as_mut()).await.map_err(ticket_write_error)?.rows_affected();
        if count != entries.len() as u64 {
            return Err(AuthError::Unavailable.into());
        }
        Ok(())
    }
}

pub(super) fn unit_ids(quote: &TicketFinancialQuote) -> BTreeSet<Uuid> {
    quote.active_units.iter().map(|unit| unit.unit_id).collect()
}
