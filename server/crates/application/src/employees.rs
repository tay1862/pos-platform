//! Employee administration: Owner-only Staff/Kitchen membership, not global account controls.
use crate::authentication::AuthError;
use serde::{Deserialize, Serialize};
use uuid::Uuid;

#[derive(Clone, Copy, Debug, Deserialize, Serialize, PartialEq, Eq)]
#[serde(rename_all = "SCREAMING_SNAKE_CASE")]
pub enum EmployeeRole {
    Staff,
    Kitchen,
}
impl EmployeeRole {
    pub const fn key(self) -> &'static str {
        match self {
            Self::Staff => "STAFF",
            Self::Kitchen => "KITCHEN",
        }
    }
}

#[derive(Clone, Copy, Debug, Deserialize, Serialize, PartialEq, Eq)]
#[serde(rename_all = "SCREAMING_SNAKE_CASE")]
pub enum EmployeeStatus {
    Active,
    Inactive,
}
impl EmployeeStatus {
    pub const fn key(self) -> &'static str {
        match self {
            Self::Active => "ACTIVE",
            Self::Inactive => "INACTIVE",
        }
    }
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct EmployeeCreate {
    pub command_id: Uuid,
    pub id: Uuid,
    pub display_name: String,
    pub role: EmployeeRole,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct EmployeeEdit {
    pub command_id: Uuid,
    pub expected_version: i64,
    pub display_name: String,
    pub status: EmployeeStatus,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub role: Option<EmployeeRole>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub affected_store_ids: Option<Vec<Uuid>>,
}

#[derive(Clone, Debug, Deserialize, Serialize, PartialEq, Eq)]
pub struct EmployeeView {
    pub id: Uuid,
    pub display_name: String,
    pub role: String,
    pub status: String,
    pub version: i64,
}

#[derive(Debug, Serialize)]
pub struct EmployeePage {
    pub items: Vec<EmployeeView>,
    pub next_after: Option<Uuid>,
}

#[derive(Debug)]
pub enum EmployeeError {
    Auth(AuthError),
    NotFound,
    VersionConflict,
    MultiStore,
    Ineligible,
    AssignmentBlocked,
}
impl From<AuthError> for EmployeeError {
    fn from(error: AuthError) -> Self {
        Self::Auth(error)
    }
}
pub type EmployeeResult<T> = Result<T, EmployeeError>;

pub fn normalize_name(value: &str) -> Result<String, AuthError> {
    let name = value.trim();
    if name.is_empty() || name.chars().count() > 120 || name.chars().any(char::is_control) {
        return Err(AuthError::InvalidRequest);
    }
    Ok(name.to_owned())
}

/// Explicit store overrides, sorted by key for stable request identity.
#[derive(Clone, Debug, Deserialize, Serialize, PartialEq, Eq)]
#[serde(deny_unknown_fields)]
pub struct EmployeePermission {
    pub permission_key: String,
    pub allowed: bool,
    pub amount_limit_lak: Option<i64>,
}
#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct EmployeePermissionsEdit {
    pub command_id: Uuid,
    pub expected_permission_epoch: i64,
    pub overrides: Vec<EmployeePermission>,
}
#[derive(Clone, Debug, Deserialize, Serialize, PartialEq, Eq)]
pub struct EmployeePermissionsView {
    pub id: Uuid,
    pub permission_epoch: i64,
    pub overrides: Vec<EmployeePermission>,
    pub inherited: Vec<EmployeePermission>,
}
pub fn normalize_permissions(
    mut overrides: Vec<EmployeePermission>,
) -> Result<Vec<EmployeePermission>, AuthError> {
    use crate::{authorization::Capability, catalog::MAX_LAK};
    if overrides.len() > Capability::ALL.len() {
        return Err(AuthError::InvalidRequest);
    }
    for row in &overrides {
        let capability = Capability::from_key(&row.permission_key)
            .filter(|key| key.is_staff_configurable())
            .ok_or(AuthError::InvalidRequest)?;
        if row.amount_limit_lak.is_some_and(|amount| {
            !row.allowed
                || !capability.supports_staff_amount_limit()
                || !(0..=MAX_LAK).contains(&amount)
        }) {
            return Err(AuthError::InvalidRequest);
        }
    }
    overrides.sort_by(|a, b| a.permission_key.cmp(&b.permission_key));
    if overrides
        .windows(2)
        .any(|pair| pair[0].permission_key == pair[1].permission_key)
    {
        return Err(AuthError::InvalidRequest);
    }
    Ok(overrides)
}
#[derive(Clone, Debug, Deserialize, Serialize, PartialEq, Eq)]
pub struct EmployeeStoreAssignment {
    pub store_id: Uuid,
    pub store_name: String,
    pub active: bool,
    pub version: i64,
}
#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct EmployeeStoreAssignmentEdit {
    pub command_id: Uuid,
    pub expected_version: i64,
    pub active: bool,
}

#[derive(Debug, Serialize)]
pub struct EmployeeStoreAssignmentPage {
    pub items: Vec<EmployeeStoreAssignment>,
    pub next_after: Option<Uuid>,
}

#[cfg(test)]
mod permission_tests {
    use super::*;
    fn row(key: &str, allowed: bool, cap: Option<i64>) -> EmployeePermission {
        EmployeePermission {
            permission_key: key.to_owned(),
            allowed,
            amount_limit_lak: cap,
        }
    }
    #[test]
    fn overrides_validate_role_limits_and_stable_order() {
        let sorted = normalize_permissions(vec![
            row("ticket.append", false, None),
            row("payment.collect", true, Some(1000)),
        ])
        .unwrap();
        assert_eq!(sorted[0].permission_key, "payment.collect");
        for invalid in [
            vec![row("payment.refund", true, None)],
            vec![row("permission.manage", false, None)],
            vec![row("ticket.append", true, Some(100))],
            vec![row("payment.collect", false, Some(100))],
            vec![row("payment.collect", true, Some(-1))],
            vec![row("unknown", true, None)],
            vec![
                row("ticket.append", true, None),
                row("ticket.append", false, None),
            ],
        ] {
            assert!(normalize_permissions(invalid).is_err());
        }
        assert!(normalize_permissions(vec![]).unwrap().is_empty());
    }
}
