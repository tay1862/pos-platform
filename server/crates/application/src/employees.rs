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
