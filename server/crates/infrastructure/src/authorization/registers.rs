//! MGT-03 register self-service. Scope and ownership come from authenticated server identity.
use pos_application::{
    authentication::AuthError,
    authorization::{Capability, Decision, Role},
    catalog::MAX_LAK,
    registers::{
        DeviceRegisterEdit, DeviceRegisterView, RegisterCreate, RegisterEdit, RegisterError,
        RegisterPage, RegisterResult, RegisterView, normalize_name,
    },
};
use serde::de::DeserializeOwned;
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use uuid::Uuid;

use super::{StoreAuthorization, Target, unavailable};

type Row = (Uuid, String, Uuid, bool, i64);

fn view(row: Row) -> RegisterView {
    RegisterView {
        id: row.0,
        name: row.1,
        receipt_series_id: row.2,
        active: row.3,
        version: row.4,
    }
}

fn write_error(error: sqlx::Error) -> RegisterError {
    if error.as_database_error().and_then(|e| e.code()).as_deref() == Some("23505") {
        AuthError::Conflict.into()
    } else {
        unavailable(error).into()
    }
}

impl StoreAuthorization<'_> {
    async fn require_register_owner(&mut self, mutation: bool) -> RegisterResult<()> {
        if self.actor.role != Role::Owner
            || self
                .check(Capability::SettingsManage, Target::Store, None)
                .await?
                != Decision::Allowed
        {
            return Err(AuthError::Forbidden.into());
        }
        if mutation {
            self.require_recent_owner_for_ticket().await?;
        }
        Ok(())
    }

    pub async fn list_registers(
        &mut self,
        after: Option<Uuid>,
        limit: u16,
    ) -> RegisterResult<RegisterPage> {
        self.require_register_owner(false).await?;
        if !(1..=100).contains(&limit) || after.is_some_and(|id| id.is_nil()) {
            return Err(AuthError::InvalidRequest.into());
        }
        let rows: Vec<Row> = sqlx::query_as(
            "SELECT id,name,receipt_series_id,active,version FROM pos.registers
            WHERE (tenant_id,store_id)=($1,$2) AND ($3::uuid IS NULL OR id>$3)
            ORDER BY id LIMIT $4",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(after)
        .bind(i64::from(limit) + 1)
        .fetch_all(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        let has_more = rows.len() > usize::from(limit);
        let items: Vec<_> = rows
            .into_iter()
            .take(usize::from(limit))
            .map(view)
            .collect();
        let next_after = if has_more {
            items.last().map(|v| v.id)
        } else {
            None
        };
        Ok(RegisterPage { items, next_after })
    }

    async fn register_replay<T: DeserializeOwned>(
        &mut self,
        command: Uuid,
        action: &str,
        hash: &[u8],
    ) -> RegisterResult<Option<T>> {
        // Share the tenant-wide command lock namespace with ticket commands.
        sqlx::query("SELECT pg_advisory_xact_lock(hashtextextended($1::uuid::text || ':' || $2::uuid::text,2026122901))")
            .bind(self.actor.tenant_id).bind(command).execute(self.tx.as_mut()).await.map_err(unavailable)?;
        let prior: Option<(Uuid, Uuid, String, Vec<u8>, Value)> = sqlx::query_as(
            "SELECT store_id,actor_id,action,request_hash,result
            FROM pos.processed_commands WHERE (tenant_id,command_id)=($1,$2)",
        )
        .bind(self.actor.tenant_id)
        .bind(command)
        .fetch_optional(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        let Some((store, actor, prior_action, prior_hash, result)) = prior else {
            return Ok(None);
        };
        if store != self.actor.store_id
            || actor != self.actor.membership_id
            || prior_action != action
            || prior_hash != hash
        {
            return Err(AuthError::Conflict.into());
        }
        Ok(Some(
            serde_json::from_value(result).map_err(|_| AuthError::Unavailable)?,
        ))
    }

    pub async fn create_register(
        &mut self,
        input: RegisterCreate,
        request: Uuid,
    ) -> RegisterResult<RegisterView> {
        self.require_register_owner(true).await?;
        if input.id.is_nil() || input.command_id.is_nil() {
            return Err(AuthError::InvalidRequest.into());
        }
        let name = normalize_name(&input.name)?;
        let action = "register.create";
        let hash = Sha256::digest(
            serde_json::to_vec(&(input.id, &name)).map_err(|_| AuthError::Unavailable)?,
        );
        if let Some(prior) = self
            .register_replay(input.command_id, action, &hash)
            .await?
        {
            self.require_register_owner(true).await?;
            return Ok(prior);
        }
        let series = Uuid::new_v4();
        // A register starts its own logical receipt series, not a promise of statutory numbering.
        sqlx::query("INSERT INTO pos.receipt_series (tenant_id,store_id,id,document_type) VALUES ($1,$2,$3,'RECEIPT')")
            .bind(self.actor.tenant_id).bind(self.actor.store_id).bind(series).execute(self.tx.as_mut()).await.map_err(write_error)?;
        let row: Row = sqlx::query_as(
            "INSERT INTO pos.registers (tenant_id,store_id,id,name,receipt_series_id)
            VALUES ($1,$2,$3,$4,$5) RETURNING id,name,receipt_series_id,active,version",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(input.id)
        .bind(name)
        .bind(series)
        .fetch_one(self.tx.as_mut())
        .await
        .map_err(write_error)?;
        let saved = view(row);
        self.finish_register(input.command_id, action, &hash, request, None, &saved)
            .await?;
        self.require_register_owner(true).await?;
        Ok(saved)
    }

    pub async fn edit_register(
        &mut self,
        id: Uuid,
        input: RegisterEdit,
        request: Uuid,
    ) -> RegisterResult<RegisterView> {
        self.require_register_owner(true).await?;
        if id.is_nil() || input.command_id.is_nil() || input.expected_version < 1 {
            return Err(AuthError::InvalidRequest.into());
        }
        let name = normalize_name(&input.name)?;
        let action = "register.edit";
        let hash = Sha256::digest(
            serde_json::to_vec(&(id, input.expected_version, &name, input.active))
                .map_err(|_| AuthError::Unavailable)?,
        );
        if let Some(prior) = self
            .register_replay(input.command_id, action, &hash)
            .await?
        {
            self.require_register_owner(true).await?;
            return Ok(prior);
        }
        let row: Row = sqlx::query_as(
            "SELECT id,name,receipt_series_id,active,version FROM pos.registers
            WHERE (tenant_id,store_id,id)=($1,$2,$3) FOR UPDATE",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(id)
        .fetch_optional(self.tx.as_mut())
        .await
        .map_err(unavailable)?
        .ok_or(RegisterError::NotFound)?;
        let before = view(row);
        if before.version != input.expected_version {
            return Err(RegisterError::VersionConflict);
        }
        let version = before
            .version
            .checked_add(1)
            .filter(|v| *v <= MAX_LAK)
            .ok_or(AuthError::InvalidRequest)?;
        if !input.active && before.active {
            // Shift creation must acquire the same register row lock before opening.
            let open: bool = sqlx::query_scalar(
                "SELECT EXISTS (SELECT 1 FROM pos.shifts
                WHERE (tenant_id,store_id,register_id)=($1,$2,$3) AND closed_at IS NULL)",
            )
            .bind(self.actor.tenant_id)
            .bind(self.actor.store_id)
            .bind(id)
            .fetch_one(self.tx.as_mut())
            .await
            .map_err(unavailable)?;
            if open {
                return Err(RegisterError::ActiveShift);
            }
        }
        let row:Row=sqlx::query_as("UPDATE pos.registers SET name=$4,active=$5,version=$6
            WHERE (tenant_id,store_id,id)=($1,$2,$3) RETURNING id,name,receipt_series_id,active,version")
            .bind(self.actor.tenant_id).bind(self.actor.store_id).bind(id).bind(name).bind(input.active).bind(version)
            .fetch_one(self.tx.as_mut()).await.map_err(write_error)?;
        let saved = view(row);
        self.finish_register(
            input.command_id,
            action,
            &hash,
            request,
            Some(&before),
            &saved,
        )
        .await?;
        self.require_register_owner(true).await?;
        Ok(saved)
    }

    pub async fn bind_device_register(
        &mut self,
        id: Uuid,
        input: DeviceRegisterEdit,
        request: Uuid,
    ) -> RegisterResult<DeviceRegisterView> {
        self.require_register_owner(true).await?;
        if id.is_nil()
            || input.command_id.is_nil()
            || input.expected_version < 1
            || input.register_id.is_some_and(|r| r.is_nil())
        {
            return Err(AuthError::InvalidRequest.into());
        }
        let action = "device.register_assign";
        let hash = Sha256::digest(
            serde_json::to_vec(&(id, input.expected_version, input.register_id))
                .map_err(|_| AuthError::Unavailable)?,
        );
        if let Some(prior) = self
            .register_replay::<DeviceRegisterView>(input.command_id, action, &hash)
            .await?
        {
            self.require_register_owner(true).await?;
            return Ok(prior);
        }
        let row:Option<(Uuid,Option<Uuid>,i64)>=sqlx::query_as("SELECT d.membership_id,d.register_id,d.register_binding_version
            FROM pos.devices d JOIN pos.memberships m ON (m.tenant_id,m.id)=(d.tenant_id,d.membership_id)
            WHERE (d.tenant_id,d.store_id,d.id)=($1,$2,$3) AND d.status='ACTIVE'
                AND m.role='STAFF' AND m.status='ACTIVE' FOR UPDATE OF d")
            .bind(self.actor.tenant_id).bind(self.actor.store_id).bind(id).fetch_optional(self.tx.as_mut()).await.map_err(unavailable)?;
        let (member, old, version) = row.ok_or(RegisterError::NotFound)?;
        if version != input.expected_version {
            return Err(RegisterError::VersionConflict);
        }
        if old == input.register_id || version >= MAX_LAK {
            return Err(RegisterError::InvalidBinding);
        }
        if let Some(register) = input.register_id {
            let active:Option<Uuid>=sqlx::query_scalar("SELECT id FROM pos.registers WHERE (tenant_id,store_id,id)=($1,$2,$3) AND active FOR SHARE")
                .bind(self.actor.tenant_id).bind(self.actor.store_id).bind(register).fetch_optional(self.tx.as_mut()).await.map_err(unavailable)?;
            if active.is_none() {
                return Err(RegisterError::NotFound);
            }
        }
        let unresolved:bool=sqlx::query_scalar("SELECT EXISTS (SELECT 1 FROM pos.checkout_sessions
            WHERE (tenant_id,store_id,actor_id)=($1,$2,$3) AND (status IN ('ACTIVE','REVIEW') OR funds_review))")
            .bind(self.actor.tenant_id).bind(self.actor.store_id).bind(member).fetch_one(self.tx.as_mut()).await.map_err(unavailable)?;
        if unresolved {
            return Err(RegisterError::UnresolvedCheckout);
        }
        let (register_id,version):(Option<Uuid>,i64)=sqlx::query_as("UPDATE pos.devices SET register_id=$4
            WHERE (tenant_id,store_id,id)=($1,$2,$3) RETURNING register_id,register_binding_version")
            .bind(self.actor.tenant_id).bind(self.actor.store_id).bind(id).bind(input.register_id).fetch_one(self.tx.as_mut()).await.map_err(write_error)?;
        if version != input.expected_version + 1 {
            return Err(AuthError::Unavailable.into());
        }
        let saved = DeviceRegisterView {
            device_id: id,
            register_id,
            version,
        };
        let before = json!({"device_id":id,"register_id":old,"version":input.expected_version});
        self.finish_setting(SettingChange {
            command: input.command_id,
            action,
            hash: &hash,
            request,
            target_type: "device",
            target_id: id,
            version,
            before: Some(before),
            after: json!(saved),
            event_type: "device.register_changed",
            payload: json!(saved),
        })
        .await?;
        self.require_register_owner(true).await?;
        Ok(saved)
    }

    async fn finish_register(
        &mut self,
        command: Uuid,
        action: &str,
        hash: &[u8],
        request: Uuid,
        before: Option<&RegisterView>,
        saved: &RegisterView,
    ) -> RegisterResult<()> {
        self.finish_setting(SettingChange {
            command,
            action,
            hash,
            request,
            target_type: "register",
            target_id: saved.id,
            version: saved.version,
            before: before.map(|v| json!(v)),
            after: json!(saved),
            event_type: "register.updated",
            payload: json!({"register_id":saved.id,"active":saved.active,"version":saved.version}),
        })
        .await
    }

    async fn finish_setting(&mut self, change: SettingChange<'_>) -> RegisterResult<()> {
        let tenant = self.actor.tenant_id;
        let store = self.actor.store_id;
        sqlx::query("INSERT INTO pos.audit_events
            (tenant_id,store_id,id,actor_id,action,target_type,target_id,request_id,before_redacted,after_redacted)
            VALUES ($1,$2,gen_random_uuid(),$3,$4,$5,$6,$7,$8,$9)")
            .bind(tenant).bind(store).bind(self.actor.membership_id).bind(change.action).bind(change.target_type).bind(change.target_id).bind(change.request)
            .bind(change.before).bind(&change.after).execute(self.tx.as_mut()).await.map_err(unavailable)?;
        let cursor:i64=sqlx::query_scalar("INSERT INTO pos.store_stream_counters AS counter (tenant_id,store_id,last_cursor)
            VALUES ($1,$2,1) ON CONFLICT (tenant_id,store_id) DO UPDATE SET last_cursor=counter.last_cursor+1 RETURNING last_cursor")
            .bind(tenant).bind(store).fetch_one(self.tx.as_mut()).await.map_err(unavailable)?;
        let event = Uuid::new_v4();
        sqlx::query("INSERT INTO pos.store_event_stream (tenant_id,store_id,cursor,event_id,event_type,aggregate_id,aggregate_version,schema_version,audience,payload,committed_at)
            VALUES ($1,$2,$3,$4,$5,$6,$7,1,$8,$9,clock_timestamp())")
            .bind(tenant).bind(store).bind(cursor).bind(event).bind(change.event_type).bind(change.target_id).bind(change.version)
            .bind(json!({"roles":["OWNER"],"capability":"settings.manage"}))
            .bind(change.payload)
            .execute(self.tx.as_mut()).await.map_err(unavailable)?;
        sqlx::query(
            "INSERT INTO pos.outbox_events (tenant_id,store_id,id,event_id,consumer)
            VALUES ($1,$2,gen_random_uuid(),$3,'store_notifications')",
        )
        .bind(tenant)
        .bind(store)
        .bind(event)
        .execute(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        let inserted=sqlx::query("INSERT INTO pos.processed_commands (tenant_id,store_id,actor_id,command_id,action,request_hash,result)
            VALUES ($1,$2,$3,$4,$5,$6,$7) ON CONFLICT (tenant_id,command_id) DO NOTHING")
            .bind(tenant).bind(store).bind(self.actor.membership_id).bind(change.command).bind(change.action).bind(change.hash).bind(change.after)
            .execute(self.tx.as_mut()).await.map_err(unavailable)?.rows_affected();
        if inserted != 1 {
            return Err(AuthError::Conflict.into());
        }
        Ok(())
    }
}

struct SettingChange<'a> {
    command: Uuid,
    action: &'a str,
    hash: &'a [u8],
    request: Uuid,
    target_type: &'a str,
    target_id: Uuid,
    version: i64,
    before: Option<Value>,
    after: Value,
    event_type: &'a str,
    payload: Value,
}
