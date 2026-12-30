//! Application-layer bridge between catalog/order-line snapshots and `pos_domain::money` (FIN-01).

use serde::{Deserialize, Serialize};
use uuid::Uuid;

use crate::catalog::{CatalogLine, TaxProfile};
pub mod operations;

pub use pos_domain::money::{
    self, BPS_SCALE, BasisPoints, CURRENCY_LAK, CashMovementEntry, CashMovementKind,
    DiscountPolicy, FullRefundPlan, Lak, MAX_SAFE_LAK, MIN_SAFE_SIGNED_LAK, MoneyError,
    MoneyResult, RefundTenderPlan, RoundingMode, SettlementPlan, ShiftReconciliation, SignedLak,
    TaxGroupSummary, TaxPolicySnapshot, TaxScope, TenderInput, TenderMethod, TicketFinancialQuote,
    UnitAllocation, UnitInput, ValidatedTender, WeightedUnit, allocate_capped_proportional,
    allocate_proportional, compute_unit_price, merge_ticket_quotes, parse_rounding_policy,
    plan_full_refund, quote_ticket, reconcile_shift_cash, round_ratio, split_ticket_quote,
    validate_settlement,
};

/// Converts an authoritative `TaxProfile` from the sales catalog into a `TaxPolicySnapshot`.
pub fn tax_policy_from_profile(profile: &TaxProfile) -> MoneyResult<TaxPolicySnapshot> {
    TaxPolicySnapshot::from_catalog_fields(
        profile.id,
        profile.version,
        profile.rate_bps,
        profile.inclusive,
        &profile.rounding_policy,
    )
}

/// Expands a resolved `CatalogLine` into whole-unit `UnitInput` values for `quote_ticket`,
/// verifying that `unit_ids.len() == line.quantity` and that `base + modifiers == unit_price_lak`.
pub fn expand_catalog_line_units(
    line: &CatalogLine,
    unit_ids: &[Uuid],
) -> MoneyResult<Vec<UnitInput>> {
    let expected_len = usize::try_from(line.quantity).map_err(|_| MoneyError::InvalidQuantity)?;
    if expected_len == 0 || unit_ids.len() != expected_len {
        return Err(MoneyError::InvalidQuantity);
    }

    let base_price_lak = Lak::new(line.base_unit_price_lak)?;
    let mut modifier_deltas_lak = Vec::with_capacity(line.modifiers.len());
    for selected in &line.modifiers {
        modifier_deltas_lak.push(SignedLak::new(selected.option.price_delta_lak)?);
    }
    let (computed_unit_price, _) = compute_unit_price(base_price_lak, &modifier_deltas_lak)?;
    if computed_unit_price != Lak::new(line.unit_price_lak)? {
        return Err(MoneyError::ConservationViolation);
    }

    let tax_policy = line
        .tax_profile
        .as_ref()
        .map(tax_policy_from_profile)
        .transpose()?;

    let mut units = Vec::with_capacity(unit_ids.len());
    for &unit_id in unit_ids {
        if unit_id.is_nil() {
            return Err(MoneyError::InvalidUnitId);
        }
        units.push(UnitInput::active(
            unit_id,
            base_price_lak,
            modifier_deltas_lak.clone(),
            tax_policy,
        ));
    }
    Ok(units)
}

/// The two stored tax snapshot shapes written by OPS-01.
#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(untagged, deny_unknown_fields)]
pub enum StoredTaxSnapshot {
    NoTax {},
    Profile {
        id: Uuid,
        #[serde(default, skip_serializing_if = "String::is_empty")]
        name: String,
        rate_bps: i32,
        inclusive: bool,
        rounding_policy: String,
        version: i64,
    },
}

impl Default for StoredTaxSnapshot {
    fn default() -> Self {
        Self::NoTax {}
    }
}

impl StoredTaxSnapshot {
    /// Validates the policy from a configured snapshot. The empty JSON object represents no tax.
    pub fn into_tax_policy(self) -> MoneyResult<Option<TaxPolicySnapshot>> {
        match self {
            Self::NoTax {} => Ok(None),
            Self::Profile {
                id,
                rate_bps,
                inclusive,
                rounding_policy,
                version,
                ..
            } => TaxPolicySnapshot::from_catalog_fields(
                id,
                version,
                rate_bps,
                inclusive,
                &rounding_policy,
            )
            .map(Some),
        }
    }
}

#[cfg(test)]
mod tests {
    use uuid::Uuid;

    use super::*;
    use crate::catalog::{Modifier, SaleRoute, SelectedModifier};

    #[test]
    fn expands_catalog_line_with_modifiers_and_tax_snapshot_into_domain_quote() {
        let tax_id = Uuid::from_u128(0x1001);
        let profile = TaxProfile {
            id: tax_id,
            name: "Synthetic VAT 10%".to_owned(),
            rate_bps: 1000,
            inclusive: false,
            rounding_policy: "synthetic_half_up".to_owned(),
            version: 2,
        };
        let line = CatalogLine {
            product_id: Uuid::from_u128(0x2001),
            product_name: "ປີກໄກ່ທອດ".to_owned(),
            sku: "FD-001".to_owned(),
            quantity: 2,
            catalog_version: 5,
            base_unit_price_lak: 40_000,
            unit_price_lak: 45_000,
            modifiers: vec![SelectedModifier {
                group_id: Uuid::from_u128(0x3001),
                group_version: 1,
                option: Modifier {
                    id: Uuid::from_u128(0x3002),
                    name: "ຊອດພິເສດ".to_owned(),
                    price_delta_lak: 5_000,
                },
            }],
            tax_profile: Some(profile),
            route: SaleRoute::NoProduction { version: 1 },
        };

        let unit_ids = [Uuid::from_u128(0xA001), Uuid::from_u128(0xA002)];
        let units = expand_catalog_line_units(&line, &unit_ids).expect("expand units");
        assert_eq!(units.len(), 2);

        let quote = quote_ticket(
            CURRENCY_LAK,
            &units,
            DiscountPolicy::Fixed {
                amount_lak: Lak::new(10_000).unwrap(),
            },
        )
        .expect("quote ticket");

        assert_eq!(quote.gross_lak.get(), 90_000);
        assert_eq!(quote.discount_lak.get(), 10_000);
        assert_eq!(quote.after_discount_lak.get(), 80_000);
        assert_eq!(quote.tax_lak.get(), 8_000);
        assert_eq!(quote.total_due_lak.get(), 88_000);
    }
}
