//! FIN-01 checked integer LAK monetary primitives, basis points, and exact integer rounding.
//!
//! All accounting values are integer Lao Kip (`i64` bounded to the RFC 8259 / IEEE-754 safe
//! integer range `[-9_007_199_254_740_991, 9_007_199_254_740_991]`). Intermediate multiplications,
//! ratios, and multi-row sums use `i128` / `u128`; binary floating-point is prohibited.

use std::fmt;

use serde::{Deserialize, Deserializer, Serialize, Serializer, de};

pub mod allocation;
pub mod settlement;

pub use allocation::{
    DiscountPolicy, TaxGroupSummary, TaxPolicySnapshot, TicketFinancialQuote, UnitAllocation,
    UnitInput, WeightedUnit, allocate_capped_proportional, allocate_proportional,
    merge_ticket_quotes, quote_ticket, split_ticket_quote,
};
pub use settlement::{
    CashMovementEntry, CashMovementKind, FullRefundPlan, RefundTenderPlan, SettlementPlan,
    ShiftReconciliation, TenderInput, TenderMethod, ValidatedTender, plan_full_refund,
    reconcile_shift_cash, validate_settlement,
};

/// Canonical V1 currency code.
pub const CURRENCY_LAK: &str = "LAK";

/// Maximum JSON-safe nonnegative LAK value (`2^53 - 1`), matching migration `022` and `024`.
pub const MAX_SAFE_LAK: i64 = 9_007_199_254_740_991;

/// Minimum JSON-safe signed LAK value (`-(2^53 - 1)`).
pub const MIN_SAFE_SIGNED_LAK: i64 = -MAX_SAFE_LAK;

/// Basis-point denominator (`100.00% = 10_000 bps`, `10.00% = 1_000 bps`).
pub const BPS_SCALE: u32 = 10_000;

/// Upper bound on units processed in a single financial calculation to bound memory.
pub const MAX_UNITS_PER_CALCULATION: usize = 5_000;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MoneyError {
    NegativeAmount,
    AmountOutOfBounds,
    Overflow,
    DivisionByZero,
    InvalidQuantity,
    InvalidBasisPoints,
    InvalidPolicyVersion,
    UnsupportedCurrency,
    UnsupportedRoundingPolicy,
    InvalidUnitId,
    DuplicateUnitId,
    UnknownUnitId,
    TooManyUnits,
    AllocationExceedsCap,
    ConflictingTaxProfile,
    PriorDiscountExceedsGross,
    EmptySplitSelection,
    SplitMovesAllUnits,
    EmptyMergeInput,
    ConservationViolation,
    ZeroTotalRequiresAuthorization,
    UnexpectedTenderForZeroDue,
    EmptyTendersForPositiveDue,
    ZeroAppliedTender,
    MultipleCashTenders,
    TransferExceedsDue,
    InsufficientFunds,
    InvalidTenderId,
    DuplicateTenderId,
    InvalidRefundState,
    InvalidCashMovementSign,
}

impl fmt::Display for MoneyError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{self:?}")
    }
}

impl std::error::Error for MoneyError {}

pub type MoneyResult<T> = Result<T, MoneyError>;

/// Nonnegative integer LAK bounded to `0..=MAX_SAFE_LAK`.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct Lak(i64);

impl Lak {
    pub const ZERO: Self = Self(0);
    pub const MAX: Self = Self(MAX_SAFE_LAK);

    pub const fn new(raw: i64) -> MoneyResult<Self> {
        if raw < 0 {
            Err(MoneyError::NegativeAmount)
        } else if raw > MAX_SAFE_LAK {
            Err(MoneyError::AmountOutOfBounds)
        } else {
            Ok(Self(raw))
        }
    }

    pub const fn get(self) -> i64 {
        self.0
    }

    pub const fn is_zero(self) -> bool {
        self.0 == 0
    }

    pub const fn min(self, other: Self) -> Self {
        if self.0 <= other.0 { self } else { other }
    }

    pub fn checked_add(self, rhs: Self) -> MoneyResult<Self> {
        let sum = i128::from(self.0) + i128::from(rhs.0);
        Self::try_from_i128(sum)
    }

    pub const fn checked_sub(self, rhs: Self) -> MoneyResult<Self> {
        if rhs.0 > self.0 {
            Err(MoneyError::NegativeAmount)
        } else {
            Ok(Self(self.0 - rhs.0))
        }
    }

    pub fn checked_diff(self, rhs: Self) -> MoneyResult<SignedLak> {
        let diff = i128::from(self.0) - i128::from(rhs.0);
        SignedLak::try_from_i128(diff)
    }

    pub fn checked_mul_qty(self, quantity: u32) -> MoneyResult<Self> {
        if quantity == 0 {
            return Err(MoneyError::InvalidQuantity);
        }
        let product = i128::from(self.0) * i128::from(quantity);
        Self::try_from_i128(product)
    }

    pub fn checked_sum<I>(values: I) -> MoneyResult<Self>
    where
        I: IntoIterator<Item = Self>,
    {
        let mut acc: i128 = 0;
        for value in values {
            acc = acc
                .checked_add(i128::from(value.0))
                .ok_or(MoneyError::Overflow)?;
            if acc > i128::from(MAX_SAFE_LAK) {
                return Err(MoneyError::AmountOutOfBounds);
            }
        }
        Self::try_from_i128(acc)
    }

    pub(crate) fn try_from_i128(raw: i128) -> MoneyResult<Self> {
        if raw < 0 {
            return Err(MoneyError::NegativeAmount);
        }
        if raw > i128::from(MAX_SAFE_LAK) {
            return Err(MoneyError::AmountOutOfBounds);
        }
        let narrowed = i64::try_from(raw).map_err(|_| MoneyError::Overflow)?;
        Ok(Self(narrowed))
    }

    pub(crate) fn try_from_u128(raw: u128) -> MoneyResult<Self> {
        if raw > MAX_SAFE_LAK as u128 {
            return Err(MoneyError::AmountOutOfBounds);
        }
        let narrowed = i64::try_from(raw).map_err(|_| MoneyError::Overflow)?;
        Ok(Self(narrowed))
    }
}

impl Serialize for Lak {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        serializer.serialize_i64(self.0)
    }
}

impl<'de> Deserialize<'de> for Lak {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        let raw = i64::deserialize(deserializer)?;
        Self::new(raw).map_err(de::Error::custom)
    }
}

/// Signed integer LAK bounded to `MIN_SAFE_SIGNED_LAK..=MAX_SAFE_LAK` for modifier deltas,
/// signed cash ledger entries, and shift variances.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct SignedLak(i64);

impl SignedLak {
    pub const ZERO: Self = Self(0);

    pub const fn new(raw: i64) -> MoneyResult<Self> {
        if raw < MIN_SAFE_SIGNED_LAK || raw > MAX_SAFE_LAK {
            Err(MoneyError::AmountOutOfBounds)
        } else {
            Ok(Self(raw))
        }
    }

    pub const fn from_lak(amount: Lak) -> Self {
        Self(amount.0)
    }

    pub const fn negated_lak(amount: Lak) -> Self {
        Self(-amount.0)
    }

    pub const fn get(self) -> i64 {
        self.0
    }

    pub fn checked_add(self, rhs: Self) -> MoneyResult<Self> {
        let sum = i128::from(self.0) + i128::from(rhs.0);
        Self::try_from_i128(sum)
    }

    pub fn checked_sub(self, rhs: Self) -> MoneyResult<Self> {
        let diff = i128::from(self.0) - i128::from(rhs.0);
        Self::try_from_i128(diff)
    }

    pub fn checked_sum<I>(values: I) -> MoneyResult<Self>
    where
        I: IntoIterator<Item = Self>,
    {
        let mut acc: i128 = 0;
        for value in values {
            acc = acc
                .checked_add(i128::from(value.0))
                .ok_or(MoneyError::Overflow)?;
            if acc < i128::from(MIN_SAFE_SIGNED_LAK) || acc > i128::from(MAX_SAFE_LAK) {
                return Err(MoneyError::AmountOutOfBounds);
            }
        }
        Self::try_from_i128(acc)
    }

    pub(crate) fn try_from_i128(raw: i128) -> MoneyResult<Self> {
        if raw < i128::from(MIN_SAFE_SIGNED_LAK) || raw > i128::from(MAX_SAFE_LAK) {
            return Err(MoneyError::AmountOutOfBounds);
        }
        let narrowed = i64::try_from(raw).map_err(|_| MoneyError::Overflow)?;
        Ok(Self(narrowed))
    }
}

impl Serialize for SignedLak {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        serializer.serialize_i64(self.0)
    }
}

impl<'de> Deserialize<'de> for SignedLak {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        let raw = i64::deserialize(deserializer)?;
        Self::new(raw).map_err(de::Error::custom)
    }
}

/// Computes `unit_price = base_price + sum(modifier_deltas)` using `i128` accumulation so
/// ordering of positive and negative deltas cannot cause spurious overflow, and requires the
/// resulting unit price and total modifier delta to stay within safe LAK bounds (`>= 0` for price).
pub fn compute_unit_price(
    base_price: Lak,
    modifier_deltas: &[SignedLak],
) -> MoneyResult<(Lak, SignedLak)> {
    let mut delta_acc: i128 = 0;
    for delta in modifier_deltas {
        delta_acc = delta_acc
            .checked_add(i128::from(delta.get()))
            .ok_or(MoneyError::Overflow)?;
    }
    let total_delta = SignedLak::try_from_i128(delta_acc)?;
    let raw_unit = i128::from(base_price.get())
        .checked_add(delta_acc)
        .ok_or(MoneyError::Overflow)?;
    let unit_price = Lak::try_from_i128(raw_unit)?;
    Ok((unit_price, total_delta))
}

/// Integer basis points bounded to `0..=10_000` (`0.00%` to `100.00%`).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct BasisPoints(u32);

impl BasisPoints {
    pub const ZERO: Self = Self(0);
    pub const MAX: Self = Self(BPS_SCALE);

    pub const fn new(raw: u32) -> MoneyResult<Self> {
        if raw > BPS_SCALE {
            Err(MoneyError::InvalidBasisPoints)
        } else {
            Ok(Self(raw))
        }
    }

    pub fn try_from_i32(raw: i32) -> MoneyResult<Self> {
        let nonneg = u32::try_from(raw).map_err(|_| MoneyError::InvalidBasisPoints)?;
        Self::new(nonneg)
    }

    pub const fn get(self) -> u32 {
        self.0
    }
}

impl Serialize for BasisPoints {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        serializer.serialize_u32(self.0)
    }
}

impl<'de> Deserialize<'de> for BasisPoints {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        let raw = u32::deserialize(deserializer)?;
        Self::new(raw).map_err(de::Error::custom)
    }
}

/// Approved integer rounding mode for basis-point discounts and tax ratios.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum RoundingMode {
    /// Round half away from zero (`2 * rem >= denom`).
    HalfUp,
    /// Round half to even (`2 * rem > denom`, or `2 * rem == denom` when quotient is odd).
    HalfEven,
    /// Round toward zero (`rem` discarded).
    Floor,
    /// Round away from zero (`rem > 0` adds `1`).
    Ceil,
}

/// Approved tax rounding scope per Master Blueprint §9.1 Step 5.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum TaxScope {
    /// Round once on the sum of net amounts per tax group, then allocate deterministically across units.
    Group,
    /// Round independently on each unit's net amount; group tax is the exact sum of unit taxes.
    Unit,
}

/// Parses a catalog `rounding_policy` string into `(TaxScope, RoundingMode)`.
/// Unknown or unapproved policy strings fail closed with `UnsupportedRoundingPolicy`.
pub fn parse_rounding_policy(policy: &str) -> MoneyResult<(TaxScope, RoundingMode)> {
    match policy.trim() {
        "half_up" | "group_half_up" | "synthetic_half_up" => {
            Ok((TaxScope::Group, RoundingMode::HalfUp))
        }
        "half_even" | "group_half_even" | "bankers" => {
            Ok((TaxScope::Group, RoundingMode::HalfEven))
        }
        "floor" | "group_floor" | "down" => Ok((TaxScope::Group, RoundingMode::Floor)),
        "ceil" | "group_ceil" | "up" => Ok((TaxScope::Group, RoundingMode::Ceil)),
        "unit_half_up" => Ok((TaxScope::Unit, RoundingMode::HalfUp)),
        "unit_half_even" => Ok((TaxScope::Unit, RoundingMode::HalfEven)),
        "unit_floor" => Ok((TaxScope::Unit, RoundingMode::Floor)),
        "unit_ceil" => Ok((TaxScope::Unit, RoundingMode::Ceil)),
        _ => Err(MoneyError::UnsupportedRoundingPolicy),
    }
}

/// Evaluates `round(numerator / denominator)` in exact `u128` integer arithmetic.
pub fn round_ratio(numerator: u128, denominator: u128, mode: RoundingMode) -> MoneyResult<Lak> {
    if denominator == 0 {
        return Err(MoneyError::DivisionByZero);
    }
    let quotient = numerator / denominator;
    let remainder = numerator % denominator;
    let round_up = match mode {
        RoundingMode::Floor => false,
        RoundingMode::Ceil => remainder > 0,
        RoundingMode::HalfUp => {
            // Compare `remainder` against `ceil(denominator / 2)` without `remainder * 2` overflow:
            // `2 * remainder >= denominator`  <=>  `remainder >= (denominator + 1) / 2` when denom is odd,
            // and `remainder >= denominator / 2` when denom is even, which is `denominator.div_ceil(2)`.
            remainder >= denominator.div_ceil(2)
        }
        RoundingMode::HalfEven => {
            let half_floor = denominator / 2;
            if denominator.is_multiple_of(2) {
                if remainder > half_floor {
                    true
                } else if remainder < half_floor {
                    false
                } else {
                    quotient % 2 == 1
                }
            } else {
                // Odd denominator can never tie at exact 0.5.
                remainder > half_floor
            }
        }
    };
    let rounded = if round_up {
        quotient.checked_add(1).ok_or(MoneyError::Overflow)?
    } else {
        quotient
    };
    Lak::try_from_u128(rounded)
}
