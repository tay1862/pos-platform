//! Named ticket commands, input validation, and committed receipts (OPS-01).

use serde::{Deserialize, Serialize};
use uuid::Uuid;

pub mod production;

use crate::{
    authentication::AuthError,
    catalog::{CatalogError, MAX_LAK, SaleItem},
};

pub const MAX_TICKET_NAME_CHARS: usize = 120;
pub const MAX_NOTE_CHARS: usize = 280;
pub const MAX_ITEMS_PER_ROUND: usize = 50;
pub const MAX_UNITS_PER_ROUND: u32 = 200;
pub const MAX_UNITS_PER_LINE: u32 = 100;
pub const MAX_PRESETS_PER_STORE: i64 = 200;
pub const PRESET_SORT_MIN: i32 = -10_000;
pub const PRESET_SORT_MAX: i32 = 10_000;

#[derive(Debug, PartialEq, Eq)]
pub enum TicketError {
    Auth(AuthError),
    Catalog(CatalogError),
    NotFound,
    VersionConflict,
    TicketLocked,
    PaymentReviewRequired,
    ApprovalUnavailable,
    StationDenied,
    DuplicateTicketName(Option<DuplicateTicketConflict>),
    BusinessRuleViolation,
}

impl From<AuthError> for TicketError {
    fn from(error: AuthError) -> Self {
        Self::Auth(error)
    }
}

impl From<CatalogError> for TicketError {
    fn from(error: CatalogError) -> Self {
        match error {
            CatalogError::Auth(auth) => Self::Auth(auth),
            other => Self::Catalog(other),
        }
    }
}

pub type TicketResult<T> = Result<T, TicketError>;

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct DuplicateTicketConflict {
    pub existing_ticket_id: Uuid,
    pub existing_short_id: String,
    pub existing_name: String,
}

/// Stable short display ID derived from the last two bytes of the ticket UUID (e.g. `#0125`).
pub fn short_id(ticket_id: Uuid) -> String {
    let b = ticket_id.as_bytes();
    format!("#{:02X}{:02X}", b[14], b[15])
}

/// Trims a ticket or preset display label and rejects empty, overlong, or control-character strings.
/// Case folding is performed by PostgreSQL `lower(btrim(name))` so SQL checks always agree.
pub fn normalize_ticket_name(raw: &str) -> Result<String, AuthError> {
    let trimmed = raw.trim();
    if trimmed.is_empty()
        || trimmed.chars().count() > MAX_TICKET_NAME_CHARS
        || trimmed.chars().any(char::is_control)
    {
        return Err(AuthError::InvalidRequest);
    }
    Ok(trimmed.to_owned())
}

/// Trims an optional line note, turning blank text into `None` and rejecting control characters.
pub fn normalize_item_note(raw: Option<&str>) -> Result<Option<String>, AuthError> {
    let Some(raw) = raw else {
        return Ok(None);
    };
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return Ok(None);
    }
    if trimmed.chars().count() > MAX_NOTE_CHARS || trimmed.chars().any(char::is_control) {
        return Err(AuthError::InvalidRequest);
    }
    Ok(Some(trimmed.to_owned()))
}

/// Normalizes an optional ticket search query.
pub fn normalize_search_query(raw: Option<&str>) -> Result<Option<String>, AuthError> {
    let Some(raw) = raw else {
        return Ok(None);
    };
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return Ok(None);
    }
    if trimmed.chars().count() > MAX_TICKET_NAME_CHARS || trimmed.chars().any(char::is_control) {
        return Err(AuthError::InvalidRequest);
    }
    Ok(Some(trimmed.to_owned()))
}

#[derive(Clone, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct OrderItemInput {
    pub product_id: Uuid,
    pub quantity: u32,
    pub expected_unit_price_lak: i64,
    pub expected_route_version: i64,
    pub modifier_option_ids: Vec<Uuid>,
    #[serde(default)]
    pub note: Option<String>,
}

#[derive(Clone, Serialize)]
pub struct NormalizedOrderItem {
    pub product_id: Uuid,
    pub quantity: u32,
    pub expected_unit_price_lak: i64,
    pub expected_route_version: i64,
    pub modifier_option_ids: Vec<Uuid>,
    pub note: Option<String>,
}

impl NormalizedOrderItem {
    pub fn as_sale_item(&self) -> SaleItem {
        SaleItem {
            product_id: self.product_id,
            quantity: self.quantity,
            expected_unit_price_lak: self.expected_unit_price_lak,
            expected_route_version: self.expected_route_version,
            modifier_option_ids: self.modifier_option_ids.clone(),
        }
    }
}

pub fn validate_round_items(
    items: &[OrderItemInput],
) -> Result<Vec<NormalizedOrderItem>, AuthError> {
    if items.is_empty() || items.len() > MAX_ITEMS_PER_ROUND {
        return Err(AuthError::InvalidRequest);
    }
    let mut total_units: u32 = 0;
    let mut normalized = Vec::with_capacity(items.len());
    for item in items {
        if item.product_id.is_nil()
            || !(1..=MAX_UNITS_PER_LINE).contains(&item.quantity)
            || !(0..=MAX_LAK).contains(&item.expected_unit_price_lak)
            || item.expected_route_version < 1
        {
            return Err(AuthError::InvalidRequest);
        }
        total_units = total_units
            .checked_add(item.quantity)
            .filter(|count| *count <= MAX_UNITS_PER_ROUND)
            .ok_or(AuthError::InvalidRequest)?;
        let note = normalize_item_note(item.note.as_deref())?;
        let mut modifier_option_ids = item.modifier_option_ids.clone();
        modifier_option_ids.sort();
        if modifier_option_ids.iter().any(Uuid::is_nil)
            || modifier_option_ids
                .windows(2)
                .any(|pair| pair[0] == pair[1])
        {
            return Err(AuthError::InvalidRequest);
        }
        normalized.push(NormalizedOrderItem {
            product_id: item.product_id,
            quantity: item.quantity,
            expected_unit_price_lak: item.expected_unit_price_lak,
            expected_route_version: item.expected_route_version,
            modifier_option_ids,
            note,
        });
    }
    Ok(normalized)
}

pub fn checked_add_lak(current: i64, delta: i64) -> Result<i64, AuthError> {
    if current < 0 || delta < 0 {
        return Err(AuthError::InvalidRequest);
    }
    current
        .checked_add(delta)
        .filter(|total| *total <= MAX_LAK)
        .ok_or(AuthError::InvalidRequest)
}

pub fn checked_line_total_lak(unit_price_lak: i64, quantity: u32) -> Result<i64, AuthError> {
    if !(0..=MAX_LAK).contains(&unit_price_lak) || !(1..=MAX_UNITS_PER_LINE).contains(&quantity) {
        return Err(AuthError::InvalidRequest);
    }
    unit_price_lak
        .checked_mul(i64::from(quantity))
        .filter(|total| *total <= MAX_LAK)
        .ok_or(AuthError::InvalidRequest)
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct CreateTicketInput {
    pub command_id: Uuid,
    pub ticket_id: Uuid,
    pub name: String,
    #[serde(default)]
    pub allow_duplicate_name: bool,
    pub catalog_version: i64,
    pub items: Vec<OrderItemInput>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct AppendRoundInput {
    pub command_id: Uuid,
    pub expected_version: i64,
    pub catalog_version: i64,
    pub items: Vec<OrderItemInput>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct RenameTicketInput {
    pub command_id: Uuid,
    pub expected_version: i64,
    pub name: String,
    #[serde(default)]
    pub allow_duplicate_name: bool,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct BillRequestInput {
    pub command_id: Uuid,
    pub expected_version: i64,
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
pub struct BillRequestReceipt {
    pub status: String,
    pub ticket_id: Uuid,
    pub ticket_version: i64,
    pub bill_requested: bool,
    pub event_cursor: i64,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct MergeTicketsInput {
    pub command_id: Uuid,
    pub source_id: Uuid,
    pub source_version: i64,
    pub target_id: Uuid,
    pub target_version: i64,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct SplitTicketInput {
    pub command_id: Uuid,
    pub expected_version: i64,
    pub target_id: Uuid,
    pub target_name: String,
    #[serde(default)]
    pub allow_duplicate_name: bool,
    pub unit_ids: Vec<Uuid>,
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
pub struct TransferAmounts {
    pub gross_lak: i64,
    pub discount_lak: i64,
    pub tax_lak: i64,
    pub total_due_lak: i64,
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
pub struct TicketTransferReceipt {
    pub status: String,
    pub transfer_id: Uuid,
    pub source_id: Uuid,
    pub source_version: i64,
    pub source_status: String,
    pub target_id: Uuid,
    pub target_version: i64,
    pub moved_unit_ids: Vec<Uuid>,
    pub source_amounts: TransferAmounts,
    pub target_amounts: TransferAmounts,
    pub event_cursor: i64,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct CancelUnitsInput {
    pub command_id: Uuid,
    pub expected_version: i64,
    pub reason: String,
    pub units: Vec<crate::approval::CancellationUnit>,
    #[serde(default)]
    pub approval_id: Option<Uuid>,
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
pub struct CancelUnitsReceipt {
    pub status: String,
    pub ticket_id: Uuid,
    pub ticket_version: i64,
    pub cancelled_unit_ids: Vec<Uuid>,
    pub cancelled_job_count: usize,
    pub waiting_gross_lak: Option<i64>,
    pub started_gross_lak: Option<i64>,
    pub event_cursor: i64,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct VoidTicketInput {
    pub command_id: Uuid,
    pub expected_version: i64,
    pub confirmed: bool,
    pub reason: String,
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
pub struct VoidTicketReceipt {
    pub status: String,
    pub ticket_id: Uuid,
    pub ticket_status: String,
    pub ticket_version: i64,
    pub voided_unit_count: u64,
    pub cancelled_job_count: usize,
    pub event_cursor: i64,
}

/// Required explicit business reason; keep the same 400-character limit as approvals.
pub fn normalize_void_reason(raw: &str) -> Result<String, AuthError> {
    let value = raw.trim();
    if !(1..=400).contains(&value.chars().count()) || value.chars().any(char::is_control) {
        return Err(AuthError::InvalidRequest);
    }
    Ok(value.to_owned())
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct CreatePresetInput {
    pub command_id: Uuid,
    pub id: Uuid,
    pub name: String,
    pub sort_order: i32,
    pub active: bool,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct UpdatePresetInput {
    pub command_id: Uuid,
    pub expected_version: i64,
    pub name: String,
    pub sort_order: i32,
    pub active: bool,
}

pub fn validate_preset_fields(name: &str, sort_order: i32) -> Result<String, AuthError> {
    if !(PRESET_SORT_MIN..=PRESET_SORT_MAX).contains(&sort_order) {
        return Err(AuthError::InvalidRequest);
    }
    normalize_ticket_name(name)
}

#[derive(Clone, Copy, Debug, Default, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum TicketStatusFilter {
    #[default]
    Active,
    Open,
    Checkout,
    Closed,
    Voided,
    Merged,
    All,
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
pub struct CommittedLineReceipt {
    pub line_id: Uuid,
    pub product_id: Uuid,
    pub quantity: u32,
    pub unit_price_lak: i64,
    pub station_id: Option<Uuid>,
    pub unit_ids: Vec<Uuid>,
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
pub struct TicketRoundReceipt {
    pub status: String,
    pub ticket_id: Uuid,
    pub short_id: String,
    pub name: String,
    pub ticket_status: String,
    pub ticket_version: i64,
    pub bill_requested: bool,
    pub round_id: Uuid,
    pub round_no: i32,
    pub lines: Vec<CommittedLineReceipt>,
    pub added_unit_count: u32,
    pub added_total_lak: i64,
    pub ticket_total_lak: i64,
    #[serde(default)]
    pub production_jobs_created: u32,
    pub event_cursor: i64,
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
pub struct TicketRenameReceipt {
    pub status: String,
    pub ticket_id: Uuid,
    pub short_id: String,
    pub name: String,
    pub ticket_version: i64,
    pub event_cursor: i64,
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
pub struct TicketNamePreset {
    pub id: Uuid,
    pub name: String,
    pub sort_order: i32,
    pub active: bool,
    pub version: i64,
}

#[derive(Clone, Debug, Default, Serialize, Deserialize, PartialEq, Eq)]
pub struct ProductionSummary {
    pub untracked_units: i64,
    pub waiting_units: i64,
    pub preparing_units: i64,
    pub ready_units: i64,
    pub served_units: i64,
    pub cancelled_units: i64,
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
pub struct TicketSummary {
    pub ticket_id: Uuid,
    pub short_id: String,
    pub name: String,
    pub status: String,
    pub bill_requested: bool,
    pub version: i64,
    pub opened_by: Uuid,
    pub opened_at: String,
    pub last_changed_at: String,
    pub closed_at: Option<String>,
    pub merged_into_id: Option<Uuid>,
    pub round_count: i64,
    pub active_unit_count: i64,
    pub gross_total_lak: i64,
    pub production_summary: ProductionSummary,
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
pub struct TicketPage {
    pub tickets: Vec<TicketSummary>,
    pub next: Option<Uuid>,
}

#[cfg(test)]
mod tests {
    use super::*;

    fn item(product: u128, quantity: u32, price: i64, note: Option<&str>) -> OrderItemInput {
        OrderItemInput {
            product_id: Uuid::from_u128(product),
            quantity,
            expected_unit_price_lak: price,
            expected_route_version: 1,
            modifier_option_ids: vec![],
            note: note.map(str::to_owned),
        }
    }

    #[test]
    fn short_id_uses_last_two_uuid_bytes_uppercase() {
        let id = Uuid::parse_str("00000000-0000-4000-8000-0000000001ab").unwrap();
        assert_eq!(short_id(id), "#01AB");
    }

    #[test]
    fn ticket_name_accepts_lao_text_and_rejects_invalid_labels() {
        assert_eq!(normalize_ticket_name("  ສາລາ 05  ").unwrap(), "ສາລາ 05");
        assert_eq!(normalize_ticket_name("ເຝີງົວພິເສດ").unwrap(), "ເຝີງົວພິເສດ");
        assert_eq!(normalize_ticket_name("   "), Err(AuthError::InvalidRequest));
        assert_eq!(
            normalize_ticket_name("Sala\n01"),
            Err(AuthError::InvalidRequest)
        );
        let max_name = "ກ".repeat(MAX_TICKET_NAME_CHARS);
        assert!(normalize_ticket_name(&max_name).is_ok());
        let too_long = "ກ".repeat(MAX_TICKET_NAME_CHARS + 1);
        assert_eq!(
            normalize_ticket_name(&too_long),
            Err(AuthError::InvalidRequest)
        );
    }

    #[test]
    fn item_note_trims_blank_and_enforces_bounds() {
        assert_eq!(normalize_item_note(None).unwrap(), None);
        assert_eq!(normalize_item_note(Some("   ")).unwrap(), None);
        assert_eq!(
            normalize_item_note(Some(" ບໍ່ເອົາເຜັດ ")).unwrap(),
            Some("ບໍ່ເອົາເຜັດ".to_owned())
        );
        assert_eq!(
            normalize_item_note(Some("ok\tbad")),
            Err(AuthError::InvalidRequest)
        );
        assert_eq!(
            normalize_item_note(Some(&"a".repeat(MAX_NOTE_CHARS + 1))),
            Err(AuthError::InvalidRequest)
        );
    }

    #[test]
    fn round_validation_enforces_item_unit_and_modifier_bounds() {
        assert_eq!(
            validate_round_items(&[]).err(),
            Some(AuthError::InvalidRequest)
        );

        let valid = vec![
            item(1, 100, 10_000, Some("no ice")),
            item(2, 100, 20_000, None),
        ];
        assert_eq!(validate_round_items(&valid).unwrap().len(), 2);

        let over_round_cap = vec![
            item(1, 100, 10_000, None),
            item(2, 100, 10_000, None),
            item(3, 1, 10_000, None),
        ];
        assert_eq!(
            validate_round_items(&over_round_cap).err(),
            Some(AuthError::InvalidRequest)
        );

        let over_line_cap = vec![item(1, 101, 10_000, None)];
        assert_eq!(
            validate_round_items(&over_line_cap).err(),
            Some(AuthError::InvalidRequest)
        );

        let too_many_items: Vec<_> = (1..=51).map(|n| item(n as u128, 1, 1000, None)).collect();
        assert_eq!(
            validate_round_items(&too_many_items).err(),
            Some(AuthError::InvalidRequest)
        );

        let mut dup_mod = item(1, 1, 1000, None);
        let mod_id = Uuid::from_u128(9);
        dup_mod.modifier_option_ids = vec![mod_id, mod_id];
        assert_eq!(
            validate_round_items(&[dup_mod]).err(),
            Some(AuthError::InvalidRequest)
        );
    }

    #[test]
    fn checked_lak_math_guards_safe_integer_bounds() {
        assert_eq!(checked_line_total_lak(45_000, 2).unwrap(), 90_000);
        assert_eq!(
            checked_line_total_lak(MAX_LAK, 2),
            Err(AuthError::InvalidRequest)
        );
        assert_eq!(checked_add_lak(MAX_LAK, 1), Err(AuthError::InvalidRequest));
        assert_eq!(checked_add_lak(130_000, 85_000).unwrap(), 215_000);
    }
}

pub mod checkout;
