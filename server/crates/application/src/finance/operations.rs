//! FIN-03 requests contain authority-independent IDs, confirmations and counted cash.
use serde::{Deserialize, Serialize};
use uuid::Uuid;

use super::{Lak, SignedLak};

#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct OpenShift {
    pub command_id: Uuid,
    pub shift_id: Uuid,
    pub register_id: Uuid,
    pub opening_cash_lak: Lak,
}

#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct MoveCash {
    pub command_id: Uuid,
    pub expected_version: i64,
    pub kind: ManualMovement,
    pub signed_amount_lak: SignedLak,
    pub reason: String,
}

#[derive(Clone, Copy, Deserialize, Serialize)]
#[serde(rename_all = "SCREAMING_SNAKE_CASE")]
pub enum ManualMovement {
    In,
    Out,
    Adjustment,
}

#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct CloseShift {
    pub command_id: Uuid,
    pub expected_version: i64,
    pub actual_cash_lak: Lak,
    pub confirmed: bool,
}

#[derive(Deserialize, Serialize)]
#[serde(
    tag = "action",
    rename_all = "SCREAMING_SNAKE_CASE",
    deny_unknown_fields
)]
pub enum RefundReturn {
    Prepare {
        command_id: Uuid,
        refund_id: Uuid,
        register_id: Uuid,
        shift_id: Uuid,
        reason: String,
    },
    Review {
        command_id: Uuid,
        refund_id: Uuid,
        expected_version: i64,
        reason: String,
    },
    Cancel {
        command_id: Uuid,
        refund_id: Uuid,
        expected_version: i64,
        no_funds_returned: bool,
        reason: String,
    },
    Commit {
        command_id: Uuid,
        refund_id: Uuid,
        expected_version: i64,
        confirmed: bool,
        cash_returned: bool,
        transfer_returns: Vec<TransferReturn>,
        reconciliation_reason: Option<String>,
    },
}

#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct TransferReturn {
    pub original_tender_id: Uuid,
    pub reference: String,
}

impl RefundReturn {
    pub fn command_id(&self) -> Uuid {
        match self {
            Self::Prepare { command_id, .. }
            | Self::Review { command_id, .. }
            | Self::Cancel { command_id, .. }
            | Self::Commit { command_id, .. } => *command_id,
        }
    }
}
