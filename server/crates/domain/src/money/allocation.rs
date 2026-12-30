//! Deterministic proportional allocation (largest remainder + UUID tie-break), ticket financial
//! quoting (exclusive & inclusive tax), and kip-conserving split/merge operations.

use std::{
    cmp::Reverse,
    collections::{BTreeMap, BTreeSet, HashSet},
};

use serde::{Deserialize, Serialize};
use uuid::Uuid;

use super::{
    BPS_SCALE, BasisPoints, CURRENCY_LAK, Lak, MAX_UNITS_PER_CALCULATION, MoneyError, MoneyResult,
    RoundingMode, SignedLak, TaxScope, compute_unit_price, parse_rounding_policy, round_ratio,
};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct WeightedUnit {
    pub unit_id: Uuid,
    pub weight_lak: Lak,
}

/// Allocates `target` across `units` proportionally to `weight_lak` using exact integer quotient
/// and largest remainder, breaking remainder ties deterministically by ascending `unit_id` (`Uuid`).
///
/// The returned vector is sorted by ascending `unit_id` so the mapping `(unit_id -> allocated_lak)`
/// is completely invariant under permutations of the input slice, and `sum(allocated) == target`.
pub fn allocate_proportional(target: Lak, units: &[WeightedUnit]) -> MoneyResult<Vec<(Uuid, Lak)>> {
    if units.len() > MAX_UNITS_PER_CALCULATION {
        return Err(MoneyError::TooManyUnits);
    }
    let mut seen = HashSet::with_capacity(units.len());
    for unit in units {
        if unit.unit_id.is_nil() {
            return Err(MoneyError::InvalidUnitId);
        }
        if !seen.insert(unit.unit_id) {
            return Err(MoneyError::DuplicateUnitId);
        }
    }

    if target.is_zero() {
        let mut zeroed: Vec<(Uuid, Lak)> = units.iter().map(|u| (u.unit_id, Lak::ZERO)).collect();
        zeroed.sort_by_key(|(id, _)| *id);
        return Ok(zeroed);
    }

    let total_weight = Lak::checked_sum(units.iter().map(|u| u.weight_lak))?;
    if total_weight.is_zero() {
        return Err(MoneyError::AllocationExceedsCap);
    }

    let target_u128 = target.get() as u128;
    let total_weight_u128 = total_weight.get() as u128;

    struct Share {
        unit_id: Uuid,
        quotient: u128,
        remainder: u128,
    }

    let mut shares = Vec::with_capacity(units.len());
    let mut quotient_sum: u128 = 0;

    for unit in units {
        let w = unit.weight_lak.get() as u128;
        let prod = target_u128.checked_mul(w).ok_or(MoneyError::Overflow)?;
        let q = prod / total_weight_u128;
        let r = prod % total_weight_u128;
        quotient_sum = quotient_sum.checked_add(q).ok_or(MoneyError::Overflow)?;
        shares.push(Share {
            unit_id: unit.unit_id,
            quotient: q,
            remainder: r,
        });
    }

    let remainder_kips = target_u128
        .checked_sub(quotient_sum)
        .ok_or(MoneyError::ConservationViolation)?;
    let remainder_count =
        usize::try_from(remainder_kips).map_err(|_| MoneyError::ConservationViolation)?;
    if remainder_count > shares.len() {
        return Err(MoneyError::ConservationViolation);
    }

    // Largest remainder first; ties broken by ascending `unit_id` (Blueprint §9.1 Step 4).
    shares.sort_by_key(|s| (Reverse(s.remainder), s.unit_id));

    let mut out = Vec::with_capacity(shares.len());
    for (idx, share) in shares.into_iter().enumerate() {
        let extra = u128::from(idx < remainder_count);
        let amount = Lak::try_from_u128(
            share
                .quotient
                .checked_add(extra)
                .ok_or(MoneyError::Overflow)?,
        )?;
        out.push((share.unit_id, amount));
    }

    out.sort_by_key(|(id, _)| *id);
    let allocated_sum = Lak::checked_sum(out.iter().map(|(_, lak)| *lak))?;
    if allocated_sum != target {
        return Err(MoneyError::ConservationViolation);
    }
    Ok(out)
}

/// Allocates `target` across `units` proportionally to `weight_lak`, requiring `target <= sum(weight_lak)`
/// and guaranteeing `allocated_i <= weight_i` for every unit.
pub fn allocate_capped_proportional(
    target: Lak,
    units: &[WeightedUnit],
) -> MoneyResult<Vec<(Uuid, Lak)>> {
    let total_weight = Lak::checked_sum(units.iter().map(|u| u.weight_lak))?;
    if target > total_weight {
        return Err(MoneyError::AllocationExceedsCap);
    }
    let allocations = allocate_proportional(target, units)?;
    let weight_by_id: BTreeMap<Uuid, Lak> =
        units.iter().map(|u| (u.unit_id, u.weight_lak)).collect();
    for (id, allocated) in &allocations {
        let cap = weight_by_id
            .get(id)
            .copied()
            .ok_or(MoneyError::UnknownUnitId)?;
        if *allocated > cap {
            return Err(MoneyError::ConservationViolation);
        }
    }
    Ok(allocations)
}

/// Immutable tax policy snapshot attached to an order unit.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct TaxPolicySnapshot {
    pub profile_id: Uuid,
    pub version: i64,
    pub rate_bps: BasisPoints,
    pub inclusive: bool,
    pub scope: TaxScope,
    pub rounding: RoundingMode,
}

impl TaxPolicySnapshot {
    pub fn new(
        profile_id: Uuid,
        version: i64,
        rate_bps: BasisPoints,
        inclusive: bool,
        scope: TaxScope,
        rounding: RoundingMode,
    ) -> MoneyResult<Self> {
        let policy = Self {
            profile_id,
            version,
            rate_bps,
            inclusive,
            scope,
            rounding,
        };
        policy.validate()?;
        Ok(policy)
    }

    fn validate(&self) -> MoneyResult<()> {
        if self.profile_id.is_nil() {
            return Err(MoneyError::InvalidUnitId);
        }
        if self.version < 1 {
            return Err(MoneyError::InvalidPolicyVersion);
        }
        Ok(())
    }

    /// Builds a validated `TaxPolicySnapshot` from catalog / order-line `tax_snapshot` columns.
    pub fn from_catalog_fields(
        profile_id: Uuid,
        version: i64,
        rate_bps: i32,
        inclusive: bool,
        rounding_policy: &str,
    ) -> MoneyResult<Self> {
        let bps = BasisPoints::try_from_i32(rate_bps)?;
        let (scope, rounding) = parse_rounding_policy(rounding_policy)?;
        Self::new(profile_id, version, bps, inclusive, scope, rounding)
    }
}

/// Input order unit for ticket quoting.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct UnitInput {
    pub unit_id: Uuid,
    pub base_price_lak: Lak,
    pub modifier_deltas_lak: Vec<SignedLak>,
    pub tax_policy: Option<TaxPolicySnapshot>,
    #[serde(default)]
    pub prior_discount_lak: Lak,
    #[serde(default = "default_true")]
    pub eligible_for_new_discount: bool,
    #[serde(default)]
    pub voided: bool,
}

const fn default_true() -> bool {
    true
}

impl UnitInput {
    pub fn active(
        unit_id: Uuid,
        base_price_lak: Lak,
        modifier_deltas_lak: Vec<SignedLak>,
        tax_policy: Option<TaxPolicySnapshot>,
    ) -> Self {
        Self {
            unit_id,
            base_price_lak,
            modifier_deltas_lak,
            tax_policy,
            prior_discount_lak: Lak::ZERO,
            eligible_for_new_discount: true,
            voided: false,
        }
    }
}

/// V1 ticket-level discount policy (fixed LAK or basis-point percentage, capped at eligible gross).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum DiscountPolicy {
    #[default]
    None,
    Fixed {
        amount_lak: Lak,
    },
    Percent {
        rate_bps: BasisPoints,
        rounding: RoundingMode,
    },
}

/// Per-unit financial allocation conserved across split, merge, and receipt line snapshots.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct UnitAllocation {
    pub unit_id: Uuid,
    pub base_price_lak: Lak,
    pub modifier_delta_lak: SignedLak,
    pub gross_lak: Lak,
    pub prior_discount_lak: Lak,
    pub new_discount_lak: Lak,
    pub discount_lak: Lak,
    pub after_discount_lak: Lak,
    pub net_ex_tax_lak: Lak,
    pub tax_lak: Lak,
    pub tax_inclusive: bool,
    pub tax_policy: Option<TaxPolicySnapshot>,
    pub total_due_lak: Lak,
}

impl UnitAllocation {
    pub fn exclusive_tax_lak(&self) -> Lak {
        if self.tax_inclusive {
            Lak::ZERO
        } else {
            self.tax_lak
        }
    }

    pub fn inclusive_tax_lak(&self) -> Lak {
        if self.tax_inclusive {
            self.tax_lak
        } else {
            Lak::ZERO
        }
    }

    fn verify_invariants(&self) -> MoneyResult<()> {
        if self.unit_id.is_nil() {
            return Err(MoneyError::InvalidUnitId);
        }
        let (expected_gross, expected_delta) =
            compute_unit_price(self.base_price_lak, &[self.modifier_delta_lak])?;
        if expected_gross != self.gross_lak || expected_delta != self.modifier_delta_lak {
            return Err(MoneyError::ConservationViolation);
        }
        if self.prior_discount_lak.checked_add(self.new_discount_lak)? != self.discount_lak {
            return Err(MoneyError::ConservationViolation);
        }
        if self.discount_lak > self.gross_lak {
            return Err(MoneyError::ConservationViolation);
        }
        if self.gross_lak.checked_sub(self.discount_lak)? != self.after_discount_lak {
            return Err(MoneyError::ConservationViolation);
        }
        // The rate cap of 100% bounds each allocated tax to its discounted base.
        if self.tax_lak > self.after_discount_lak {
            return Err(MoneyError::ConservationViolation);
        }
        if self.tax_inclusive {
            if self.after_discount_lak.checked_sub(self.tax_lak)? != self.net_ex_tax_lak {
                return Err(MoneyError::ConservationViolation);
            }
            if self.total_due_lak != self.after_discount_lak {
                return Err(MoneyError::ConservationViolation);
            }
        } else {
            if self.net_ex_tax_lak != self.after_discount_lak {
                return Err(MoneyError::ConservationViolation);
            }
            if self.after_discount_lak.checked_add(self.tax_lak)? != self.total_due_lak {
                return Err(MoneyError::ConservationViolation);
            }
        }
        if self.net_ex_tax_lak.checked_add(self.tax_lak)? != self.total_due_lak {
            return Err(MoneyError::ConservationViolation);
        }
        Ok(())
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct TaxGroupSummary {
    pub policy: TaxPolicySnapshot,
    pub unit_count: usize,
    pub after_discount_base_lak: Lak,
    pub taxable_net_ex_tax_lak: Lak,
    pub tax_lak: Lak,
    pub total_due_lak: Lak,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct TicketFinancialQuote {
    pub currency: String,
    pub active_units: Vec<UnitAllocation>,
    pub excluded_voided_unit_ids: Vec<Uuid>,
    pub tax_groups: Vec<TaxGroupSummary>,
    pub gross_lak: Lak,
    pub prior_discount_lak: Lak,
    pub new_discount_lak: Lak,
    pub discount_lak: Lak,
    pub after_discount_lak: Lak,
    pub net_ex_tax_lak: Lak,
    pub exclusive_tax_lak: Lak,
    pub inclusive_tax_lak: Lak,
    pub tax_lak: Lak,
    pub total_due_lak: Lak,
}

impl TicketFinancialQuote {
    /// Recomputes aggregate totals and tax-group summaries strictly from conserved `UnitAllocation`
    /// rows without re-rounding or altering any unit's discount or tax allocation, and verifies all
    /// conservation invariants.
    pub fn from_conserved_units(
        currency: &str,
        mut active_units: Vec<UnitAllocation>,
        mut excluded_voided_unit_ids: Vec<Uuid>,
    ) -> MoneyResult<Self> {
        if currency != CURRENCY_LAK {
            return Err(MoneyError::UnsupportedCurrency);
        }
        if active_units
            .len()
            .saturating_add(excluded_voided_unit_ids.len())
            > MAX_UNITS_PER_CALCULATION
        {
            return Err(MoneyError::TooManyUnits);
        }
        let mut seen = HashSet::with_capacity(
            active_units
                .len()
                .saturating_add(excluded_voided_unit_ids.len()),
        );
        let mut seen_profiles: BTreeMap<(Uuid, i64), TaxPolicySnapshot> = BTreeMap::new();

        for id in &excluded_voided_unit_ids {
            if id.is_nil() {
                return Err(MoneyError::InvalidUnitId);
            }
            if !seen.insert(*id) {
                return Err(MoneyError::DuplicateUnitId);
            }
        }
        for unit in &active_units {
            unit.verify_invariants()?;
            if !seen.insert(unit.unit_id) {
                return Err(MoneyError::DuplicateUnitId);
            }
            if let Some(policy) = unit.tax_policy {
                policy.validate()?;
                if policy.inclusive != unit.tax_inclusive
                    || (policy.rate_bps == BasisPoints::ZERO && !unit.tax_lak.is_zero())
                {
                    return Err(MoneyError::ConservationViolation);
                }
                match seen_profiles.get(&(policy.profile_id, policy.version)) {
                    Some(existing) if *existing != policy => {
                        return Err(MoneyError::ConflictingTaxProfile);
                    }
                    None => {
                        seen_profiles.insert((policy.profile_id, policy.version), policy);
                    }
                    Some(_) => {}
                }
            } else if unit.tax_lak != Lak::ZERO || unit.tax_inclusive {
                return Err(MoneyError::ConservationViolation);
            }
        }

        active_units.sort_by_key(|u| u.unit_id);
        excluded_voided_unit_ids.sort();

        let gross_lak = Lak::checked_sum(active_units.iter().map(|u| u.gross_lak))?;
        let prior_discount_lak =
            Lak::checked_sum(active_units.iter().map(|u| u.prior_discount_lak))?;
        let new_discount_lak = Lak::checked_sum(active_units.iter().map(|u| u.new_discount_lak))?;
        let discount_lak = Lak::checked_sum(active_units.iter().map(|u| u.discount_lak))?;
        let after_discount_lak =
            Lak::checked_sum(active_units.iter().map(|u| u.after_discount_lak))?;
        let net_ex_tax_lak = Lak::checked_sum(active_units.iter().map(|u| u.net_ex_tax_lak))?;
        let exclusive_tax_lak =
            Lak::checked_sum(active_units.iter().map(UnitAllocation::exclusive_tax_lak))?;
        let inclusive_tax_lak =
            Lak::checked_sum(active_units.iter().map(UnitAllocation::inclusive_tax_lak))?;
        let tax_lak = Lak::checked_sum(active_units.iter().map(|u| u.tax_lak))?;
        let total_due_lak = Lak::checked_sum(active_units.iter().map(|u| u.total_due_lak))?;

        if prior_discount_lak.checked_add(new_discount_lak)? != discount_lak
            || gross_lak.checked_sub(discount_lak)? != after_discount_lak
            || after_discount_lak.checked_sub(inclusive_tax_lak)? != net_ex_tax_lak
            || exclusive_tax_lak.checked_add(inclusive_tax_lak)? != tax_lak
            || after_discount_lak.checked_add(exclusive_tax_lak)? != total_due_lak
            || net_ex_tax_lak.checked_add(tax_lak)? != total_due_lak
        {
            return Err(MoneyError::ConservationViolation);
        }

        let mut grouped: BTreeMap<(Uuid, i64), Vec<&UnitAllocation>> = BTreeMap::new();
        for unit in &active_units {
            if let Some(policy) = unit.tax_policy {
                grouped
                    .entry((policy.profile_id, policy.version))
                    .or_default()
                    .push(unit);
            }
        }
        let mut tax_groups = Vec::with_capacity(grouped.len());
        for ((profile_id, version), group_units) in grouped {
            let policy = *seen_profiles
                .get(&(profile_id, version))
                .ok_or(MoneyError::ConservationViolation)?;
            let after_discount_base_lak =
                Lak::checked_sum(group_units.iter().map(|u| u.after_discount_lak))?;
            let taxable_net_ex_tax_lak =
                Lak::checked_sum(group_units.iter().map(|u| u.net_ex_tax_lak))?;
            let group_tax_lak = Lak::checked_sum(group_units.iter().map(|u| u.tax_lak))?;
            let group_total_due_lak =
                Lak::checked_sum(group_units.iter().map(|u| u.total_due_lak))?;
            tax_groups.push(TaxGroupSummary {
                policy,
                unit_count: group_units.len(),
                after_discount_base_lak,
                taxable_net_ex_tax_lak,
                tax_lak: group_tax_lak,
                total_due_lak: group_total_due_lak,
            });
        }

        Ok(Self {
            currency: CURRENCY_LAK.to_owned(),
            active_units,
            excluded_voided_unit_ids,
            tax_groups,
            gross_lak,
            prior_discount_lak,
            new_discount_lak,
            discount_lak,
            after_discount_lak,
            net_ex_tax_lak,
            exclusive_tax_lak,
            inclusive_tax_lak,
            tax_lak,
            total_due_lak,
        })
    }
}

/// Computes an authoritative ticket financial quote following Master Blueprint §9.1 Steps 1–6.
pub fn quote_ticket(
    currency: &str,
    units: &[UnitInput],
    discount: DiscountPolicy,
) -> MoneyResult<TicketFinancialQuote> {
    if currency != CURRENCY_LAK {
        return Err(MoneyError::UnsupportedCurrency);
    }
    if units.len() > MAX_UNITS_PER_CALCULATION {
        return Err(MoneyError::TooManyUnits);
    }

    struct ActiveDraft {
        unit_id: Uuid,
        base_price_lak: Lak,
        modifier_delta_lak: SignedLak,
        gross_lak: Lak,
        prior_discount_lak: Lak,
        remaining_eligible_lak: Lak,
        tax_policy: Option<TaxPolicySnapshot>,
    }

    let mut seen_ids = HashSet::with_capacity(units.len());
    let mut seen_profiles: BTreeMap<(Uuid, i64), TaxPolicySnapshot> = BTreeMap::new();
    let mut active_drafts = Vec::with_capacity(units.len());
    let mut voided_ids = Vec::new();

    for unit in units {
        if unit.unit_id.is_nil() {
            return Err(MoneyError::InvalidUnitId);
        }
        if !seen_ids.insert(unit.unit_id) {
            return Err(MoneyError::DuplicateUnitId);
        }
        if unit.voided {
            voided_ids.push(unit.unit_id);
            continue;
        }
        if let Some(policy) = unit.tax_policy {
            // Re-validate in case constructed via deserialization.
            policy.validate()?;
            match seen_profiles.get(&(policy.profile_id, policy.version)) {
                Some(existing) if *existing != policy => {
                    return Err(MoneyError::ConflictingTaxProfile);
                }
                None => {
                    seen_profiles.insert((policy.profile_id, policy.version), policy);
                }
                Some(_) => {}
            }
        }
        // Step 1: unit price = base + valid modifier deltas; nonnegative.
        let (gross_lak, modifier_delta_lak) =
            compute_unit_price(unit.base_price_lak, &unit.modifier_deltas_lak)?;
        if unit.prior_discount_lak > gross_lak {
            return Err(MoneyError::PriorDiscountExceedsGross);
        }
        let after_prior = gross_lak.checked_sub(unit.prior_discount_lak)?;
        let remaining_eligible_lak = if unit.eligible_for_new_discount {
            after_prior
        } else {
            Lak::ZERO
        };
        active_drafts.push(ActiveDraft {
            unit_id: unit.unit_id,
            base_price_lak: unit.base_price_lak,
            modifier_delta_lak,
            gross_lak,
            prior_discount_lak: unit.prior_discount_lak,
            remaining_eligible_lak,
            tax_policy: unit.tax_policy,
        });
    }

    // Step 2 & 3: compute eligible gross and cap discount at eligible gross.
    let eligible_weights: Vec<WeightedUnit> = active_drafts
        .iter()
        .filter(|u| !u.remaining_eligible_lak.is_zero())
        .map(|u| WeightedUnit {
            unit_id: u.unit_id,
            weight_lak: u.remaining_eligible_lak,
        })
        .collect();
    let eligible_gross_lak = Lak::checked_sum(eligible_weights.iter().map(|w| w.weight_lak))?;

    let target_new_discount = match discount {
        DiscountPolicy::None => Lak::ZERO,
        DiscountPolicy::Fixed { amount_lak } => amount_lak.min(eligible_gross_lak),
        DiscountPolicy::Percent { rate_bps, rounding } => {
            if eligible_gross_lak.is_zero() || rate_bps.get() == 0 {
                Lak::ZERO
            } else {
                let numerator = (eligible_gross_lak.get() as u128) * u128::from(rate_bps.get());
                let raw = round_ratio(numerator, u128::from(BPS_SCALE), rounding)?;
                raw.min(eligible_gross_lak)
            }
        }
    };

    // Step 4: allocate new discount proportionally across eligible units using largest remainder
    // and ascending UUID tie-break.
    let new_discount_by_id: BTreeMap<Uuid, Lak> = if target_new_discount.is_zero() {
        BTreeMap::new()
    } else {
        allocate_capped_proportional(target_new_discount, &eligible_weights)?
            .into_iter()
            .collect()
    };

    struct PostDiscountDraft {
        unit_id: Uuid,
        base_price_lak: Lak,
        modifier_delta_lak: SignedLak,
        gross_lak: Lak,
        prior_discount_lak: Lak,
        new_discount_lak: Lak,
        discount_lak: Lak,
        after_discount_lak: Lak,
        tax_policy: Option<TaxPolicySnapshot>,
    }

    let mut post_discount = Vec::with_capacity(active_drafts.len());
    let mut tax_group_members: BTreeMap<(Uuid, i64), Vec<(Uuid, Lak)>> = BTreeMap::new();

    for draft in active_drafts {
        let new_disc = new_discount_by_id
            .get(&draft.unit_id)
            .copied()
            .unwrap_or(Lak::ZERO);
        let discount_lak = draft.prior_discount_lak.checked_add(new_disc)?;
        let after_discount_lak = draft.gross_lak.checked_sub(discount_lak)?;
        if let Some(policy) = draft.tax_policy {
            tax_group_members
                .entry((policy.profile_id, policy.version))
                .or_default()
                .push((draft.unit_id, after_discount_lak));
        }
        post_discount.push(PostDiscountDraft {
            unit_id: draft.unit_id,
            base_price_lak: draft.base_price_lak,
            modifier_delta_lak: draft.modifier_delta_lak,
            gross_lak: draft.gross_lak,
            prior_discount_lak: draft.prior_discount_lak,
            new_discount_lak: new_disc,
            discount_lak,
            after_discount_lak,
            tax_policy: draft.tax_policy,
        });
    }

    // Step 5: compute tax per approved tax group/scope and allocate remainder deterministically.
    let mut unit_tax_by_id: BTreeMap<Uuid, Lak> = BTreeMap::new();
    for ((profile_id, version), members) in tax_group_members {
        let policy = *seen_profiles
            .get(&(profile_id, version))
            .ok_or(MoneyError::ConservationViolation)?;
        let rate = u128::from(policy.rate_bps.get());
        if rate == 0 {
            for (uid, _) in members {
                unit_tax_by_id.insert(uid, Lak::ZERO);
            }
            continue;
        }
        let denom = if policy.inclusive {
            u128::from(BPS_SCALE) + rate
        } else {
            u128::from(BPS_SCALE)
        };
        match policy.scope {
            TaxScope::Unit => {
                for (uid, base) in members {
                    let tax = round_ratio((base.get() as u128) * rate, denom, policy.rounding)?;
                    let bounded_tax = if policy.inclusive { tax.min(base) } else { tax };
                    unit_tax_by_id.insert(uid, bounded_tax);
                }
            }
            TaxScope::Group => {
                let group_base = Lak::checked_sum(members.iter().map(|(_, base)| *base))?;
                if group_base.is_zero() {
                    for (uid, _) in members {
                        unit_tax_by_id.insert(uid, Lak::ZERO);
                    }
                } else {
                    let raw_group_tax =
                        round_ratio((group_base.get() as u128) * rate, denom, policy.rounding)?;
                    let group_tax = if policy.inclusive {
                        raw_group_tax.min(group_base)
                    } else {
                        raw_group_tax
                    };
                    let weighted: Vec<WeightedUnit> = members
                        .iter()
                        .map(|(uid, base)| WeightedUnit {
                            unit_id: *uid,
                            weight_lak: *base,
                        })
                        .collect();
                    let allocated = if policy.inclusive {
                        allocate_capped_proportional(group_tax, &weighted)?
                    } else {
                        allocate_proportional(group_tax, &weighted)?
                    };
                    for (uid, tax) in allocated {
                        unit_tax_by_id.insert(uid, tax);
                    }
                }
            }
        }
    }

    // Step 6: build per-unit allocations and verify ticket-wide conservation.
    let mut allocations = Vec::with_capacity(post_discount.len());
    for draft in post_discount {
        let tax_inclusive = draft.tax_policy.is_some_and(|p| p.inclusive);
        let tax_lak = unit_tax_by_id
            .get(&draft.unit_id)
            .copied()
            .unwrap_or(Lak::ZERO);
        let (net_ex_tax_lak, total_due_lak) = if tax_inclusive {
            let ex_tax = draft.after_discount_lak.checked_sub(tax_lak)?;
            (ex_tax, draft.after_discount_lak)
        } else {
            let due = draft.after_discount_lak.checked_add(tax_lak)?;
            (draft.after_discount_lak, due)
        };
        allocations.push(UnitAllocation {
            unit_id: draft.unit_id,
            base_price_lak: draft.base_price_lak,
            modifier_delta_lak: draft.modifier_delta_lak,
            gross_lak: draft.gross_lak,
            prior_discount_lak: draft.prior_discount_lak,
            new_discount_lak: draft.new_discount_lak,
            discount_lak: draft.discount_lak,
            after_discount_lak: draft.after_discount_lak,
            net_ex_tax_lak,
            tax_lak,
            tax_inclusive,
            tax_policy: draft.tax_policy,
            total_due_lak,
        });
    }

    let quote = TicketFinancialQuote::from_conserved_units(currency, allocations, voided_ids)?;
    if quote.new_discount_lak != target_new_discount {
        return Err(MoneyError::ConservationViolation);
    }
    Ok(quote)
}

/// Splits selected active `unit_id`s from `source` into `(remaining_source, moved_target)`,
/// preserving every unit's exact discount and tax remainder allocation (`TKT-05`, Blueprint §9.1).
/// Rejects empty selections, unknown/duplicate IDs, and selections that move all active units.
pub fn split_ticket_quote(
    source: &TicketFinancialQuote,
    selected_unit_ids: &[Uuid],
) -> MoneyResult<(TicketFinancialQuote, TicketFinancialQuote)> {
    if selected_unit_ids.is_empty() {
        return Err(MoneyError::EmptySplitSelection);
    }
    let mut selected_set = BTreeSet::new();
    for id in selected_unit_ids {
        if id.is_nil() {
            return Err(MoneyError::InvalidUnitId);
        }
        if !selected_set.insert(*id) {
            return Err(MoneyError::DuplicateUnitId);
        }
    }

    let active_ids: BTreeSet<Uuid> = source.active_units.iter().map(|u| u.unit_id).collect();
    for id in &selected_set {
        if !active_ids.contains(id) {
            return Err(MoneyError::UnknownUnitId);
        }
    }
    if selected_set.len() == source.active_units.len() {
        return Err(MoneyError::SplitMovesAllUnits);
    }

    let mut remaining_units = Vec::with_capacity(source.active_units.len() - selected_set.len());
    let mut moved_units = Vec::with_capacity(selected_set.len());
    for unit in &source.active_units {
        if selected_set.contains(&unit.unit_id) {
            moved_units.push(*unit);
        } else {
            remaining_units.push(*unit);
        }
    }

    let remaining = TicketFinancialQuote::from_conserved_units(
        &source.currency,
        remaining_units,
        source.excluded_voided_unit_ids.clone(),
    )?;
    let moved =
        TicketFinancialQuote::from_conserved_units(&source.currency, moved_units, Vec::new())?;

    if remaining.gross_lak.checked_add(moved.gross_lak)? != source.gross_lak
        || remaining.discount_lak.checked_add(moved.discount_lak)? != source.discount_lak
        || remaining
            .after_discount_lak
            .checked_add(moved.after_discount_lak)?
            != source.after_discount_lak
        || remaining.net_ex_tax_lak.checked_add(moved.net_ex_tax_lak)? != source.net_ex_tax_lak
        || remaining
            .exclusive_tax_lak
            .checked_add(moved.exclusive_tax_lak)?
            != source.exclusive_tax_lak
        || remaining
            .inclusive_tax_lak
            .checked_add(moved.inclusive_tax_lak)?
            != source.inclusive_tax_lak
        || remaining.tax_lak.checked_add(moved.tax_lak)? != source.tax_lak
        || remaining.total_due_lak.checked_add(moved.total_due_lak)? != source.total_due_lak
    {
        return Err(MoneyError::ConservationViolation);
    }

    Ok((remaining, moved))
}

/// Merges two or more unpaid ticket quotes within the same currency, carrying all conserved unit
/// allocations without recalculating or altering combined amounts (`TKT-04`, Blueprint §9.1).
pub fn merge_ticket_quotes(quotes: &[TicketFinancialQuote]) -> MoneyResult<TicketFinancialQuote> {
    if quotes.len() < 2 {
        return Err(MoneyError::EmptyMergeInput);
    }
    let mut combined_active = Vec::new();
    let mut combined_voided = Vec::new();
    for quote in quotes {
        if quote.currency != CURRENCY_LAK {
            return Err(MoneyError::UnsupportedCurrency);
        }
        combined_active.extend(quote.active_units.iter().copied());
        combined_voided.extend(quote.excluded_voided_unit_ids.iter().copied());
    }
    let merged =
        TicketFinancialQuote::from_conserved_units(CURRENCY_LAK, combined_active, combined_voided)?;

    let expected_gross = Lak::checked_sum(quotes.iter().map(|q| q.gross_lak))?;
    let expected_discount = Lak::checked_sum(quotes.iter().map(|q| q.discount_lak))?;
    let expected_after_discount = Lak::checked_sum(quotes.iter().map(|q| q.after_discount_lak))?;
    let expected_net_ex_tax = Lak::checked_sum(quotes.iter().map(|q| q.net_ex_tax_lak))?;
    let expected_tax = Lak::checked_sum(quotes.iter().map(|q| q.tax_lak))?;
    let expected_total_due = Lak::checked_sum(quotes.iter().map(|q| q.total_due_lak))?;

    if merged.gross_lak != expected_gross
        || merged.discount_lak != expected_discount
        || merged.after_discount_lak != expected_after_discount
        || merged.net_ex_tax_lak != expected_net_ex_tax
        || merged.tax_lak != expected_tax
        || merged.total_due_lak != expected_total_due
    {
        return Err(MoneyError::ConservationViolation);
    }
    Ok(merged)
}
