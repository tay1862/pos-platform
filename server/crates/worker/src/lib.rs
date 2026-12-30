//! Scoped PostgreSQL outbox delivery. The durable event stream remains the replay source.

use std::time::Duration;

use serde::Deserialize;
use sqlx::{PgPool, postgres::PgPoolOptions};
use uuid::Uuid;

pub const NOTIFICATION_CHANNEL: &str = "pos_store_notifications";

#[derive(Clone, Copy, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct StoreScope {
    pub tenant_id: Uuid,
    pub store_id: Uuid,
    pub membership_id: Uuid,
    pub user_id: Uuid,
}

impl StoreScope {
    pub fn is_valid(self) -> bool {
        [
            self.tenant_id,
            self.store_id,
            self.membership_id,
            self.user_id,
        ]
        .into_iter()
        .all(|id| !id.is_nil())
    }
}

pub struct NotificationWorker {
    pool: PgPool,
}

impl NotificationWorker {
    pub async fn connect(url: &str) -> Result<Self, sqlx::Error> {
        let pool = PgPoolOptions::new()
            .max_connections(2)
            .acquire_timeout(Duration::from_secs(3))
            .connect(url)
            .await?;
        let worker_role: bool = sqlx::query_scalar(
            "SELECT pg_has_role(current_user,'pos_worker','USAGE')
                AND NOT pg_has_role(current_user,'pos_runtime','MEMBER')
                AND NOT pg_has_role(current_user,'pos_scope_reader','MEMBER')
                AND NOT pg_has_role(current_user,'pos_migrator','MEMBER')
                AND NOT has_table_privilege(current_user,'pos.tickets','SELECT,INSERT,UPDATE,DELETE')
                AND NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = current_user
                    AND (rolsuper OR rolbypassrls OR rolcreatedb OR rolcreaterole OR rolreplication))",
        ).fetch_one(&pool).await?;
        if !worker_role {
            return Err(sqlx::Error::Protocol(
                "a restricted POS worker login is required".into(),
            ));
        }
        Ok(Self { pool })
    }

    pub async fn publish(&self, scope: StoreScope, limit: u16) -> Result<usize, sqlx::Error> {
        if !scope.is_valid() || !(1..=100).contains(&limit) {
            return Err(sqlx::Error::Protocol(
                "invalid worker store scope or batch size".into(),
            ));
        }
        let mut tx = self.pool.begin().await?;
        sqlx::query(
            "SELECT set_config('app.tenant_id',$1::uuid::text,true),
                    set_config('app.store_id',$2::uuid::text,true),
                    set_config('app.membership_id',$3::uuid::text,true),
                    set_config('app.user_id',$4::uuid::text,true)",
        )
        .bind(scope.tenant_id)
        .bind(scope.store_id)
        .bind(scope.membership_id)
        .bind(scope.user_id)
        .execute(tx.as_mut())
        .await?;
        let rows: Vec<(Uuid, Uuid, i64)> = sqlx::query_as(
            "SELECT o.id,o.event_id,e.cursor FROM pos.outbox_events o
             JOIN pos.store_event_stream e USING(tenant_id,store_id,event_id)
             WHERE (o.tenant_id,o.store_id) = ($1,$2) AND o.consumer = 'store_notifications'
               AND o.delivery_status = 'PENDING' AND o.next_attempt_at <= clock_timestamp()
             ORDER BY e.cursor LIMIT $3 FOR UPDATE OF o SKIP LOCKED",
        )
        .bind(scope.tenant_id)
        .bind(scope.store_id)
        .bind(i64::from(limit))
        .fetch_all(tx.as_mut())
        .await?;
        if rows.is_empty() {
            tx.commit().await?;
            return Ok(0);
        }
        let row_ids: Vec<_> = rows.iter().map(|(id, _, _)| *id).collect();
        let event_ids: Vec<_> = rows.iter().map(|(_, id, _)| *id).collect();
        let cursors: Vec<_> = rows.iter().map(|(_, _, cursor)| *cursor).collect();

        // PostgreSQL delivers these hints on commit, together with the outbox status update.
        sqlx::query(
            "SELECT pg_notify($1, jsonb_build_object(
                 'tenant_id',$2::uuid,'store_id',$3::uuid,'event_id',hint.event_id,'cursor',hint.cursor
             )::text) FROM unnest($4::uuid[],$5::bigint[]) AS hint(event_id,cursor)",
        ).bind(NOTIFICATION_CHANNEL).bind(scope.tenant_id).bind(scope.store_id)
            .bind(event_ids).bind(cursors).execute(tx.as_mut()).await?;
        let updated = sqlx::query(
            "UPDATE pos.outbox_events SET delivery_status = 'PUBLISHED',
                attempts = attempts + 1,published_at = clock_timestamp()
             WHERE (tenant_id,store_id) = ($1,$2) AND id = ANY($3::uuid[])",
        )
        .bind(scope.tenant_id)
        .bind(scope.store_id)
        .bind(row_ids)
        .execute(tx.as_mut())
        .await?;
        if updated.rows_affected() != rows.len() as u64 {
            return Err(sqlx::Error::Protocol("outbox update lost its scope".into()));
        }
        tx.commit().await?;
        Ok(rows.len())
    }
}
