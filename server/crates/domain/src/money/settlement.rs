//! Tender settlement validation, full-receipt refund tender reversal, and shift cash reconciliation
//! per Master Blueprint §§9.1–9.3 (`FIN-04`, `FIN-06`, `FIN-07`, `FIN-10`).

use std::collections::HashSet;

use serde::{Deserialize, Serialize};
use uuid::Uuid;

use super::{Lak, MoneyError, MoneyResult, SignedLak};

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "SCREAMING_SNAKE_CASE")]
pub enum TenderMethod {
    Cash,
    Transfer,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "method", rename_all = "SCREAMING_SNAKE_CASE")]
pub enum TenderInput {
    Cash { tender_id: Uuid, received_lak: Lak },
    Transfer { tender_id: Uuid, confirmed_lak: Lak },
}

impl TenderInput {
    pub const fn tender_id(&self) -> Uuid {
        match self {
            Self::Cash { tender_id, .. } | Self::Transfer { tender_id, .. } => *tender_id,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct ValidatedTender {
    pub tender_id: Uuid,
    pub method: TenderMethod,
    pub amount_applied_lak: Lak,
    pub received_lak: Lak,
    pub change_lak: Lak,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct SettlementPlan {
    pub total_due_lak: Lak,
    pub tenders: Vec<ValidatedTender>,
    pub cash_received_lak: Lak,
    pub cash_applied_lak: Lak,
    pub transfer_applied_lak: Lak,
    pub change_lak: Lak,
}

/// Validates cash, transfer, mixed, or authorized zero-total settlement against `total_due_lak`
/// (Master Blueprint §6.1 & §9.1 Step 7, aligned with `pos.payment_tenders` constraints).
pub fn validate_settlement(
    total_due_lak: Lak,
    tenders: &[TenderInput],
    zero_total_authorized: bool,
) -> MoneyResult<SettlementPlan> {
    if total_due_lak.is_zero() {
        if !tenders.is_empty() {
            return Err(MoneyError::UnexpectedTenderForZeroDue);
        }
        if !zero_total_authorized {
            return Err(MoneyError::ZeroTotalRequiresAuthorization);
        }
        return Ok(SettlementPlan {
            total_due_lak: Lak::ZERO,
            tenders: Vec::new(),
            cash_received_lak: Lak::ZERO,
            cash_applied_lak: Lak::ZERO,
            transfer_applied_lak: Lak::ZERO,
            change_lak: Lak::ZERO,
        });
    }

    if tenders.is_empty() {
        return Err(MoneyError::EmptyTendersForPositiveDue);
    }

    let mut seen_ids = HashSet::with_capacity(tenders.len());
    let mut transfer_sum = Lak::ZERO;
    let mut cash_tender: Option<(Uuid, Lak)> = None;

    for tender in tenders {
        let id = tender.tender_id();
        if id.is_nil() {
            return Err(MoneyError::InvalidTenderId);
        }
        if !seen_ids.insert(id) {
            return Err(MoneyError::DuplicateTenderId);
        }
        match *tender {
            TenderInput::Transfer { confirmed_lak, .. } => {
                if confirmed_lak.is_zero() {
                    return Err(MoneyError::ZeroAppliedTender);
                }
                transfer_sum = transfer_sum.checked_add(confirmed_lak)?;
            }
            TenderInput::Cash { received_lak, .. } => {
                if cash_tender.is_some() {
                    return Err(MoneyError::MultipleCashTenders);
                }
                if received_lak.is_zero() {
                    return Err(MoneyError::ZeroAppliedTender);
                }
                cash_tender = Some((id, received_lak));
            }
        }
    }

    if transfer_sum > total_due_lak {
        return Err(MoneyError::TransferExceedsDue);
    }

    let remaining_after_transfer = total_due_lak.checked_sub(transfer_sum)?;

    let (cash_received_lak, cash_applied_lak, change_lak) = match cash_tender {
        Some((_, received_lak)) => {
            if remaining_after_transfer.is_zero() {
                // `pos.payment_tenders` requires `amount_applied >= 1` for every tender row.
                return Err(MoneyError::ZeroAppliedTender);
            }
            if received_lak < remaining_after_transfer {
                return Err(MoneyError::InsufficientFunds);
            }
            let change = received_lak.checked_sub(remaining_after_transfer)?;
            (received_lak, remaining_after_transfer, change)
        }
        None => {
            if !remaining_after_transfer.is_zero() {
                return Err(MoneyError::InsufficientFunds);
            }
            (Lak::ZERO, Lak::ZERO, Lak::ZERO)
        }
    };

    let mut validated = Vec::with_capacity(tenders.len());
    for tender in tenders {
        match *tender {
            TenderInput::Transfer {
                tender_id,
                confirmed_lak,
            } => {
                validated.push(ValidatedTender {
                    tender_id,
                    method: TenderMethod::Transfer,
                    amount_applied_lak: confirmed_lak,
                    received_lak: confirmed_lak,
                    change_lak: Lak::ZERO,
                });
            }
            TenderInput::Cash {
                tender_id,
                received_lak,
            } => {
                validated.push(ValidatedTender {
                    tender_id,
                    method: TenderMethod::Cash,
                    amount_applied_lak: cash_applied_lak,
                    received_lak,
                    change_lak,
                });
            }
        }
    }

    let sum_applied = Lak::checked_sum(validated.iter().map(|t| t.amount_applied_lak))?;
    if sum_applied != total_due_lak
        || cash_applied_lak.checked_add(transfer_applied_or_zero(transfer_sum))? != total_due_lak
    {
        return Err(MoneyError::ConservationViolation);
    }

    Ok(SettlementPlan {
        total_due_lak,
        tenders: validated,
        cash_received_lak,
        cash_applied_lak,
        transfer_applied_lak: transfer_sum,
        change_lak,
    })
}

const fn transfer_applied_or_zero(transfer_sum: Lak) -> Lak {
    transfer_sum
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct RefundTenderPlan {
    pub original_tender_id: Uuid,
    pub method: TenderMethod,
    pub refund_amount_lak: Lak,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct FullRefundPlan {
    pub refund_total_lak: Lak,
    pub tenders: Vec<RefundTenderPlan>,
    pub cash_refund_lak: Lak,
    pub transfer_refund_lak: Lak,
    /// Signed cash movement to append to `pos.cash_movements` (`<= 0`; `0` means no cash row).
    pub cash_ledger_delta_lak: SignedLak,
}

/// Plans a V1 full-receipt refund by exact original tender breakdown (`ADR-10`, `FIN-06`, `FIN-07`).
pub fn plan_full_refund(
    receipt_total_lak: Lak,
    original_tenders: &[ValidatedTender],
    already_refunded: bool,
) -> MoneyResult<FullRefundPlan> {
    if already_refunded {
        return Err(MoneyError::InvalidRefundState);
    }
    if receipt_total_lak.is_zero() {
        if !original_tenders.is_empty() {
            return Err(MoneyError::InvalidRefundState);
        }
        return Ok(FullRefundPlan {
            refund_total_lak: Lak::ZERO,
            tenders: Vec::new(),
            cash_refund_lak: Lak::ZERO,
            transfer_refund_lak: Lak::ZERO,
            cash_ledger_delta_lak: SignedLak::ZERO,
        });
    }
    if original_tenders.is_empty() {
        return Err(MoneyError::InvalidRefundState);
    }

    let mut seen = HashSet::with_capacity(original_tenders.len());
    let mut cash_refund_lak = Lak::ZERO;
    let mut transfer_refund_lak = Lak::ZERO;
    let mut refund_tenders = Vec::with_capacity(original_tenders.len());

    for tender in original_tenders {
        if tender.tender_id.is_nil() {
            return Err(MoneyError::InvalidTenderId);
        }
        if !seen.insert(tender.tender_id) {
            return Err(MoneyError::DuplicateTenderId);
        }
        if tender.amount_applied_lak.is_zero() {
            return Err(MoneyError::InvalidRefundState);
        }
        match tender.method {
            TenderMethod::Cash => {
                if tender.received_lak.checked_sub(tender.change_lak)? != tender.amount_applied_lak
                {
                    return Err(MoneyError::InvalidRefundState);
                }
                cash_refund_lak = cash_refund_lak.checked_add(tender.amount_applied_lak)?;
            }
            TenderMethod::Transfer => {
                if !tender.change_lak.is_zero() || tender.received_lak != tender.amount_applied_lak
                {
                    return Err(MoneyError::InvalidRefundState);
                }
                transfer_refund_lak = transfer_refund_lak.checked_add(tender.amount_applied_lak)?;
            }
        }
        refund_tenders.push(RefundTenderPlan {
            original_tender_id: tender.tender_id,
            method: tender.method,
            refund_amount_lak: tender.amount_applied_lak,
        });
    }

    let sum_refund = cash_refund_lak.checked_add(transfer_refund_lak)?;
    if sum_refund != receipt_total_lak {
        return Err(MoneyError::InvalidRefundState);
    }

    Ok(FullRefundPlan {
        refund_total_lak: receipt_total_lak,
        tenders: refund_tenders,
        cash_refund_lak,
        transfer_refund_lak,
        cash_ledger_delta_lak: SignedLak::negated_lak(cash_refund_lak),
    })
}

/// Cash drawer movement types matching `pos.cash_movements.type`.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "SCREAMING_SNAKE_CASE")]
pub enum CashMovementKind {
    Sale,
    Refund,
    #[serde(rename = "IN")]
    CashIn,
    #[serde(rename = "OUT")]
    CashOut,
    Adjustment,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct CashMovementEntry {
    pub kind: CashMovementKind,
    pub signed_amount_lak: SignedLak,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct ShiftReconciliation {
    pub opening_cash_lak: Lak,
    pub cash_sales_lak: Lak,
    pub cash_in_lak: Lak,
    pub cash_refunds_lak: Lak,
    pub cash_out_lak: Lak,
    pub net_adjustments_lak: SignedLak,
    pub expected_cash_lak: SignedLak,
    pub actual_cash_lak: Lak,
    pub variance_lak: SignedLak,
}

/// Reconciles shift cash drawer ledger against actual counted cash (`FIN-10`, Blueprint §9.2):
/// `expected = opening + cash_applied_sales + cash_in - cash_refunds - cash_out + net_adjustments`
/// `variance = actual - expected`.
pub fn reconcile_shift_cash(
    opening_cash_lak: Lak,
    movements: &[CashMovementEntry],
    actual_cash_lak: Lak,
) -> MoneyResult<ShiftReconciliation> {
    let mut cash_sales_lak = Lak::ZERO;
    let mut cash_in_lak = Lak::ZERO;
    let mut cash_refunds_lak = Lak::ZERO;
    let mut cash_out_lak = Lak::ZERO;
    let mut net_adjustments = 0_i128;

    for movement in movements {
        let raw = movement.signed_amount_lak.get();
        match movement.kind {
            CashMovementKind::Sale => {
                if raw <= 0 {
                    return Err(MoneyError::InvalidCashMovementSign);
                }
                cash_sales_lak = cash_sales_lak.checked_add(Lak::new(raw)?)?;
            }
            CashMovementKind::CashIn => {
                if raw <= 0 {
                    return Err(MoneyError::InvalidCashMovementSign);
                }
                cash_in_lak = cash_in_lak.checked_add(Lak::new(raw)?)?;
            }
            CashMovementKind::Refund => {
                if raw >= 0 {
                    return Err(MoneyError::InvalidCashMovementSign);
                }
                let abs = raw.checked_neg().ok_or(MoneyError::Overflow)?;
                cash_refunds_lak = cash_refunds_lak.checked_add(Lak::new(abs)?)?;
            }
            CashMovementKind::CashOut => {
                if raw >= 0 {
                    return Err(MoneyError::InvalidCashMovementSign);
                }
                let abs = raw.checked_neg().ok_or(MoneyError::Overflow)?;
                cash_out_lak = cash_out_lak.checked_add(Lak::new(abs)?)?;
            }
            CashMovementKind::Adjustment => {
                if raw == 0 {
                    return Err(MoneyError::InvalidCashMovementSign);
                }
                net_adjustments = net_adjustments
                    .checked_add(i128::from(raw))
                    .ok_or(MoneyError::Overflow)?;
            }
        }
    }

    let net_adjustments_lak = SignedLak::try_from_i128(net_adjustments)?;
    let opening_cash = i128::from(opening_cash_lak.get());
    let expected_i128 =
        opening_cash + i128::from(cash_sales_lak.get()) + i128::from(cash_in_lak.get())
            - i128::from(cash_refunds_lak.get())
            - i128::from(cash_out_lak.get())
            + net_adjustments;
    let expected_cash_lak = SignedLak::try_from_i128(expected_i128)?;

    let variance_i128 = i128::from(actual_cash_lak.get()) - expected_i128;
    let variance_lak = SignedLak::try_from_i128(variance_i128)?;

    // Include the opening cash before comparing the independently summed ledger.
    let direct_movements_sum =
        SignedLak::checked_sum_i128(movements.iter().map(|m| m.signed_amount_lak))?;
    let direct_expected = opening_cash
        .checked_add(direct_movements_sum)
        .ok_or(MoneyError::Overflow)?;
    if direct_expected != expected_i128 {
        return Err(MoneyError::ConservationViolation);
    }

    Ok(ShiftReconciliation {
        opening_cash_lak,
        cash_sales_lak,
        cash_in_lak,
        cash_refunds_lak,
        cash_out_lak,
        net_adjustments_lak,
        expected_cash_lak,
        actual_cash_lak,
        variance_lak,
    })
}
