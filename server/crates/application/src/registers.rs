//! Owner-scoped register management inputs. Receipt series identity is server controlled.
use serde::{Deserialize, Serialize};
use uuid::Uuid;

use crate::authentication::AuthError;

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct RegisterCreate {
    pub command_id: Uuid,
    pub id: Uuid,
    pub name: String,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct RegisterEdit {
    pub command_id: Uuid,
    pub expected_version: i64,
    pub name: String,
    pub active: bool,
}

#[derive(Clone, Debug, Deserialize, Serialize, PartialEq, Eq)]
pub struct RegisterView {
    pub id: Uuid,
    pub name: String,
    pub receipt_series_id: Uuid,
    pub active: bool,
    pub version: i64,
}

#[derive(Debug, Serialize)]
pub struct RegisterPage {
    pub items: Vec<RegisterView>,
    pub next_after: Option<Uuid>,
}

#[derive(Debug)]
pub enum RegisterError {
    Auth(AuthError),
    NotFound,
    VersionConflict,
    ActiveShift,
    UnresolvedCheckout,
    InvalidBinding,
}

impl From<AuthError> for RegisterError {
    fn from(error: AuthError) -> Self {
        Self::Auth(error)
    }
}

pub type RegisterResult<T> = Result<T, RegisterError>;

pub fn normalize_name(raw: &str) -> Result<String, AuthError> {
    let name = raw.trim();
    if name.is_empty() || name.chars().count() > 120 || name.chars().any(char::is_control) {
        return Err(AuthError::InvalidRequest);
    }
    Ok(name.to_owned())
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct DeviceRegisterEdit {
    pub command_id: Uuid,
    pub expected_version: i64,
    #[serde(deserialize_with = "required_nullable_uuid")]
    pub register_id: Option<Uuid>,
}

fn required_nullable_uuid<'de, D: serde::Deserializer<'de>>(
    deserializer: D,
) -> Result<Option<Uuid>, D::Error> {
    Option::<Uuid>::deserialize(deserializer)
}

#[derive(Clone, Debug, Deserialize, Serialize, PartialEq, Eq)]
pub struct DeviceRegisterView {
    pub device_id: Uuid,
    pub register_id: Option<Uuid>,
    pub version: i64,
}
