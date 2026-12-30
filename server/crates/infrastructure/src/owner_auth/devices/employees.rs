//! Owner employee administration via the existing locked Owner-session scope.
use pos_application::{
    authentication::AuthError,
    catalog::MAX_LAK,
    employees::{
        EmployeeCreate, EmployeeEdit, EmployeeError, EmployeePage, EmployeePermission,
        EmployeePermissionsEdit, EmployeePermissionsView, EmployeeResult, EmployeeStoreAssignment,
        EmployeeStoreAssignmentEdit, EmployeeStoreAssignmentPage, EmployeeView, normalize_name,
        normalize_permissions,
    },
};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use sqlx::{Postgres, Transaction};
use uuid::Uuid;

use super::{PgOwnerAuth, Scope, unavailable};

type EmployeeRow = (Uuid, String, String, String, i64);
fn view(row: EmployeeRow) -> EmployeeView {
    EmployeeView {
        id: row.0,
        display_name: row.1,
        role: row.2,
        status: row.3,
        version: row.4,
    }
}

fn write_error(error: sqlx::Error) -> EmployeeError {
    match error.as_database_error().and_then(|e| e.code()).as_deref() {
        Some("23505") => AuthError::Conflict.into(),
        Some("42501") => AuthError::Forbidden.into(),
        Some("22023") => AuthError::InvalidRequest.into(),
        Some("55000") => EmployeeError::Ineligible,
        Some("40001") => EmployeeError::VersionConflict,
        _ => unavailable(error).into(),
    }
}

impl PgOwnerAuth {
    pub async fn list_employees(
        &self,
        access: &str,
        after: Option<Uuid>,
        limit: u16,
    ) -> EmployeeResult<EmployeePage> {
        if !(1..=100).contains(&limit) || after.is_some_and(|id| id.is_nil()) {
            return Err(AuthError::InvalidRequest.into());
        }
        let (mut tx, scope) = self.device_transaction(access, false).await?;
        let rows:Vec<EmployeeRow>=sqlx::query_as("SELECT m.id,m.display_name,m.role,m.status,m.management_version
            FROM pos.memberships m JOIN pos.store_memberships a ON (a.tenant_id,a.membership_id)=(m.tenant_id,m.id)
            WHERE (a.tenant_id,a.store_id)=($1,$2) AND m.role IN ('STAFF','KITCHEN') AND ($3::uuid IS NULL OR m.id>$3)
            ORDER BY m.id LIMIT $4")
            .bind(scope.tenant_id).bind(scope.store_id).bind(after).bind(i64::from(limit)+1).fetch_all(tx.as_mut()).await.map_err(unavailable)?;
        let more = rows.len() > usize::from(limit);
        let items: Vec<_> = rows
            .into_iter()
            .take(usize::from(limit))
            .map(view)
            .collect();
        let next_after = if more {
            items.last().map(|row| row.id)
        } else {
            None
        };
        tx.commit().await.map_err(unavailable)?;
        Ok(EmployeePage { items, next_after })
    }

    pub async fn create_employee(
        &self,
        access: &str,
        input: EmployeeCreate,
        request: Uuid,
    ) -> EmployeeResult<EmployeeView> {
        if input.id.is_nil() || input.command_id.is_nil() {
            return Err(AuthError::InvalidRequest.into());
        }
        let name = normalize_name(&input.display_name)?;
        let (mut tx, scope) = self.device_transaction(access, true).await?;
        let action = "EMPLOYEE_CREATED";
        let hash = Sha256::digest(
            serde_json::to_vec(&(input.id, &name, input.role))
                .map_err(|_| AuthError::Unavailable)?,
        );
        if let Some(prior) = replay(&mut tx, &scope, input.command_id, action, &hash).await? {
            check_scope(&mut tx, &scope).await?;
            tx.commit().await.map_err(unavailable)?;
            return Ok(prior);
        }
        sqlx::query("SELECT pos_private.create_store_employee($1,$2,$3)")
            .bind(input.id)
            .bind(&name)
            .bind(input.role.key())
            .execute(tx.as_mut())
            .await
            .map_err(write_error)?;
        let saved = EmployeeView {
            id: input.id,
            display_name: name,
            role: input.role.key().to_owned(),
            status: "ACTIVE".to_owned(),
            version: 1,
        };
        record(
            &mut tx,
            &scope,
            Change {
                target: saved.id,
                command: input.command_id,
                action,
                hash: &hash,
                request,
                before: None,
                saved: &saved,
                affected_stores: None,
            },
        )
        .await?;
        check_scope(&mut tx, &scope).await?;
        tx.commit().await.map_err(unavailable)?;
        Ok(saved)
    }

    pub async fn edit_employee(
        &self,
        access: &str,
        id: Uuid,
        mut input: EmployeeEdit,
        request: Uuid,
    ) -> EmployeeResult<EmployeeView> {
        if id.is_nil()
            || input.command_id.is_nil()
            || !(1..MAX_LAK).contains(&input.expected_version)
        {
            return Err(AuthError::InvalidRequest.into());
        }
        let name = normalize_name(&input.display_name)?;
        if let Some(ids) = input.affected_store_ids.as_mut() {
            if !(1..=100).contains(&ids.len()) || ids.iter().any(Uuid::is_nil) {
                return Err(AuthError::InvalidRequest.into());
            }
            ids.sort_unstable();
            if ids.windows(2).any(|p| p[0] == p[1]) {
                return Err(AuthError::InvalidRequest.into());
            }
        }
        let (mut tx, scope) = self.device_transaction(access, true).await?;
        let action = "EMPLOYEE_EDITED";
        let canonical = if let Some(ids) = &input.affected_store_ids {
            serde_json::to_vec(&(
                id,
                input.expected_version,
                &name,
                input.status,
                input.role,
                ids,
            ))
        } else if let Some(role) = input.role {
            serde_json::to_vec(&(id, input.expected_version, &name, input.status, role))
        } else {
            serde_json::to_vec(&(id, input.expected_version, &name, input.status))
        }
        .map_err(|_| AuthError::Unavailable)?;
        let hash = Sha256::digest(canonical);
        if let Some(prior) = replay(&mut tx, &scope, input.command_id, action, &hash).await? {
            check_scope(&mut tx, &scope).await?;
            tx.commit().await.map_err(unavailable)?;
            return Ok(prior);
        }
        let row: EmployeeRow = sqlx::query_as(
            "SELECT m.id,m.display_name,m.role,m.status,m.management_version FROM pos.memberships m
            JOIN pos.store_memberships a ON (a.tenant_id,a.membership_id)=(m.tenant_id,m.id)
            WHERE (a.tenant_id,a.store_id,m.id)=($1,$2,$3) AND m.role IN ('STAFF','KITCHEN')",
        )
        .bind(scope.tenant_id)
        .bind(scope.store_id)
        .bind(id)
        .fetch_optional(tx.as_mut())
        .await
        .map_err(unavailable)?
        .ok_or(EmployeeError::NotFound)?;
        let before = view(row);
        if before.version != input.expected_version {
            return Err(EmployeeError::VersionConflict);
        }
        let single: bool = sqlx::query_scalar("SELECT pos_private.employee_single_store($1,$2,$3)")
            .bind(scope.tenant_id)
            .bind(scope.store_id)
            .bind(id)
            .fetch_one(tx.as_mut())
            .await
            .map_err(unavailable)?;
        let role_change = input.role.filter(|role| role.key() != before.role);
        if !single && (input.affected_store_ids.is_none() || role_change.is_some()) {
            return Err(EmployeeError::MultiStore);
        }
        let effective_stores = input
            .affected_store_ids
            .clone()
            .unwrap_or_else(|| vec![scope.store_id]);
        if before.status == "REVOKED" {
            return Err(EmployeeError::Ineligible);
        }
        let saved = if let Some(role) = role_change {
            if !single || effective_stores.as_slice() != [scope.store_id] {
                return Err(EmployeeError::MultiStore);
            }
            if before.status != "INACTIVE"
                || input.status.key() != "INACTIVE"
                || before.display_name != name
            {
                return Err(EmployeeError::Ineligible);
            }
            let version: Option<i64> =
                sqlx::query_scalar("SELECT pos_private.change_store_employee_role($1,$2,$3)")
                    .bind(id)
                    .bind(input.expected_version)
                    .bind(role.key())
                    .fetch_one(tx.as_mut())
                    .await
                    .map_err(write_error)?;
            EmployeeView {
                id,
                display_name: name,
                role: role.key().to_owned(),
                status: "INACTIVE".to_owned(),
                version: version.ok_or(EmployeeError::VersionConflict)?,
            }
        } else {
            if before.display_name == name && before.status == input.status.key() {
                return Err(EmployeeError::Ineligible);
            }
            let version: Option<i64> = sqlx::query_scalar(
                "SELECT pos_private.change_scoped_employee_details($1,$2,$3,$4,$5)",
            )
            .bind(id)
            .bind(input.expected_version)
            .bind(&name)
            .bind(input.status.key())
            .bind(&effective_stores)
            .fetch_one(tx.as_mut())
            .await
            .map_err(|error| {
                if error.as_database_error().and_then(|e| e.code()).as_deref() == Some("42501") {
                    EmployeeError::MultiStore
                } else {
                    write_error(error)
                }
            })?;
            EmployeeView {
                id,
                display_name: name,
                role: before.role.clone(),
                status: input.status.key().to_owned(),
                version: version.ok_or(EmployeeError::VersionConflict)?,
            }
        };
        if saved.version != before.version + 1 {
            return Err(AuthError::Unavailable.into());
        }
        record(
            &mut tx,
            &scope,
            Change {
                target: saved.id,
                command: input.command_id,
                action,
                hash: &hash,
                request,
                before: Some(&before),
                saved: &saved,
                affected_stores: Some(&effective_stores),
            },
        )
        .await?;
        check_scope(&mut tx, &scope).await?;
        tx.commit().await.map_err(unavailable)?;
        Ok(saved)
    }
}

async fn check_scope(tx: &mut Transaction<'_, Postgres>, scope: &Scope) -> EmployeeResult<()> {
    let current: bool = sqlx::query_scalar(
        "SELECT EXISTS (SELECT 1 FROM pos_private.owner_device_request_scope()
        WHERE (tenant_id,store_id,membership_id)=($1,$2,$3) AND recent_mfa)",
    )
    .bind(scope.tenant_id)
    .bind(scope.store_id)
    .bind(scope.membership_id)
    .fetch_one(tx.as_mut())
    .await
    .map_err(unavailable)?;
    if !current {
        return Err(AuthError::ReauthenticationRequired.into());
    }
    Ok(())
}

async fn replay<T: serde::de::DeserializeOwned>(
    tx: &mut Transaction<'_, Postgres>,
    scope: &Scope,
    command: Uuid,
    action: &str,
    hash: &[u8],
) -> EmployeeResult<Option<T>> {
    sqlx::query("SELECT pg_advisory_xact_lock(hashtextextended($1::uuid::text || ':' || $2::uuid::text,2026122901))")
        .bind(scope.tenant_id).bind(command).execute(tx.as_mut()).await.map_err(unavailable)?;
    let prior: Option<(String, Vec<u8>, Value)> = sqlx::query_as(
        "SELECT action,request_hash,result FROM pos.processed_commands WHERE
        (tenant_id,store_id,actor_id,command_id)=($1,$2,$3,$4)",
    )
    .bind(scope.tenant_id)
    .bind(scope.store_id)
    .bind(scope.membership_id)
    .bind(command)
    .fetch_optional(tx.as_mut())
    .await
    .map_err(unavailable)?;
    let Some((old_action, old_hash, result)) = prior else {
        return Ok(None);
    };
    if old_action != action || old_hash != hash {
        return Err(AuthError::Conflict.into());
    }
    Ok(Some(
        serde_json::from_value(result).map_err(|_| AuthError::Unavailable)?,
    ))
}

struct Change<'a, T> {
    target: Uuid,
    command: Uuid,
    action: &'a str,
    hash: &'a [u8],
    request: Uuid,
    before: Option<&'a T>,
    saved: &'a T,
    affected_stores: Option<&'a [Uuid]>,
}

async fn record<T: serde::Serialize>(
    tx: &mut Transaction<'_, Postgres>,
    scope: &Scope,
    c: Change<'_, T>,
) -> EmployeeResult<()> {
    let audit_value = |value: &T| {
        let mut data = json!(value);
        if let Some(stores) = c.affected_stores
            && let Some(object) = data.as_object_mut()
        {
            object.insert("affected_store_ids".to_owned(), json!(stores));
        }
        data
    };
    sqlx::query("INSERT INTO pos.audit_events (tenant_id,id,store_id,actor_id,action,target_type,target_id,request_id,before_redacted,after_redacted)
        VALUES ($1,gen_random_uuid(),$2,$3,$4,'EMPLOYEE',$5,$6,$7,$8)")
        .bind(scope.tenant_id).bind(scope.store_id).bind(scope.membership_id).bind(c.action).bind(c.target).bind(c.request)
        .bind(c.before.map(audit_value)).bind(audit_value(c.saved)).execute(tx.as_mut()).await.map_err(unavailable)?;
    let count=sqlx::query("INSERT INTO pos.processed_commands (tenant_id,store_id,actor_id,command_id,action,request_hash,result)
        VALUES ($1,$2,$3,$4,$5,$6,$7) ON CONFLICT (tenant_id,command_id) DO NOTHING")
        .bind(scope.tenant_id).bind(scope.store_id).bind(scope.membership_id).bind(c.command).bind(c.action).bind(c.hash).bind(json!(c.saved))
        .execute(tx.as_mut()).await.map_err(unavailable)?.rows_affected();
    if count != 1 {
        return Err(AuthError::Conflict.into());
    }
    Ok(())
}

impl PgOwnerAuth {
    pub async fn employee_permissions(
        &self,
        access: &str,
        id: Uuid,
    ) -> EmployeeResult<EmployeePermissionsView> {
        if id.is_nil() {
            return Err(AuthError::InvalidRequest.into());
        }
        let (mut tx, scope) = self.device_transaction(access, false).await?;
        let result = permissions_view(&mut tx, &scope, id).await?;
        tx.commit().await.map_err(unavailable)?;
        Ok(result)
    }

    pub async fn edit_employee_permissions(
        &self,
        access: &str,
        id: Uuid,
        input: EmployeePermissionsEdit,
        request: Uuid,
    ) -> EmployeeResult<EmployeePermissionsView> {
        if id.is_nil()
            || input.command_id.is_nil()
            || !(1..MAX_LAK).contains(&input.expected_permission_epoch)
        {
            return Err(AuthError::InvalidRequest.into());
        }
        let overrides = normalize_permissions(input.overrides)?;
        let (mut tx, scope) = self.device_transaction(access, true).await?;
        let action = "EMPLOYEE_PERMISSIONS_UPDATED";
        let hash = Sha256::digest(
            serde_json::to_vec(&(id, input.expected_permission_epoch, &overrides))
                .map_err(|_| AuthError::Unavailable)?,
        );
        if let Some(prior) = replay(&mut tx, &scope, input.command_id, action, &hash).await? {
            check_scope(&mut tx, &scope).await?;
            tx.commit().await.map_err(unavailable)?;
            return Ok(prior);
        }
        // Serialize all changes to the membership's authority; a later command must
        // use the actual new epoch, including changes made by other services.
        let before = permissions_view(&mut tx, &scope, id).await?;
        let epoch: Option<i64> =
            sqlx::query_scalar("SELECT pos_private.lock_owner_staff_permission_target($1)")
                .bind(id)
                .fetch_one(tx.as_mut())
                .await
                .map_err(write_error)?;
        let epoch = epoch.ok_or(EmployeeError::Ineligible)?;
        if epoch != input.expected_permission_epoch || before.permission_epoch != epoch {
            return Err(EmployeeError::VersionConflict);
        }
        if before.overrides != overrides {
            sqlx::query(
                "DELETE FROM pos.employee_permissions
                WHERE (tenant_id,store_id,membership_id)=($1,$2,$3)",
            )
            .bind(scope.tenant_id)
            .bind(scope.store_id)
            .bind(id)
            .execute(tx.as_mut())
            .await
            .map_err(write_error)?;
            for row in &overrides {
                sqlx::query(
                    "INSERT INTO pos.employee_permissions
                    (tenant_id,id,membership_id,store_id,permission_key,allowed,amount_limit)
                    VALUES ($1,gen_random_uuid(),$2,$3,$4,$5,$6)",
                )
                .bind(scope.tenant_id)
                .bind(id)
                .bind(scope.store_id)
                .bind(&row.permission_key)
                .bind(row.allowed)
                .bind(row.amount_limit_lak)
                .execute(tx.as_mut())
                .await
                .map_err(write_error)?;
            }
        }
        let saved = permissions_view(&mut tx, &scope, id).await?;
        if saved.overrides != overrides {
            return Err(AuthError::Unavailable.into());
        }
        record(
            &mut tx,
            &scope,
            Change {
                target: id,
                command: input.command_id,
                action,
                hash: &hash,
                request,
                before: Some(&before),
                saved: &saved,
                affected_stores: None,
            },
        )
        .await?;
        check_scope(&mut tx, &scope).await?;
        tx.commit().await.map_err(unavailable)?;
        Ok(saved)
    }
}

async fn permissions_view(
    tx: &mut Transaction<'_, Postgres>,
    scope: &Scope,
    id: Uuid,
) -> EmployeeResult<EmployeePermissionsView> {
    // The epoch and overrides come from one MVCC snapshot, not two
    // READ COMMITTED statements that could observe different authority states.
    type PermissionRow = (i64, Option<Uuid>, Option<String>, Option<bool>, Option<i64>);
    let rows: Vec<PermissionRow> = sqlx::query_as(
        "SELECT m.auth_version,p.store_id,p.permission_key,p.allowed,p.amount_limit
        FROM pos.memberships m
        JOIN pos.store_memberships a ON (a.tenant_id,a.membership_id)=(m.tenant_id,m.id)
        LEFT JOIN pos.employee_permissions p
          ON (p.tenant_id,p.membership_id)=(m.tenant_id,m.id)
          AND (p.store_id=a.store_id OR p.store_id IS NULL)
        WHERE (a.tenant_id,a.store_id,m.id)=($1,$2,$3) AND a.active AND m.role='STAFF'
        ORDER BY p.permission_key",
    )
    .bind(scope.tenant_id)
    .bind(scope.store_id)
    .bind(id)
    .fetch_all(tx.as_mut())
    .await
    .map_err(unavailable)?;
    let epoch = rows.first().ok_or(EmployeeError::NotFound)?.0;
    let (mut overrides, mut inherited) = (Vec::new(), Vec::new());
    for (_, store, key, allowed, cap) in rows {
        let Some(key) = key else { continue };
        let row = EmployeePermission {
            permission_key: key,
            allowed: allowed.ok_or(AuthError::Unavailable)?,
            amount_limit_lak: cap,
        };
        if store.is_some() {
            overrides.push(row);
        } else {
            inherited.push(row);
        }
    }
    Ok(EmployeePermissionsView {
        id,
        permission_epoch: epoch,
        overrides,
        inherited,
    })
}

impl PgOwnerAuth {
    pub async fn employee_store_assignments(
        &self,
        access: &str,
        id: Uuid,
        after: Option<Uuid>,
        limit: u16,
    ) -> EmployeeResult<EmployeeStoreAssignmentPage> {
        if id.is_nil() || after.is_some_and(|v| v.is_nil()) || !(1..=100).contains(&limit) {
            return Err(AuthError::InvalidRequest.into());
        }
        let (mut tx, _) = self.device_transaction(access, false).await?;
        let rows: Vec<(Uuid, String, bool, i64)> = sqlx::query_as(
            "SELECT store_id,store_name,active,version
            FROM pos_private.list_employee_assignments($1)
            WHERE ($2::uuid IS NULL OR store_id>$2) ORDER BY store_id LIMIT $3",
        )
        .bind(id)
        .bind(after)
        .bind(i64::from(limit) + 1)
        .fetch_all(tx.as_mut())
        .await
        .map_err(unavailable)?;
        if rows.is_empty() && after.is_none() {
            return Err(EmployeeError::NotFound);
        }
        let more = rows.len() > usize::from(limit);
        let items: Vec<_> = rows
            .into_iter()
            .take(usize::from(limit))
            .map(assignment_view)
            .collect();
        let next_after = if more {
            items.last().map(|row| row.store_id)
        } else {
            None
        };
        tx.commit().await.map_err(unavailable)?;
        Ok(EmployeeStoreAssignmentPage { items, next_after })
    }

    pub async fn edit_employee_store_assignment(
        &self,
        access: &str,
        id: Uuid,
        store: Uuid,
        input: EmployeeStoreAssignmentEdit,
        request: Uuid,
    ) -> EmployeeResult<EmployeeStoreAssignment> {
        if id.is_nil()
            || store.is_nil()
            || input.command_id.is_nil()
            || !(0..MAX_LAK).contains(&input.expected_version)
        {
            return Err(AuthError::InvalidRequest.into());
        }
        let (mut tx, scope) = self.device_transaction(access, true).await?;
        let action = "EMPLOYEE_STORE_ASSIGNMENT_UPDATED";
        let hash = Sha256::digest(
            serde_json::to_vec(&(id, store, input.expected_version, input.active))
                .map_err(|_| AuthError::Unavailable)?,
        );
        if let Some(prior) = replay(&mut tx, &scope, input.command_id, action, &hash).await? {
            // A stored command result is not authority to read an assignment.
            // Recheck current visibility without repeating the mutation.
            store_assignment(&mut tx, id, store).await?;
            check_scope(&mut tx, &scope).await?;
            tx.commit().await.map_err(unavailable)?;
            return Ok(prior);
        }
        let before = store_assignment(&mut tx, id, store).await?;
        if before.version != input.expected_version {
            return Err(EmployeeError::VersionConflict);
        }
        let version: Option<i64> =
            sqlx::query_scalar("SELECT pos_private.change_employee_assignment($1,$2,$3,$4)")
                .bind(id)
                .bind(store)
                .bind(input.expected_version)
                .bind(input.active)
                .fetch_one(tx.as_mut())
                .await
                .map_err(|error| {
                    if error.as_database_error().and_then(|e| e.code()).as_deref() == Some("55000")
                    {
                        EmployeeError::AssignmentBlocked
                    } else {
                        write_error(error)
                    }
                })?;
        let actual = version.ok_or(EmployeeError::VersionConflict)?;
        let saved = store_assignment(&mut tx, id, store).await?;
        if saved.version != actual || saved.active != input.active {
            return Err(AuthError::Unavailable.into());
        }
        record(
            &mut tx,
            &scope,
            Change {
                target: id,
                command: input.command_id,
                action,
                hash: &hash,
                request,
                before: Some(&before),
                saved: &saved,
                affected_stores: None,
            },
        )
        .await?;
        check_scope(&mut tx, &scope).await?;
        tx.commit().await.map_err(unavailable)?;
        Ok(saved)
    }
}

fn assignment_view(
    (store_id, store_name, active, version): (Uuid, String, bool, i64),
) -> EmployeeStoreAssignment {
    EmployeeStoreAssignment {
        store_id,
        store_name,
        active,
        version,
    }
}
async fn store_assignment(
    tx: &mut Transaction<'_, Postgres>,
    id: Uuid,
    store: Uuid,
) -> EmployeeResult<EmployeeStoreAssignment> {
    let row: Option<(Uuid, String, bool, i64)> = sqlx::query_as(
        "SELECT store_id,store_name,active,version
        FROM pos_private.list_employee_assignments($1) WHERE store_id=$2",
    )
    .bind(id)
    .bind(store)
    .fetch_optional(tx.as_mut())
    .await
    .map_err(unavailable)?;
    row.map(assignment_view).ok_or(EmployeeError::NotFound)
}
