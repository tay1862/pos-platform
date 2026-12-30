//! FIN-02 wire and settlement inputs. All final amounts are checked against the frozen server quote.
use serde::{Deserialize, Serialize};
use uuid::Uuid;

use crate::finance::{
    BasisPoints, DiscountPolicy, Lak, RoundingMode, SettlementPlan, TenderInput,
    TicketFinancialQuote, validate_settlement,
};

use super::{TicketError, TicketResult};

#[derive(Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct CreateCheckout {
    pub command_id: Uuid,
    pub checkout_id: Uuid,
    pub expected_version: i64,
    pub register_id: Uuid,
    pub shift_id: Uuid,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub discount: Option<CheckoutDiscount>,
}

/// Explicit new discount on the unlocked quote. Existing allocated units are not repriced.
#[derive(Clone, Copy, Debug, Deserialize, Serialize)]
#[serde(tag = "kind", rename_all = "snake_case", deny_unknown_fields)]
pub enum CheckoutDiscountPolicy {
    Fixed {
        amount_lak: Lak,
    },
    Percent {
        rate_bps: BasisPoints,
        rounding: RoundingMode,
    },
}

impl From<CheckoutDiscountPolicy> for DiscountPolicy {
    fn from(value: CheckoutDiscountPolicy) -> Self {
        match value {
            CheckoutDiscountPolicy::Fixed { amount_lak } => Self::Fixed { amount_lak },
            CheckoutDiscountPolicy::Percent { rate_bps, rounding } => {
                Self::Percent { rate_bps, rounding }
            }
        }
    }
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct CheckoutDiscount {
    pub policy: CheckoutDiscountPolicy,
    pub reason: String,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct AppliedCheckoutDiscount {
    pub policy: CheckoutDiscountPolicy,
    pub reason: String,
    pub amount_lak: Lak,
}

#[derive(Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct CancelCheckout {
    pub command_id: Uuid,
    pub expected_version: i64,
    pub no_funds_collected: bool,
    pub reason: String,
}

#[derive(Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct ReviewCheckout {
    pub command_id: Uuid,
    pub expected_version: i64,
    pub reason: String,
}

#[derive(Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct CommitCheckout {
    pub command_id: Uuid,
    pub expected_version: i64,
    pub confirmed: bool,
    #[serde(default)]
    pub authorize_zero_total: bool,
    pub review_resolution: Option<String>,
    pub tenders: Vec<CheckoutTender>,
}

#[derive(Debug, Deserialize, Serialize)]
#[serde(
    tag = "method",
    rename_all = "SCREAMING_SNAKE_CASE",
    deny_unknown_fields
)]
pub enum CheckoutTender {
    Cash {
        tender_id: Uuid,
        applied_lak: Lak,
        received_lak: Lak,
    },
    Transfer {
        tender_id: Uuid,
        applied_lak: Lak,
        received_lak: Lak,
        verified: bool,
        reference: String,
    },
}

pub enum CheckoutChange {
    Cancel(CancelCheckout),
    Review(ReviewCheckout),
    Commit(CommitCheckout),
}

impl From<CancelCheckout> for CheckoutChange {
    fn from(input: CancelCheckout) -> Self {
        Self::Cancel(input)
    }
}

impl From<ReviewCheckout> for CheckoutChange {
    fn from(input: ReviewCheckout) -> Self {
        Self::Review(input)
    }
}

impl From<CommitCheckout> for CheckoutChange {
    fn from(input: CommitCheckout) -> Self {
        Self::Commit(input)
    }
}

impl CheckoutChange {
    pub fn identity(&self) -> (Uuid, i64, &'static str) {
        match self {
            Self::Cancel(i) => (i.command_id, i.expected_version, "checkout.cancel"),
            Self::Review(i) => (i.command_id, i.expected_version, "checkout.review"),
            Self::Commit(i) => (i.command_id, i.expected_version, "checkout.commit"),
        }
    }
}

#[derive(Clone, Debug, Deserialize, Serialize)]
pub struct CheckoutView {
    pub checkout_id: Uuid,
    pub ticket_id: Uuid,
    pub checkout_version: i64,
    pub ticket_version: i64,
    pub status: String,
    pub expires_at: String,
    /// Current server decision; old persisted command views fail closed.
    #[serde(default)]
    pub collection_allowed: bool,
    pub register_id: Uuid,
    pub shift_id: Uuid,
    pub quote: TicketFinancialQuote,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub discount: Option<AppliedCheckoutDiscount>,
    pub payment_id: Option<Uuid>,
    pub receipt_id: Option<Uuid>,
}

pub fn reason(value: &str) -> TicketResult<&str> {
    let value = value.trim();
    if value.is_empty() || value.chars().count() > 240 || value.chars().any(char::is_control) {
        return Err(crate::authentication::AuthError::InvalidRequest.into());
    }
    Ok(value)
}

impl CommitCheckout {
    pub fn settlement(&self, due: Lak) -> TicketResult<SettlementPlan> {
        if !self.confirmed
            || self.tenders.len() > 16
            || (self.authorize_zero_total && !due.is_zero())
        {
            return Err(TicketError::BusinessRuleViolation);
        }
        let mut references = std::collections::HashSet::new();
        let input = self
            .tenders
            .iter()
            .map(|tender| match tender {
                CheckoutTender::Cash {
                    tender_id,
                    received_lak,
                    ..
                } => Ok(TenderInput::Cash {
                    tender_id: *tender_id,
                    received_lak: *received_lak,
                }),
                CheckoutTender::Transfer {
                    tender_id,
                    applied_lak,
                    received_lak,
                    verified,
                    reference,
                } => {
                    let reference = reason(reference)?;
                    if !*verified || applied_lak != received_lak || !references.insert(reference) {
                        return Err(TicketError::BusinessRuleViolation);
                    }
                    Ok(TenderInput::Transfer {
                        tender_id: *tender_id,
                        confirmed_lak: *received_lak,
                    })
                }
            })
            .collect::<TicketResult<Vec<_>>>()?;
        let plan = validate_settlement(due, &input, self.authorize_zero_total)
            .map_err(|_| TicketError::BusinessRuleViolation)?;
        if self
            .tenders
            .iter()
            .zip(&plan.tenders)
            .any(|(tender, checked)| {
                let applied = match tender {
                    CheckoutTender::Cash { applied_lak, .. }
                    | CheckoutTender::Transfer { applied_lak, .. } => *applied_lak,
                };
                applied != checked.amount_applied_lak
            })
        {
            return Err(TicketError::BusinessRuleViolation);
        }
        Ok(plan)
    }
}
