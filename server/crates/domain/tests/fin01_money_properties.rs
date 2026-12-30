//! FIN-01 unit, Blueprint fixture, boundary, and deterministic property-based kip-conservation tests.

use pos_domain::money::{
    BPS_SCALE, BasisPoints, CURRENCY_LAK, CashMovementEntry, CashMovementKind, DiscountPolicy, Lak,
    MAX_SAFE_LAK, MIN_SAFE_SIGNED_LAK, MoneyError, RoundingMode, SignedLak, TaxPolicySnapshot,
    TaxScope, TenderInput, TicketFinancialQuote, UnitInput, WeightedUnit,
    allocate_capped_proportional, allocate_proportional, compute_unit_price, merge_ticket_quotes,
    parse_rounding_policy, plan_full_refund, quote_ticket, reconcile_shift_cash, round_ratio,
    split_ticket_quote, validate_settlement,
};
use uuid::Uuid;

fn lak(v: i64) -> Lak {
    Lak::new(v).expect("valid Lak")
}

fn slak(v: i64) -> SignedLak {
    SignedLak::new(v).expect("valid SignedLak")
}

fn bps(v: u32) -> BasisPoints {
    BasisPoints::new(v).expect("valid BasisPoints")
}

/// Deterministic SplitMix64 PRNG so property failures are 100% reproducible with zero external crates.
struct SplitMix64 {
    state: u64,
}

impl SplitMix64 {
    const fn new(seed: u64) -> Self {
        Self { state: seed }
    }

    fn next_u64(&mut self) -> u64 {
        self.state = self.state.wrapping_add(0x9E37_79B9_7F4A_7C15);
        let mut z = self.state;
        z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
        z ^ (z >> 31)
    }

    fn next_usize(&mut self, upper_exclusive: usize) -> usize {
        assert!(upper_exclusive > 0);
        (self.next_u64() % (upper_exclusive as u64)) as usize
    }

    fn next_i64_inclusive(&mut self, low: i64, high: i64) -> i64 {
        assert!(low <= high);
        let span = (i128::from(high) - i128::from(low) + 1) as u128;
        let sample = u128::from(self.next_u64()) % span;
        (i128::from(low) + (sample as i128)) as i64
    }

    fn next_bool(&mut self) -> bool {
        (self.next_u64() & 1) == 1
    }

    fn next_uuid(&mut self) -> Uuid {
        let hi = u128::from(self.next_u64()) << 64;
        let lo = u128::from(self.next_u64()) | 1; // Guarantee non-nil.
        Uuid::from_u128(hi | lo)
    }

    fn shuffle<T>(&mut self, slice: &mut [T]) {
        for i in (1..slice.len()).rev() {
            let j = self.next_usize(i + 1);
            slice.swap(i, j);
        }
    }
}

#[test]
fn blueprint_section_9_1_examples_a_b_c_and_inclusive_tax_fixtures() {
    // Example A — no tax, gross 350,000, discount 35,000, due 315,000;
    // transfer 100,000, cash received 250,000 -> applied cash 215,000, change 35,000.
    let units_a = vec![
        UnitInput::active(Uuid::from_u128(1), lak(150_000), vec![], None),
        UnitInput::active(Uuid::from_u128(2), lak(100_000), vec![], None),
        UnitInput::active(Uuid::from_u128(3), lak(100_000), vec![], None),
    ];
    let quote_a = quote_ticket(
        CURRENCY_LAK,
        &units_a,
        DiscountPolicy::Fixed {
            amount_lak: lak(35_000),
        },
    )
    .expect("Example A quote");
    assert_eq!(quote_a.gross_lak.get(), 350_000);
    assert_eq!(quote_a.discount_lak.get(), 35_000);
    assert_eq!(quote_a.tax_lak.get(), 0);
    assert_eq!(quote_a.total_due_lak.get(), 315_000);

    let settlement_a = validate_settlement(
        quote_a.total_due_lak,
        &[
            TenderInput::Transfer {
                tender_id: Uuid::from_u128(0xA1),
                confirmed_lak: lak(100_000),
            },
            TenderInput::Cash {
                tender_id: Uuid::from_u128(0xA2),
                received_lak: lak(250_000),
            },
        ],
        false,
    )
    .expect("Example A settlement");
    assert_eq!(settlement_a.transfer_applied_lak.get(), 100_000);
    assert_eq!(settlement_a.cash_received_lak.get(), 250_000);
    assert_eq!(settlement_a.cash_applied_lak.get(), 215_000);
    assert_eq!(settlement_a.change_lak.get(), 35_000);
    assert_eq!(
        settlement_a.transfer_applied_lak.get() + settlement_a.cash_applied_lak.get(),
        315_000
    );

    let refund_a =
        plan_full_refund(quote_a.total_due_lak, &settlement_a.tenders, false).expect("refund A");
    assert_eq!(refund_a.refund_total_lak.get(), 315_000);
    assert_eq!(refund_a.cash_refund_lak.get(), 215_000);
    assert_eq!(refund_a.transfer_refund_lak.get(), 100_000);
    assert_eq!(refund_a.cash_ledger_delta_lak.get(), -215_000);

    // Example B — gross 265,000, 10% discount (26,500), due 238,500, cash 250,000, change 11,500.
    let units_b = vec![
        UnitInput::active(Uuid::from_u128(10), lak(85_000), vec![], None),
        UnitInput::active(Uuid::from_u128(11), lak(90_000), vec![], None),
        UnitInput::active(Uuid::from_u128(12), lak(90_000), vec![], None),
    ];
    let quote_b = quote_ticket(
        CURRENCY_LAK,
        &units_b,
        DiscountPolicy::Percent {
            rate_bps: bps(1_000),
            rounding: RoundingMode::HalfUp,
        },
    )
    .expect("Example B quote");
    assert_eq!(quote_b.gross_lak.get(), 265_000);
    assert_eq!(quote_b.discount_lak.get(), 26_500);
    assert_eq!(quote_b.total_due_lak.get(), 238_500);

    let settlement_b = validate_settlement(
        quote_b.total_due_lak,
        &[TenderInput::Cash {
            tender_id: Uuid::from_u128(0xB1),
            received_lak: lak(250_000),
        }],
        false,
    )
    .expect("Example B settlement");
    assert_eq!(settlement_b.cash_applied_lak.get(), 238_500);
    assert_eq!(settlement_b.change_lak.get(), 11_500);

    // Example C — hypothetical exclusive 10% tax (1000 bps):
    // gross 350,000, discount 35,000, taxable base 315,000, tax 31,500, due 346,500.
    let exclusive_10 = TaxPolicySnapshot::new(
        Uuid::from_u128(0xC001),
        1,
        bps(1_000),
        false,
        TaxScope::Group,
        RoundingMode::HalfUp,
    )
    .unwrap();
    let units_c = vec![
        UnitInput::active(
            Uuid::from_u128(21),
            lak(150_000),
            vec![],
            Some(exclusive_10),
        ),
        UnitInput::active(
            Uuid::from_u128(22),
            lak(100_000),
            vec![],
            Some(exclusive_10),
        ),
        UnitInput::active(
            Uuid::from_u128(23),
            lak(100_000),
            vec![],
            Some(exclusive_10),
        ),
    ];
    let quote_c = quote_ticket(
        CURRENCY_LAK,
        &units_c,
        DiscountPolicy::Fixed {
            amount_lak: lak(35_000),
        },
    )
    .expect("Example C quote");
    assert_eq!(quote_c.gross_lak.get(), 350_000);
    assert_eq!(quote_c.discount_lak.get(), 35_000);
    assert_eq!(quote_c.net_ex_tax_lak.get(), 315_000);
    assert_eq!(quote_c.exclusive_tax_lak.get(), 31_500);
    assert_eq!(quote_c.inclusive_tax_lak.get(), 0);
    assert_eq!(quote_c.tax_lak.get(), 31_500);
    assert_eq!(quote_c.total_due_lak.get(), 346_500);

    // Hypothetical inclusive 10% tax (1000 bps):
    // gross 330,000, 10% discount = 33,000, after_discount = 297,000,
    // inclusive tax = 297,000 * 1000 / 11,000 = 27,000, net_ex_tax = 270,000, due = 297,000.
    let inclusive_10 = TaxPolicySnapshot::new(
        Uuid::from_u128(0xD001),
        1,
        bps(1_000),
        true,
        TaxScope::Group,
        RoundingMode::HalfUp,
    )
    .unwrap();
    let units_inc = vec![
        UnitInput::active(
            Uuid::from_u128(31),
            lak(110_000),
            vec![],
            Some(inclusive_10),
        ),
        UnitInput::active(
            Uuid::from_u128(32),
            lak(110_000),
            vec![],
            Some(inclusive_10),
        ),
        UnitInput::active(
            Uuid::from_u128(33),
            lak(110_000),
            vec![],
            Some(inclusive_10),
        ),
    ];
    let quote_inc = quote_ticket(
        CURRENCY_LAK,
        &units_inc,
        DiscountPolicy::Percent {
            rate_bps: bps(1_000),
            rounding: RoundingMode::HalfUp,
        },
    )
    .expect("inclusive 10% quote");
    assert_eq!(quote_inc.gross_lak.get(), 330_000);
    assert_eq!(quote_inc.discount_lak.get(), 33_000);
    assert_eq!(quote_inc.after_discount_lak.get(), 297_000);
    assert_eq!(quote_inc.inclusive_tax_lak.get(), 27_000);
    assert_eq!(quote_inc.exclusive_tax_lak.get(), 0);
    assert_eq!(quote_inc.net_ex_tax_lak.get(), 270_000);
    assert_eq!(quote_inc.total_due_lak.get(), 297_000);
}

#[test]
fn blueprint_section_9_2_shift_cash_reconciliation_example() {
    // Opening 500,000 + sales 3,250,000 + cash in 100,000 - refunds 50,000 - cash out 250,000
    // = expected 3,550,000; actual 3,500,000 -> variance -50,000.
    let movements = vec![
        CashMovementEntry {
            kind: CashMovementKind::Sale,
            signed_amount_lak: slak(2_000_000),
        },
        CashMovementEntry {
            kind: CashMovementKind::Sale,
            signed_amount_lak: slak(1_250_000),
        },
        CashMovementEntry {
            kind: CashMovementKind::CashIn,
            signed_amount_lak: slak(100_000),
        },
        CashMovementEntry {
            kind: CashMovementKind::Refund,
            signed_amount_lak: slak(-50_000),
        },
        CashMovementEntry {
            kind: CashMovementKind::CashOut,
            signed_amount_lak: slak(-250_000),
        },
    ];
    let rec = reconcile_shift_cash(lak(500_000), &movements, lak(3_500_000)).expect("reconcile");
    assert_eq!(rec.cash_sales_lak.get(), 3_250_000);
    assert_eq!(rec.cash_in_lak.get(), 100_000);
    assert_eq!(rec.cash_refunds_lak.get(), 50_000);
    assert_eq!(rec.cash_out_lak.get(), 250_000);
    assert_eq!(rec.expected_cash_lak.get(), 3_550_000);
    assert_eq!(rec.actual_cash_lak.get(), 3_500_000);
    assert_eq!(rec.variance_lak.get(), -50_000);
}

#[test]
fn signed_sum_checks_safe_bounds_on_the_final_total() {
    for (boundary, delta) in [(MAX_SAFE_LAK, 1), (MIN_SAFE_SIGNED_LAK, -1)] {
        assert_eq!(
            SignedLak::checked_sum([slak(boundary), slak(delta), slak(-delta)]),
            Ok(slak(boundary))
        );
        assert_eq!(
            SignedLak::checked_sum([slak(boundary), slak(-delta), slak(delta)]),
            Ok(slak(boundary))
        );
        assert_eq!(
            SignedLak::checked_sum([slak(boundary), slak(delta)]),
            Err(MoneyError::AmountOutOfBounds)
        );
    }
}

#[test]
fn shift_reconciliation_accepts_wide_intermediate_totals() {
    let entry = |kind, amount| CashMovementEntry {
        kind,
        signed_amount_lak: slak(amount),
    };
    let mut movements = [
        entry(CashMovementKind::Adjustment, MAX_SAFE_LAK),
        entry(CashMovementKind::CashOut, -MAX_SAFE_LAK),
        entry(CashMovementKind::CashIn, 10),
        entry(CashMovementKind::Adjustment, 1),
        entry(CashMovementKind::Adjustment, -1),
    ];
    let original = reconcile_shift_cash(Lak::ZERO, &movements, lak(10));
    movements.swap(3, 4);
    let reordered = reconcile_shift_cash(Lak::ZERO, &movements, lak(10)).unwrap();
    assert_eq!(original, Ok(reordered));
    assert_eq!(reordered.net_adjustments_lak, slak(MAX_SAFE_LAK));
    assert_eq!(reordered.expected_cash_lak, slak(10));
    assert_eq!(reordered.variance_lak, SignedLak::ZERO);
}

#[test]
fn shift_ledger_cross_check_includes_opening_before_applying_the_safe_bound() {
    let movements = [
        CashMovementEntry {
            kind: CashMovementKind::Refund,
            signed_amount_lak: slak(-MAX_SAFE_LAK),
        },
        CashMovementEntry {
            kind: CashMovementKind::CashOut,
            signed_amount_lak: slak(-1),
        },
    ];
    let reconciliation = reconcile_shift_cash(Lak::MAX, &movements, Lak::ZERO).unwrap();
    assert_eq!(reconciliation.expected_cash_lak, slak(-1));
    assert_eq!(reconciliation.variance_lak, slak(1));
    assert_eq!(
        reconcile_shift_cash(Lak::ZERO, &movements, Lak::ZERO),
        Err(MoneyError::AmountOutOfBounds)
    );
}

#[test]
fn checked_bounds_json_deserialization_and_modifier_overflow_guards() {
    assert_eq!(Lak::new(MAX_SAFE_LAK).unwrap().get(), MAX_SAFE_LAK);
    assert_eq!(Lak::new(-1), Err(MoneyError::NegativeAmount));
    assert_eq!(
        Lak::new(MAX_SAFE_LAK + 1),
        Err(MoneyError::AmountOutOfBounds)
    );
    assert_eq!(Lak::new(i64::MAX), Err(MoneyError::AmountOutOfBounds));

    assert_eq!(
        SignedLak::new(MIN_SAFE_SIGNED_LAK).unwrap().get(),
        MIN_SAFE_SIGNED_LAK
    );
    assert_eq!(
        SignedLak::new(MIN_SAFE_SIGNED_LAK - 1),
        Err(MoneyError::AmountOutOfBounds)
    );
    assert_eq!(
        SignedLak::new(MAX_SAFE_LAK + 1),
        Err(MoneyError::AmountOutOfBounds)
    );

    // JSON safe-integer boundary checks.
    let ok_lak: Lak = serde_json::from_str(&MAX_SAFE_LAK.to_string()).unwrap();
    assert_eq!(ok_lak.get(), MAX_SAFE_LAK);
    assert!(serde_json::from_str::<Lak>(&(MAX_SAFE_LAK + 1).to_string()).is_err());
    assert!(serde_json::from_str::<Lak>("-1").is_err());
    assert!(serde_json::from_str::<SignedLak>(&(MIN_SAFE_SIGNED_LAK - 1).to_string()).is_err());
    assert!(serde_json::from_str::<BasisPoints>("10001").is_err());

    // Modifier delta ordering independence in i128: large positive + cancelling negative succeeds.
    let (price, net_delta) = compute_unit_price(
        lak(45_000),
        &[slak(MAX_SAFE_LAK), slak(-MAX_SAFE_LAK), slak(5_000)],
    )
    .expect("i128 intermediate prevents false overflow");
    assert_eq!(price.get(), 50_000);
    assert_eq!(net_delta.get(), 5_000);

    // Net negative unit price is rejected.
    assert_eq!(
        compute_unit_price(lak(10_000), &[slak(-15_000)]),
        Err(MoneyError::NegativeAmount)
    );

    // Overflow above MAX_SAFE_LAK is rejected.
    assert_eq!(
        compute_unit_price(lak(MAX_SAFE_LAK), &[slak(1)]),
        Err(MoneyError::AmountOutOfBounds)
    );
    assert_eq!(
        lak(MAX_SAFE_LAK / 2 + 1).checked_mul_qty(2),
        Err(MoneyError::AmountOutOfBounds)
    );
    assert_eq!(
        lak(1_000).checked_mul_qty(0),
        Err(MoneyError::InvalidQuantity)
    );
}

#[test]
fn rounding_modes_and_uuid_tie_break_determinism() {
    // Exact 0.5 tie on even quotient (2.5 -> 25_000 / 10_000):
    assert_eq!(
        round_ratio(25_000, 10_000, RoundingMode::HalfUp)
            .unwrap()
            .get(),
        3
    );
    assert_eq!(
        round_ratio(25_000, 10_000, RoundingMode::HalfEven)
            .unwrap()
            .get(),
        2
    );
    assert_eq!(
        round_ratio(25_000, 10_000, RoundingMode::Floor)
            .unwrap()
            .get(),
        2
    );
    assert_eq!(
        round_ratio(25_000, 10_000, RoundingMode::Ceil)
            .unwrap()
            .get(),
        3
    );

    // Exact 0.5 tie on odd quotient (3.5 -> 35_000 / 10_000):
    assert_eq!(
        round_ratio(35_000, 10_000, RoundingMode::HalfUp)
            .unwrap()
            .get(),
        4
    );
    assert_eq!(
        round_ratio(35_000, 10_000, RoundingMode::HalfEven)
            .unwrap()
            .get(),
        4
    );

    // Odd denominator (no exact 0.5): 5 / 11 < 0.5, 6 / 11 > 0.5.
    assert_eq!(round_ratio(5, 11, RoundingMode::HalfUp).unwrap().get(), 0);
    assert_eq!(round_ratio(5, 11, RoundingMode::HalfEven).unwrap().get(), 0);
    assert_eq!(round_ratio(6, 11, RoundingMode::HalfUp).unwrap().get(), 1);
    assert_eq!(round_ratio(6, 11, RoundingMode::HalfEven).unwrap().get(), 1);
    assert_eq!(
        round_ratio(1, 0, RoundingMode::HalfUp),
        Err(MoneyError::DivisionByZero)
    );

    assert_eq!(
        parse_rounding_policy("synthetic_half_up"),
        Ok((TaxScope::Group, RoundingMode::HalfUp))
    );
    assert_eq!(
        parse_rounding_policy("unit_half_even"),
        Ok((TaxScope::Unit, RoundingMode::HalfEven))
    );
    assert_eq!(
        parse_rounding_policy("unapproved_custom_policy"),
        Err(MoneyError::UnsupportedRoundingPolicy)
    );

    // Equal weights with remainder 2 across 3 units: two lowest UUIDs receive +1 kip regardless of input order.
    let id_low = Uuid::from_u128(0x0001);
    let id_mid = Uuid::from_u128(0x0002);
    let id_high = Uuid::from_u128(0x0003);
    let forward = vec![
        WeightedUnit {
            unit_id: id_high,
            weight_lak: lak(10_000),
        },
        WeightedUnit {
            unit_id: id_low,
            weight_lak: lak(10_000),
        },
        WeightedUnit {
            unit_id: id_mid,
            weight_lak: lak(10_000),
        },
    ];
    let reverse = vec![forward[1], forward[2], forward[0]];
    let alloc_fwd = allocate_capped_proportional(lak(11), &forward).unwrap();
    let alloc_rev = allocate_capped_proportional(lak(11), &reverse).unwrap();
    assert_eq!(alloc_fwd, alloc_rev);
    assert_eq!(
        alloc_fwd,
        vec![(id_low, lak(4)), (id_mid, lak(4)), (id_high, lak(3))]
    );

    // Zero-weight units never receive remainder kips.
    let with_zero = vec![
        WeightedUnit {
            unit_id: Uuid::from_u128(0x0000_0001), // Lowest UUID, but weight 0!
            weight_lak: lak(0),
        },
        WeightedUnit {
            unit_id: Uuid::from_u128(0x0000_0009),
            weight_lak: lak(100),
        },
        WeightedUnit {
            unit_id: Uuid::from_u128(0x0000_000A),
            weight_lak: lak(100),
        },
    ];
    let alloc_zero = allocate_proportional(lak(1), &with_zero).unwrap();
    assert_eq!(
        alloc_zero,
        vec![
            (Uuid::from_u128(0x0000_0001), lak(0)),
            (Uuid::from_u128(0x0000_0009), lak(1)),
            (Uuid::from_u128(0x0000_000A), lak(0)),
        ]
    );
}

#[test]
fn post_split_partial_discount_void_exclusion_and_historical_tax_versions() {
    let tax_v1 = TaxPolicySnapshot::new(
        Uuid::from_u128(0x777),
        1,
        bps(700),
        false,
        TaxScope::Group,
        RoundingMode::HalfUp,
    )
    .unwrap();
    let tax_v2 = TaxPolicySnapshot::new(
        Uuid::from_u128(0x777),
        2,
        bps(1_000),
        false,
        TaxScope::Group,
        RoundingMode::HalfUp,
    )
    .unwrap();

    let u1 = Uuid::from_u128(0x101);
    let u2 = Uuid::from_u128(0x102);
    let u3_voided = Uuid::from_u128(0x103);
    let u4_new = Uuid::from_u128(0x104);

    let units = vec![
        // Previously conserved split unit: carries 5,000 prior discount, ineligible for new discount.
        UnitInput {
            unit_id: u1,
            base_price_lak: lak(50_000),
            modifier_deltas_lak: vec![],
            tax_policy: Some(tax_v1),
            prior_discount_lak: lak(5_000),
            eligible_for_new_discount: false,
            voided: false,
        },
        // Eligible unit at tax_v1.
        UnitInput::active(u2, lak(50_000), vec![], Some(tax_v1)),
        // Voided unit: must be completely excluded from sums.
        UnitInput {
            unit_id: u3_voided,
            base_price_lak: lak(999_000),
            modifier_deltas_lak: vec![],
            tax_policy: Some(tax_v1),
            prior_discount_lak: lak(0),
            eligible_for_new_discount: true,
            voided: true,
        },
        // New round unit ordered after tax profile updated to v2 (10%).
        UnitInput::active(u4_new, lak(50_000), vec![], Some(tax_v2)),
    ];

    // Apply 10,000 fixed new discount -> eligible units are u2 (50k) and u4_new (50k) -> 5,000 each!
    let quote = quote_ticket(
        CURRENCY_LAK,
        &units,
        DiscountPolicy::Fixed {
            amount_lak: lak(10_000),
        },
    )
    .expect("historical + partial eligibility quote");

    assert_eq!(quote.excluded_voided_unit_ids, vec![u3_voided]);
    assert_eq!(quote.gross_lak.get(), 150_000);
    assert_eq!(quote.prior_discount_lak.get(), 5_000);
    assert_eq!(quote.new_discount_lak.get(), 10_000);
    assert_eq!(quote.discount_lak.get(), 15_000);
    // u1 net = 45,000, u2 net = 45,000 -> v1 base = 90,000 * 7% = 6,300
    // u4 net = 45,000 -> v2 base = 45,000 * 10% = 4,500
    assert_eq!(quote.tax_groups.len(), 2);
    assert_eq!(quote.tax_lak.get(), 10_800);
    assert_eq!(quote.total_due_lak.get(), 145_800);

    // Conflicting tax parameters claiming the SAME (profile_id, version) must be rejected.
    let corrupt_tax_v1 = TaxPolicySnapshot::new(
        Uuid::from_u128(0x777),
        1,
        bps(900), // Mismatches 700 bps at version 1!
        false,
        TaxScope::Group,
        RoundingMode::HalfUp,
    )
    .unwrap();
    let corrupt_units = vec![
        UnitInput::active(u1, lak(50_000), vec![], Some(tax_v1)),
        UnitInput::active(u2, lak(50_000), vec![], Some(corrupt_tax_v1)),
    ];
    assert_eq!(
        quote_ticket(CURRENCY_LAK, &corrupt_units, DiscountPolicy::None),
        Err(MoneyError::ConflictingTaxProfile)
    );
}

#[test]
fn split_merge_and_settlement_negative_guards() {
    let u1 = Uuid::from_u128(1);
    let u2 = Uuid::from_u128(2);
    let quote = quote_ticket(
        CURRENCY_LAK,
        &[
            UnitInput::active(u1, lak(20_000), vec![], None),
            UnitInput::active(u2, lak(30_000), vec![], None),
        ],
        DiscountPolicy::None,
    )
    .unwrap();

    assert_eq!(
        split_ticket_quote(&quote, &[]),
        Err(MoneyError::EmptySplitSelection)
    );
    assert_eq!(
        split_ticket_quote(&quote, &[u1, u1]),
        Err(MoneyError::DuplicateUnitId)
    );
    assert_eq!(
        split_ticket_quote(&quote, &[Uuid::from_u128(99)]),
        Err(MoneyError::UnknownUnitId)
    );
    assert_eq!(
        split_ticket_quote(&quote, &[u1, u2]),
        Err(MoneyError::SplitMovesAllUnits)
    );
    assert_eq!(
        merge_ticket_quotes(std::slice::from_ref(&quote)),
        Err(MoneyError::EmptyMergeInput)
    );
    assert_eq!(
        merge_ticket_quotes(&[quote.clone(), quote.clone()]),
        Err(MoneyError::DuplicateUnitId)
    );

    // Zero-total sale rules (Blueprint §6.1 & §9.1).
    let free_quote = quote_ticket(
        CURRENCY_LAK,
        &[UnitInput::active(u1, lak(25_000), vec![], None)],
        DiscountPolicy::Fixed {
            amount_lak: lak(50_000), // Capped at 25,000 -> due = 0
        },
    )
    .unwrap();
    assert_eq!(free_quote.total_due_lak.get(), 0);
    assert_eq!(
        validate_settlement(free_quote.total_due_lak, &[], false),
        Err(MoneyError::ZeroTotalRequiresAuthorization)
    );
    assert_eq!(
        validate_settlement(
            free_quote.total_due_lak,
            &[TenderInput::Cash {
                tender_id: Uuid::from_u128(10),
                received_lak: lak(0),
            }],
            true,
        ),
        Err(MoneyError::UnexpectedTenderForZeroDue)
    );
    let free_ok = validate_settlement(free_quote.total_due_lak, &[], true).unwrap();
    assert!(free_ok.tenders.is_empty());

    // Positive due negative guards.
    assert_eq!(
        validate_settlement(lak(50_000), &[], false),
        Err(MoneyError::EmptyTendersForPositiveDue)
    );
    assert_eq!(
        validate_settlement(
            lak(50_000),
            &[TenderInput::Cash {
                tender_id: Uuid::from_u128(11),
                received_lak: lak(49_999),
            }],
            false,
        ),
        Err(MoneyError::InsufficientFunds)
    );
    assert_eq!(
        validate_settlement(
            lak(50_000),
            &[TenderInput::Transfer {
                tender_id: Uuid::from_u128(12),
                confirmed_lak: lak(50_001),
            }],
            false,
        ),
        Err(MoneyError::TransferExceedsDue)
    );
    assert_eq!(
        validate_settlement(
            lak(50_000),
            &[
                TenderInput::Transfer {
                    tender_id: Uuid::from_u128(13),
                    confirmed_lak: lak(50_000),
                },
                TenderInput::Cash {
                    tender_id: Uuid::from_u128(14),
                    received_lak: lak(10_000),
                },
            ],
            false,
        ),
        Err(MoneyError::ZeroAppliedTender)
    );

    // Shift sign validation.
    assert_eq!(
        reconcile_shift_cash(
            lak(0),
            &[CashMovementEntry {
                kind: CashMovementKind::Refund,
                signed_amount_lak: slak(1_000),
            }],
            lak(0),
        ),
        Err(MoneyError::InvalidCashMovementSign)
    );
}

#[test]
fn conserved_units_reject_invalid_tax_profile_identity() {
    let policy = TaxPolicySnapshot::new(
        Uuid::from_u128(85),
        2,
        bps(1000),
        false,
        TaxScope::Group,
        RoundingMode::HalfUp,
    )
    .unwrap();
    let quote = quote_ticket(
        CURRENCY_LAK,
        &[UnitInput::active(
            Uuid::from_u128(1),
            lak(100),
            vec![],
            Some(policy),
        )],
        DiscountPolicy::None,
    )
    .unwrap();
    for (invalid_policy, expected) in [
        (
            TaxPolicySnapshot {
                version: 0,
                ..policy
            },
            MoneyError::InvalidPolicyVersion,
        ),
        (
            TaxPolicySnapshot {
                profile_id: Uuid::nil(),
                ..policy
            },
            MoneyError::InvalidUnitId,
        ),
    ] {
        let mut unit = quote.active_units[0];
        unit.tax_policy = Some(invalid_policy);
        assert_eq!(
            TicketFinancialQuote::from_conserved_units(CURRENCY_LAK, vec![unit], vec![]),
            Err(expected)
        );
    }
}

#[test]
fn conserved_units_reject_impossible_tax_amounts() {
    for (gross, rate, invalid_tax, inclusive) in [
        (100, 0, 10, false),
        (100, 0, 10, true),
        (0, 1000, 1, false),
        (1, 10_000, 2, false),
    ] {
        let policy = TaxPolicySnapshot::new(
            Uuid::from_u128(85),
            1,
            bps(rate),
            inclusive,
            TaxScope::Group,
            RoundingMode::HalfUp,
        )
        .unwrap();
        let quote = quote_ticket(
            CURRENCY_LAK,
            &[UnitInput::active(
                Uuid::from_u128(1),
                lak(gross),
                vec![],
                Some(policy),
            )],
            DiscountPolicy::None,
        )
        .unwrap();
        let mut unit = quote.active_units[0];
        unit.tax_lak = lak(invalid_tax);
        if inclusive {
            unit.net_ex_tax_lak = lak(gross - invalid_tax);
        } else {
            unit.total_due_lak = lak(gross + invalid_tax);
        }
        assert_eq!(
            TicketFinancialQuote::from_conserved_units(CURRENCY_LAK, vec![unit], vec![]),
            Err(MoneyError::ConservationViolation)
        );
    }
}

#[test]
fn adding_a_new_round_preserves_the_tax_kip_from_a_split() {
    let policy = TaxPolicySnapshot::new(
        Uuid::from_u128(85),
        1,
        bps(1000),
        false,
        TaxScope::Group,
        RoundingMode::HalfUp,
    )
    .unwrap();
    let first = Uuid::from_u128(1);
    let original = quote_ticket(
        CURRENCY_LAK,
        &[
            UnitInput::active(first, lak(3), vec![], Some(policy)),
            UnitInput::active(Uuid::from_u128(2), lak(3), vec![], Some(policy)),
        ],
        DiscountPolicy::None,
    )
    .unwrap();
    let (_, moved) = split_ticket_quote(&original, &[first]).unwrap();
    let added = quote_ticket(
        CURRENCY_LAK,
        &[UnitInput::active(Uuid::from_u128(3), lak(1), vec![], None)],
        DiscountPolicy::None,
    )
    .unwrap();
    let combined = merge_ticket_quotes(&[moved.clone(), added]).unwrap();
    assert_eq!(combined.active_units[0], moved.active_units[0]);
    assert_eq!(combined.tax_lak, lak(1));
    assert_eq!(combined.total_due_lak, lak(5));
}

fn random_rounding(rng: &mut SplitMix64) -> RoundingMode {
    match rng.next_usize(4) {
        0 => RoundingMode::HalfUp,
        1 => RoundingMode::HalfEven,
        2 => RoundingMode::Floor,
        _ => RoundingMode::Ceil,
    }
}

fn random_scope(rng: &mut SplitMix64) -> TaxScope {
    if rng.next_bool() {
        TaxScope::Group
    } else {
        TaxScope::Unit
    }
}

fn assert_quote_conserved(quote: &TicketFinancialQuote) {
    let sum_gross: i128 = quote
        .active_units
        .iter()
        .map(|u| i128::from(u.gross_lak.get()))
        .sum();
    let sum_prior: i128 = quote
        .active_units
        .iter()
        .map(|u| i128::from(u.prior_discount_lak.get()))
        .sum();
    let sum_new: i128 = quote
        .active_units
        .iter()
        .map(|u| i128::from(u.new_discount_lak.get()))
        .sum();
    let sum_disc: i128 = quote
        .active_units
        .iter()
        .map(|u| i128::from(u.discount_lak.get()))
        .sum();
    let sum_after: i128 = quote
        .active_units
        .iter()
        .map(|u| i128::from(u.after_discount_lak.get()))
        .sum();
    let sum_net_ex: i128 = quote
        .active_units
        .iter()
        .map(|u| i128::from(u.net_ex_tax_lak.get()))
        .sum();
    let sum_tax: i128 = quote
        .active_units
        .iter()
        .map(|u| i128::from(u.tax_lak.get()))
        .sum();
    let sum_due: i128 = quote
        .active_units
        .iter()
        .map(|u| i128::from(u.total_due_lak.get()))
        .sum();

    assert_eq!(sum_gross, i128::from(quote.gross_lak.get()));
    assert_eq!(sum_prior, i128::from(quote.prior_discount_lak.get()));
    assert_eq!(sum_new, i128::from(quote.new_discount_lak.get()));
    assert_eq!(sum_disc, i128::from(quote.discount_lak.get()));
    assert_eq!(sum_after, i128::from(quote.after_discount_lak.get()));
    assert_eq!(sum_net_ex, i128::from(quote.net_ex_tax_lak.get()));
    assert_eq!(sum_tax, i128::from(quote.tax_lak.get()));
    assert_eq!(sum_due, i128::from(quote.total_due_lak.get()));
    assert_eq!(
        quote.net_ex_tax_lak.get() + quote.tax_lak.get(),
        quote.total_due_lak.get()
    );
}

#[test]
fn property_conserves_every_kip_across_5000_randomized_quotes_permutations_splits_and_merges() {
    let mut rng = SplitMix64::new(0xF1A0_01C0_FFEE_2026);

    for _trial in 0..5_000 {
        // Generate 0..=3 distinct tax policies per trial (mixing exclusive, inclusive, group, unit).
        let profile_count = rng.next_usize(4);
        let mut policies = Vec::with_capacity(profile_count);
        for idx in 0..profile_count {
            let policy = TaxPolicySnapshot::new(
                rng.next_uuid(),
                (idx as i64) + 1,
                bps(rng.next_i64_inclusive(0, i64::from(BPS_SCALE)) as u32),
                rng.next_bool(),
                random_scope(&mut rng),
                random_rounding(&mut rng),
            )
            .unwrap();
            policies.push(policy);
        }

        let unit_count = 1 + rng.next_usize(32);
        let mut units = Vec::with_capacity(unit_count);
        for _ in 0..unit_count {
            let base = rng.next_i64_inclusive(0, 5_000_000);
            let mod_count = rng.next_usize(4);
            let mut deltas = Vec::with_capacity(mod_count);
            let mut running = base;
            for _ in 0..mod_count {
                let min_delta = -running; // Keep unit price nonnegative.
                let delta = rng.next_i64_inclusive(min_delta, 500_000);
                running += delta;
                deltas.push(slak(delta));
            }
            let prior = if running > 0 && rng.next_usize(4) == 0 {
                rng.next_i64_inclusive(0, running)
            } else {
                0
            };
            let tax_policy = if policies.is_empty() || rng.next_usize(4) == 0 {
                None
            } else {
                Some(policies[rng.next_usize(policies.len())])
            };
            let voided = rng.next_usize(8) == 0;
            units.push(UnitInput {
                unit_id: rng.next_uuid(),
                base_price_lak: lak(base),
                modifier_deltas_lak: deltas,
                tax_policy,
                prior_discount_lak: lak(prior),
                eligible_for_new_discount: rng.next_usize(5) != 0,
                voided,
            });
        }

        let discount = match rng.next_usize(3) {
            0 => DiscountPolicy::None,
            1 => DiscountPolicy::Fixed {
                amount_lak: lak(rng.next_i64_inclusive(0, 20_000_000)),
            },
            _ => DiscountPolicy::Percent {
                rate_bps: bps(rng.next_i64_inclusive(0, i64::from(BPS_SCALE)) as u32),
                rounding: random_rounding(&mut rng),
            },
        };

        let quote = quote_ticket(CURRENCY_LAK, &units, discount).expect("property quote");
        assert_quote_conserved(&quote);

        // Input order invariance: shuffled units must yield the exact same quote.
        let mut shuffled = units.clone();
        rng.shuffle(&mut shuffled);
        let quote_shuffled =
            quote_ticket(CURRENCY_LAK, &shuffled, discount).expect("shuffled quote");
        assert_eq!(quote, quote_shuffled);

        // Split & merge conservation whenever there are at least 2 active units.
        if quote.active_units.len() >= 2 {
            let mut active_ids: Vec<Uuid> = quote.active_units.iter().map(|u| u.unit_id).collect();
            rng.shuffle(&mut active_ids);
            let split_k = 1 + rng.next_usize(active_ids.len() - 1);
            let (remaining, moved) =
                split_ticket_quote(&quote, &active_ids[..split_k]).expect("property split");
            assert_quote_conserved(&remaining);
            assert_quote_conserved(&moved);

            assert_eq!(
                remaining.gross_lak.get() + moved.gross_lak.get(),
                quote.gross_lak.get()
            );
            assert_eq!(
                remaining.discount_lak.get() + moved.discount_lak.get(),
                quote.discount_lak.get()
            );
            assert_eq!(
                remaining.tax_lak.get() + moved.tax_lak.get(),
                quote.tax_lak.get()
            );
            assert_eq!(
                remaining.total_due_lak.get() + moved.total_due_lak.get(),
                quote.total_due_lak.get()
            );

            // Chained 3-way split if `remaining` still has >= 2 units, then full merge must equal `quote`.
            let merged = if remaining.active_units.len() >= 2 {
                let sub_id = remaining.active_units[0].unit_id;
                let (rem_a, rem_b) =
                    split_ticket_quote(&remaining, &[sub_id]).expect("chained split");
                assert_quote_conserved(&rem_a);
                assert_quote_conserved(&rem_b);
                merge_ticket_quotes(&[moved, rem_b, rem_a]).expect("3-way merge")
            } else {
                merge_ticket_quotes(&[moved, remaining]).expect("2-way merge")
            };
            assert_eq!(merged, quote);
        }
    }
}

#[test]
fn property_conserves_tenders_refunds_and_shift_ledger_across_2000_trials() {
    let mut rng = SplitMix64::new(0x5E77_1E00_2026_1229);

    let mut shift_movements = Vec::new();
    let opening = lak(rng.next_i64_inclusive(0, 5_000_000));
    let mut expected_drawer: i128 = i128::from(opening.get());

    for _ in 0..2_000 {
        let due_raw = rng.next_i64_inclusive(0, 10_000_000);
        let due = lak(due_raw);

        let settlement = if due_raw == 0 {
            validate_settlement(due, &[], true).expect("zero due settlement")
        } else {
            match rng.next_usize(3) {
                // Pure cash
                0 => {
                    let overpay = rng.next_i64_inclusive(0, 500_000);
                    validate_settlement(
                        due,
                        &[TenderInput::Cash {
                            tender_id: rng.next_uuid(),
                            received_lak: lak(due_raw + overpay),
                        }],
                        false,
                    )
                    .expect("cash settlement")
                }
                // Pure transfer (1 or 2 bank transfers summing to due)
                1 => {
                    if due_raw >= 2 && rng.next_bool() {
                        let first = rng.next_i64_inclusive(1, due_raw - 1);
                        validate_settlement(
                            due,
                            &[
                                TenderInput::Transfer {
                                    tender_id: rng.next_uuid(),
                                    confirmed_lak: lak(first),
                                },
                                TenderInput::Transfer {
                                    tender_id: rng.next_uuid(),
                                    confirmed_lak: lak(due_raw - first),
                                },
                            ],
                            false,
                        )
                        .expect("multi-transfer settlement")
                    } else {
                        validate_settlement(
                            due,
                            &[TenderInput::Transfer {
                                tender_id: rng.next_uuid(),
                                confirmed_lak: due,
                            }],
                            false,
                        )
                        .expect("single-transfer settlement")
                    }
                }
                // Mixed transfer + cash
                _ => {
                    if due_raw >= 2 {
                        let transfer_part = rng.next_i64_inclusive(1, due_raw - 1);
                        let cash_needed = due_raw - transfer_part;
                        let overpay = rng.next_i64_inclusive(0, 200_000);
                        validate_settlement(
                            due,
                            &[
                                TenderInput::Transfer {
                                    tender_id: rng.next_uuid(),
                                    confirmed_lak: lak(transfer_part),
                                },
                                TenderInput::Cash {
                                    tender_id: rng.next_uuid(),
                                    received_lak: lak(cash_needed + overpay),
                                },
                            ],
                            false,
                        )
                        .expect("mixed settlement")
                    } else {
                        validate_settlement(
                            due,
                            &[TenderInput::Cash {
                                tender_id: rng.next_uuid(),
                                received_lak: lak(due_raw),
                            }],
                            false,
                        )
                        .expect("1-kip cash settlement")
                    }
                }
            }
        };

        assert_eq!(
            settlement.cash_applied_lak.get() + settlement.transfer_applied_lak.get(),
            due_raw
        );
        assert_eq!(
            settlement.cash_received_lak.get() - settlement.change_lak.get(),
            settlement.cash_applied_lak.get()
        );

        if !settlement.cash_applied_lak.is_zero() {
            shift_movements.push(CashMovementEntry {
                kind: CashMovementKind::Sale,
                signed_amount_lak: SignedLak::from_lak(settlement.cash_applied_lak),
            });
            expected_drawer += i128::from(settlement.cash_applied_lak.get());
        }

        // Refund ~25% of receipts and record cash refund movement when cash was applied.
        if rng.next_usize(4) == 0 {
            let refund = plan_full_refund(due, &settlement.tenders, false).expect("full refund");
            assert_eq!(refund.refund_total_lak, due);
            assert_eq!(
                refund.cash_refund_lak.get() + refund.transfer_refund_lak.get(),
                due_raw
            );
            for (orig, rev) in settlement.tenders.iter().zip(refund.tenders.iter()) {
                assert_eq!(orig.tender_id, rev.original_tender_id);
                assert_eq!(orig.method, rev.method);
                assert_eq!(orig.amount_applied_lak, rev.refund_amount_lak);
            }
            if !refund.cash_refund_lak.is_zero() {
                shift_movements.push(CashMovementEntry {
                    kind: CashMovementKind::Refund,
                    signed_amount_lak: refund.cash_ledger_delta_lak,
                });
                expected_drawer += i128::from(refund.cash_ledger_delta_lak.get());
            }
            assert_eq!(
                plan_full_refund(due, &settlement.tenders, true),
                Err(MoneyError::InvalidRefundState)
            );
        }
    }

    // Add synthetic CashIn, CashOut, and Adjustment movements.
    shift_movements.push(CashMovementEntry {
        kind: CashMovementKind::CashIn,
        signed_amount_lak: slak(250_000),
    });
    expected_drawer += 250_000;
    shift_movements.push(CashMovementEntry {
        kind: CashMovementKind::CashOut,
        signed_amount_lak: slak(-125_000),
    });
    expected_drawer -= 125_000;
    shift_movements.push(CashMovementEntry {
        kind: CashMovementKind::Adjustment,
        signed_amount_lak: slak(-5_000),
    });
    expected_drawer -= 5_000;

    let actual_cash = lak(expected_drawer.max(0) as i64);
    let rec = reconcile_shift_cash(opening, &shift_movements, actual_cash).expect("shift rec");
    assert_eq!(i128::from(rec.expected_cash_lak.get()), expected_drawer);
    assert_eq!(
        i128::from(rec.variance_lak.get()),
        i128::from(actual_cash.get()) - expected_drawer
    );
}
