//! Application-layer bridge between catalog/order-line snapshots and `pos_domain::money` (FIN-01).

use serde::{Deserialize, Serialize};
use uuid::Uuid;

use crate::catalog::{CatalogLine, TaxProfile};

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

/// Typed representation of `pos.order_lines.tax_snapshot` JSONB (`{}` when no tax profile applies,
/// or a serialized `TaxProfile` snapshot from `OPS-01`).
#[derive(Clone, Debug, Default, Deserialize, Serialize)]
pub struct StoredTaxSnapshot {
    pub id: Option<Uuid>,
    pub name: Option<String>,
    pub rate_bps: Option<i32>,
    pub inclusive: Option<bool>,
    pub rounding_policy: Option<String>,
    pub version: Option<i64>,
}

impl StoredTaxSnapshot {
    /// Converts a persisted `tax_snapshot` JSON object into `Option<TaxPolicySnapshot>`.
    /// An empty `{}` object yields `Ok(None)`; partial/corrupt non-empty snapshots fail closed.
    pub fn into_tax_policy(self) -> MoneyResult<Option<TaxPolicySnapshot>> {
        if self.id.is_none()
            && self.rate_bps.is_none()
            && self.inclusive.is_none()
            && self.rounding_policy.is_none()
            && self.version.is_none()
        {
            return Ok(None);
        }
        let id = self.id.ok_or(MoneyError::UnsupportedRoundingPolicy)?;
        let version = self.version.ok_or(MoneyError::InvalidPolicyVersion)?;
        let rate_bps = self.rate_bps.ok_or(MoneyError::InvalidBasisPoints)?;
        let inclusive = self
            .inclusive
            .ok_or(MoneyError::UnsupportedRoundingPolicy)?;
        let rounding_policy = self
            .rounding_policy
            .ok_or(MoneyError::UnsupportedRoundingPolicy)?;
        TaxPolicySnapshot::from_catalog_fields(id, version, rate_bps, inclusive, &rounding_policy)
            .map(Some)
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

    #[test]
    fn stored_tax_snapshot_handles_empty_and_rejects_partial_metadata() {
        let empty = StoredTaxSnapshot::default()
            .into_tax_policy()
            .expect("empty snapshot");
        assert!(empty.is_none());

        let valid = StoredTaxSnapshot {
            id: Some(Uuid::from_u128(0x55)),
            name: Some("Synthetic".to_owned()),
            rate_bps: Some(700),
            inclusive: Some(true),
            rounding_policy: Some("half_up".to_owned()),
            version: Some(1),
        }
        .into_tax_policy()
        .expect("valid snapshot")
        .expect("some policy");
        assert_eq!(valid.rate_bps.get(), 700);
        assert!(valid.inclusive);

        let partial = StoredTaxSnapshot {
            id: Some(Uuid::from_u128(0x55)),
            name: None,
            rate_bps: Some(700),
            inclusive: None,
            rounding_policy: None,
            version: Some(1),
        }
        .into_tax_policy();
        assert!(partial.is_err());
    }
}
