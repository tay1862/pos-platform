//! Scoped read-only audit metadata. Raw stored detail is deliberately not
//! projected until each writer's redaction contract has been reviewed.
use pos_application::{
    authentication::{AuthError, Result},
    authorization::{Capability, Decision, Role},
};
use serde::Serialize;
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
        if items.iter().any(|item| {
            item.action.is_empty()
                || item.target_type.is_empty()
                || item.action.chars().any(char::is_control)
                || item.target_type.chars().any(char::is_control)
        }) {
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
}
