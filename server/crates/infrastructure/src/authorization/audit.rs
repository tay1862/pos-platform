//! Scoped read-only audit metadata and explicitly typed, allowlisted detail.
//! No raw stored before/after document or free-text reason is projected.
use pos_application::{
    authentication::{AuthError, Result},
    authorization::{Capability, Decision, Role},
    employees::{EmployeeRole, EmployeeStatus},
};
use serde::Serialize;
use serde_json::Value;
use uuid::Uuid;

use super::{StoreAuthorization, Target, unavailable};

#[derive(Serialize)]
pub struct AuditItem {
    pub id: Uuid,
    pub actor_id: Option<Uuid>,
    pub device_id: Option<Uuid>,
    pub action: String,
    pub target_type: String,
    pub target_id: Option<Uuid>,
    pub request_id: Uuid,
    pub created_at: String,
}

#[derive(Serialize)]
pub struct AuditPage {
    pub items: Vec<AuditItem>,
    pub next_after: Option<Uuid>,
}

#[derive(Serialize)]
pub struct AuditDetail {
    pub metadata: AuditItem,
    pub change: Option<AuditChange>,
}

#[derive(Serialize)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum AuditChange {
    CatalogVersion {
        before_version: Option<i64>,
        after_version: i64,
    },
    RegisterState {
        before_version: Option<i64>,
        after_version: i64,
        before_active: Option<bool>,
        after_active: bool,
    },
    EmployeeState {
        before: Option<EmployeeAuditState>,
        after: EmployeeAuditState,
    },
}

/// Deliberately excludes display name, account IDs, credentials and branch
/// assignments from the historical change projection.
#[derive(Serialize)]
pub struct EmployeeAuditState {
    pub version: i64,
    pub role: EmployeeRole,
    pub status: EmployeeStatus,
}

fn checked_version(value: Option<Value>) -> Option<i64> {
    let version = value?.as_i64()?;
    (1..=9_007_199_254_740_991)
        .contains(&version)
        .then_some(version)
}

fn checked_transition(before: Option<Value>, after: Option<Value>) -> Option<(Option<i64>, i64)> {
    let after = checked_version(after)?;
    let previous = match before {
        None => {
            if after != 1 {
                return None;
            }
            None
        }
        value => {
            let before = checked_version(value)?;
            if before.checked_add(1)? != after {
                return None;
            }
            Some(before)
        }
    };
    Some((previous, after))
}

fn typed_change(
    action: &str,
    target_type: &str,
    before_version: Option<Value>,
    after_version: Option<Value>,
    before_active: Option<Value>,
    after_active: Option<Value>,
) -> Option<AuditChange> {
    let (before_version, after_version) = checked_transition(before_version, after_version)?;
    match (target_type, action) {
        (
            "CATALOG",
            "catalog.category_saved"
            | "catalog.product_saved"
            | "catalog.tax_profile_saved"
            | "catalog.modifier_group_saved"
            | "catalog.branch_price_saved"
            | "catalog.availability_saved"
            | "catalog.category_route_saved"
            | "catalog.product_route_saved"
            | "catalog.product_image_saved",
        ) => {
            // Media attachment only edits an existing product, never creates it.
            if action == "catalog.product_image_saved" && before_version.is_none() {
                return None;
            }
            Some(AuditChange::CatalogVersion {
                before_version,
                after_version,
            })
        }
        ("register", "register.create" | "register.edit") => {
            let before_active = match (before_version, before_active) {
                (None, None) => None,
                (Some(_), Some(active)) => Some(active.as_bool()?),
                _ => return None,
            };
            let after_active = after_active?.as_bool()?;
            // Preserve correct create/update shape rather than guessing from
            // incomplete historical details.
            if (action == "register.create") != before_version.is_none()
                || (action == "register.create" && !after_active)
            {
                return None;
            }
            Some(AuditChange::RegisterState {
                before_version,
                after_version,
                before_active,
                after_active,
            })
        }
        _ => None,
    }
}

fn employee_state(
    version: i64,
    role: Option<String>,
    status: Option<String>,
) -> Option<EmployeeAuditState> {
    let role = match role.as_deref()? {
        "STAFF" => EmployeeRole::Staff,
        "KITCHEN" => EmployeeRole::Kitchen,
        _ => return None,
    };
    let status = match status.as_deref()? {
        "ACTIVE" => EmployeeStatus::Active,
        "INACTIVE" => EmployeeStatus::Inactive,
        _ => return None,
    };
    Some(EmployeeAuditState {
        version,
        role,
        status,
    })
}

fn typed_employee_change(
    action: &str,
    before_version: Option<Value>,
    after_version: Option<Value>,
    before_fields: (Option<String>, Option<String>),
    after_fields: (Option<String>, Option<String>),
) -> Option<AuditChange> {
    let (before_version, after_version) = checked_transition(before_version, after_version)?;
    let after = employee_state(after_version, after_fields.0, after_fields.1)?;
    let before = match (action, before_version) {
        ("EMPLOYEE_CREATED", None)
            if after.status == EmployeeStatus::Active
                && before_fields.0.is_none()
                && before_fields.1.is_none() =>
        {
            None
        }
        ("EMPLOYEE_EDITED", Some(version)) => {
            let state = employee_state(version, before_fields.0, before_fields.1)?;
            if state.role != after.role
                && (state.status != EmployeeStatus::Inactive
                    || after.status != EmployeeStatus::Inactive)
            {
                return None;
            }
            Some(state)
        }
        _ => return None,
    };
    Some(AuditChange::EmployeeState { before, after })
}

impl AuditItem {
    fn valid_metadata(&self) -> bool {
        !self.action.is_empty()
            && !self.target_type.is_empty()
            && !self.action.chars().any(char::is_control)
            && !self.target_type.chars().any(char::is_control)
    }
}

impl StoreAuthorization<'_> {
    pub async fn list_audit_events(
        &mut self,
        after: Option<Uuid>,
        limit: u16,
    ) -> Result<AuditPage> {
        if self.actor.role != Role::Owner
            || self
                .check(Capability::AuditRead, Target::Store, None)
                .await?
                != Decision::Allowed
        {
            return Err(AuthError::Forbidden);
        }
        if !(1..=100).contains(&limit) || after.is_some_and(|id| id.is_nil()) {
            return Err(AuthError::InvalidRequest);
        }
        if let Some(cursor) = after {
            let visible: bool = sqlx::query_scalar(
                "SELECT EXISTS(SELECT 1 FROM pos.audit_events
                   WHERE (tenant_id,store_id,id)=($1,$2,$3))",
            )
            .bind(self.actor.tenant_id)
            .bind(self.actor.store_id)
            .bind(cursor)
            .fetch_one(self.tx.as_mut())
            .await
            .map_err(unavailable)?;
            if !visible {
                return Err(AuthError::InvalidRequest);
            }
        }
        // Never select before/after or reason from the DB in this projection.
        // Explicit store predicate also excludes tenant-only events.
        type AuditRow = (
            Uuid,
            Option<Uuid>,
            Option<Uuid>,
            String,
            String,
            Option<Uuid>,
            Uuid,
            String,
        );
        let rows:Vec<AuditRow>=sqlx::query_as(
            "SELECT a.id,a.actor_id,a.device_id,
                    CASE WHEN octet_length(a.action)<=128 THEN a.action END AS action,
                    CASE WHEN octet_length(a.target_type)<=128 THEN a.target_type END AS target_type,
                    a.target_id,a.request_id,
                    to_char(a.created_at AT TIME ZONE 'UTC','YYYY-MM-DD\"T\"HH24:MI:SS.US\"Z\"') AS created_at
               FROM pos.audit_events a
              WHERE (a.tenant_id,a.store_id)=($1,$2)
                AND ($3::uuid IS NULL OR (a.created_at,a.id)<(
                    SELECT c.created_at,c.id FROM pos.audit_events c
                     WHERE (c.tenant_id,c.store_id,c.id)=($1,$2,$3)
                ))
              ORDER BY a.created_at DESC,a.id DESC LIMIT $4"
        ).bind(self.actor.tenant_id).bind(self.actor.store_id).bind(after)
            .bind(i64::from(limit)+1).fetch_all(self.tx.as_mut()).await.map_err(unavailable)?;
        let mut items: Vec<_> = rows
            .into_iter()
            .map(
                |(
                    id,
                    actor_id,
                    device_id,
                    action,
                    target_type,
                    target_id,
                    request_id,
                    created_at,
                )| AuditItem {
                    id,
                    actor_id,
                    device_id,
                    action,
                    target_type,
                    target_id,
                    request_id,
                    created_at,
                },
            )
            .collect();
        if items.iter().any(|item| !item.valid_metadata()) {
            return Err(AuthError::Unavailable);
        }
        let next_after = if items.len() > usize::from(limit) {
            items.pop();
            items.last().map(|item| item.id)
        } else {
            None
        };
        Ok(AuditPage { items, next_after })
    }
    pub async fn audit_event_detail(&mut self, id: Uuid) -> Result<AuditDetail> {
        if self.actor.role != Role::Owner
            || self
                .check(Capability::AuditRead, Target::Store, None)
                .await?
                != Decision::Allowed
        {
            return Err(AuthError::Forbidden);
        }
        if id.is_nil() {
            return Err(AuthError::InvalidRequest);
        }
        // Query only bounded JSON scalar fields. A present but malformed
        // field becomes JSON null (distinct from an absent before snapshot);
        // no raw redacted JSON, free text or reason enters the response.
        type DetailRow = (
            Uuid,
            Option<Uuid>,
            Option<Uuid>,
            String,
            String,
            Option<Uuid>,
            Uuid,
            String,
            Option<Value>,
            Option<Value>,
            Option<Value>,
            Option<Value>,
            Option<String>,
            Option<String>,
            Option<String>,
            Option<String>,
        );
        let row:DetailRow = sqlx::query_as(
            "SELECT id, actor_id, device_id,
                CASE WHEN octet_length(action)<=128 THEN action END,
                CASE WHEN octet_length(target_type)<=128 THEN target_type END,
                target_id, request_id,
                to_char(created_at AT TIME ZONE 'UTC','YYYY-MM-DD\"T\"HH24:MI:SS.US\"Z\"'),
                CASE WHEN before_redacted IS NULL THEN NULL
                     WHEN jsonb_typeof(before_redacted->'version')='number'
                      AND octet_length(before_redacted->>'version')<=16 THEN before_redacted->'version'
                     ELSE 'null'::jsonb END,
                CASE WHEN jsonb_typeof(after_redacted->'version')='number'
                      AND octet_length(after_redacted->>'version')<=16 THEN after_redacted->'version'
                     ELSE 'null'::jsonb END,
                CASE WHEN before_redacted IS NULL THEN NULL
                     WHEN jsonb_typeof(before_redacted->'active')='boolean' THEN before_redacted->'active'
                     ELSE 'null'::jsonb END,
                CASE WHEN jsonb_typeof(after_redacted->'active')='boolean' THEN after_redacted->'active'
                     ELSE 'null'::jsonb END,
                CASE WHEN before_redacted->>'role' IN ('STAFF','KITCHEN') THEN before_redacted->>'role' END,
                CASE WHEN after_redacted->>'role' IN ('STAFF','KITCHEN') THEN after_redacted->>'role' END,
                CASE WHEN before_redacted->>'status' IN ('ACTIVE','INACTIVE') THEN before_redacted->>'status' END,
                CASE WHEN after_redacted->>'status' IN ('ACTIVE','INACTIVE') THEN after_redacted->>'status' END
             FROM pos.audit_events WHERE (tenant_id,store_id,id)=($1,$2,$3)"
        ).bind(self.actor.tenant_id).bind(self.actor.store_id).bind(id)
         .fetch_optional(self.tx.as_mut()).await.map_err(unavailable)?.ok_or(AuthError::InvalidRequest)?;
        let (
            id,
            actor_id,
            device_id,
            action,
            target_type,
            target_id,
            request_id,
            created_at,
            before_version,
            after_version,
            before_active,
            after_active,
            before_role,
            after_role,
            before_status,
            after_status,
        ) = row;
        let change = target_id.filter(|id| !id.is_nil()).and_then(|_| {
            if target_type == "EMPLOYEE" {
                return typed_employee_change(
                    &action,
                    before_version,
                    after_version,
                    (before_role, before_status),
                    (after_role, after_status),
                );
            }
            typed_change(
                &action,
                &target_type,
                before_version,
                after_version,
                before_active,
                after_active,
            )
        });
        let metadata = AuditItem {
            id,
            actor_id,
            device_id,
            action,
            target_type,
            target_id,
            request_id,
            created_at,
        };
        if !metadata.valid_metadata() {
            return Err(AuthError::Unavailable);
        }
        if self
            .check(Capability::AuditRead, Target::Store, None)
            .await?
            != Decision::Allowed
        {
            return Err(AuthError::Forbidden);
        }
        Ok(AuditDetail { metadata, change })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn typed_versions_require_exact_valid_transition() {
        assert!(matches!(
            typed_change(
                "catalog.product_saved",
                "CATALOG",
                None,
                Some(json!(1)),
                None,
                None
            ),
            Some(AuditChange::CatalogVersion {
                before_version: None,
                after_version: 1
            })
        ));
        assert!(matches!(
            typed_change(
                "catalog.product_saved",
                "CATALOG",
                Some(json!(1)),
                Some(json!(2)),
                None,
                None
            ),
            Some(AuditChange::CatalogVersion {
                before_version: Some(1),
                after_version: 2
            })
        ));
        for (before, after) in [
            (Some(json!(null)), Some(json!(1))),
            (Some(json!("1")), Some(json!(2))),
            (Some(json!(1)), Some(json!(3))),
            (None, Some(json!(2))),
            (
                Some(json!(9007199254740991_i64)),
                Some(json!(9007199254740992_i64)),
            ),
        ] {
            assert!(
                typed_change(
                    "catalog.product_saved",
                    "CATALOG",
                    before,
                    after,
                    None,
                    None
                )
                .is_none()
            );
        }
        assert!(typed_change("unknown", "CATALOG", None, Some(json!(1)), None, None).is_none());
        assert!(
            typed_change(
                "catalog.product_image_saved",
                "CATALOG",
                None,
                Some(json!(1)),
                None,
                None
            )
            .is_none()
        );
        assert!(
            typed_change(
                "catalog.product_image_saved",
                "CATALOG",
                Some(json!(1)),
                Some(json!(2)),
                None,
                None
            )
            .is_some()
        );
        assert!(
            typed_change(
                "catalog.product_saved",
                "OTHER",
                None,
                Some(json!(1)),
                None,
                None
            )
            .is_none()
        );
    }

    #[test]
    fn register_state_requires_boolean_and_matching_create_update_shape() {
        assert!(matches!(
            typed_change(
                "register.create",
                "register",
                None,
                Some(json!(1)),
                None,
                Some(json!(true))
            ),
            Some(AuditChange::RegisterState {
                before_active: None,
                after_active: true,
                ..
            })
        ));
        assert!(matches!(
            typed_change(
                "register.edit",
                "register",
                Some(json!(1)),
                Some(json!(2)),
                Some(json!(true)),
                Some(json!(false))
            ),
            Some(AuditChange::RegisterState {
                before_active: Some(true),
                after_active: false,
                ..
            })
        ));
        assert!(
            typed_change(
                "register.edit",
                "register",
                Some(json!(1)),
                Some(json!(2)),
                None,
                Some(json!(false))
            )
            .is_none()
        );
        assert!(
            typed_change(
                "register.create",
                "register",
                None,
                Some(json!(1)),
                None,
                Some(json!("true"))
            )
            .is_none()
        );
        assert!(
            typed_change(
                "register.create",
                "register",
                None,
                Some(json!(1)),
                None,
                Some(json!(false))
            )
            .is_none()
        );
    }
    #[test]
    fn employee_detail_only_represents_reviewed_staff_or_kitchen_lifecycle() {
        let fields = |role: &str, status: &str| (Some(role.to_owned()), Some(status.to_owned()));
        assert!(matches!(
            typed_employee_change(
                "EMPLOYEE_CREATED",
                None,
                Some(json!(1)),
                (None, None),
                fields("STAFF", "ACTIVE")
            ),
            Some(AuditChange::EmployeeState {
                before: None,
                after: EmployeeAuditState {
                    role: EmployeeRole::Staff,
                    ..
                }
            })
        ));
        assert!(
            typed_employee_change(
                "EMPLOYEE_CREATED",
                None,
                Some(json!(1)),
                (None, None),
                fields("OWNER", "ACTIVE")
            )
            .is_none()
        );
        assert!(
            typed_employee_change(
                "EMPLOYEE_CREATED",
                None,
                Some(json!(1)),
                (None, None),
                fields("STAFF", "INACTIVE")
            )
            .is_none()
        );
        assert!(
            typed_employee_change(
                "EMPLOYEE_EDITED",
                Some(json!(1)),
                Some(json!(2)),
                fields("STAFF", "ACTIVE"),
                fields("KITCHEN", "ACTIVE")
            )
            .is_none()
        );
        assert!(
            typed_employee_change(
                "EMPLOYEE_EDITED",
                Some(json!(1)),
                Some(json!(2)),
                fields("STAFF", "INACTIVE"),
                fields("KITCHEN", "INACTIVE")
            )
            .is_some()
        );
    }
}
