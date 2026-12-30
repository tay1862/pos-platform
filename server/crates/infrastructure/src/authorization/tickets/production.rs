//! Store-scoped kitchen jobs and their committed event stream.

use std::collections::BTreeSet;

use pos_application::{
    authentication::AuthError,
    authorization::{Capability, Decision, Role},
    catalog::CatalogError,
    tickets::{
        TicketError, TicketResult,
        production::{JobAction, JobVersion, normalize_job_selection},
        short_id,
    },
};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use uuid::Uuid;

use super::{StoreAuthorization, Target, request_hash, unavailable};

pub mod stations;

#[derive(Serialize)]
pub(super) struct StreamEvent {
    event_type: &'static str,
    aggregate_id: Uuid,
    aggregate_version: i64,
    audience: Value,
    payload: Value,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
pub struct ChangedJob {
    pub job_id: Uuid,
    pub order_unit_id: Uuid,
    pub station_id: Uuid,
    pub status: String,
    pub version: i64,
}

impl ChangedJob {
    fn stream_event(&self, event_type: &'static str, ticket_id: Uuid) -> StreamEvent {
        StreamEvent {
            event_type,
            aggregate_id: self.job_id,
            aggregate_version: self.version,
            audience: station_audience(self.station_id),
            payload: json!({
                "job_id": self.job_id,
                "order_unit_id": self.order_unit_id,
                "ticket_id": ticket_id,
                "station_id": self.station_id,
                "status": self.status,
            }),
        }
    }
}

#[derive(Deserialize, Serialize)]
pub struct TransitionReceipt {
    pub jobs: Vec<ChangedJob>,
}

#[derive(Serialize)]
pub struct JobPage {
    pub jobs: Vec<Value>,
    pub next: Option<Uuid>,
}

type JobRow = (Uuid, Uuid, Uuid, String, i64, Uuid);

fn changed_job(row: JobRow) -> (ChangedJob, Uuid) {
    let (job_id, order_unit_id, station_id, status, version, ticket_id) = row;
    (
        ChangedJob {
            job_id,
            order_unit_id,
            station_id,
            status,
            version,
        },
        ticket_id,
    )
}

fn station_audience(station_id: Uuid) -> Value {
    json!({
        "roles": ["OWNER", "STAFF", "KITCHEN"],
        "station_id": station_id,
        "staff_capability": "ticket.read_all",
        "kitchen_capability": "production.read",
    })
}

impl StoreAuthorization<'_> {
    pub(super) async fn enqueue_round_jobs(
        &mut self,
        round_id: Uuid,
    ) -> TicketResult<Vec<StreamEvent>> {
        let stations: Vec<Uuid> = sqlx::query_scalar(
            "SELECT DISTINCT station_id FROM pos.order_lines
             WHERE (tenant_id,store_id,round_id) = ($1,$2,$3) AND station_id IS NOT NULL",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(round_id)
        .fetch_all(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        if stations.is_empty() {
            return Ok(Vec::new());
        }
        if self.lock_active_stations(&stations).await? != stations.len() {
            return Err(CatalogError::RouteChanged.into());
        }

        let rows: Vec<JobRow> = sqlx::query_as(
            "WITH created AS (
                 INSERT INTO pos.production_jobs
                     (tenant_id,store_id,id,order_unit_id,station_id,target_seconds,queued_at)
                 SELECT $1,$2,gen_random_uuid(),u.id,s.id,s.target_seconds,clock_timestamp()
                 FROM pos.order_lines l
                 JOIN pos.order_units u ON (u.tenant_id,u.store_id,u.order_line_id) = (l.tenant_id,l.store_id,l.id)
                 JOIN pos.stations s ON (s.tenant_id,s.store_id,s.id) = (l.tenant_id,l.store_id,l.station_id)
                 WHERE (l.tenant_id,l.store_id,l.round_id) = ($1,$2,$3)
                 RETURNING id,order_unit_id,station_id,status,version
             ), recorded AS (
                 INSERT INTO pos.production_events (tenant_id,store_id,id,job_id,to_status,actor_id)
                 SELECT $1,$2,gen_random_uuid(),id,status,$4 FROM created
             )
             SELECT c.id,c.order_unit_id,c.station_id,c.status,c.version,u.current_ticket_id
             FROM created c JOIN pos.order_units u ON (u.tenant_id,u.store_id,u.id) = ($1,$2,c.order_unit_id)
             ORDER BY c.id",
        )
        .bind(self.actor.tenant_id).bind(self.actor.store_id).bind(round_id)
        .bind(self.actor.membership_id)
        .fetch_all(self.tx.as_mut()).await.map_err(unavailable)?;
        Ok(rows
            .into_iter()
            .map(changed_job)
            .map(|(job, ticket)| job.stream_event("production.created", ticket))
            .collect())
    }

    pub async fn station_job_page(
        &mut self,
        station_id: Uuid,
        after: Option<Uuid>,
        include_completed: bool,
        limit: u16,
    ) -> TicketResult<JobPage> {
        if station_id.is_nil() || after.is_some_and(|id| id.is_nil()) || !(1..=100).contains(&limit)
        {
            return Err(AuthError::InvalidRequest.into());
        }
        self.require_production(Capability::ProductionRead, Target::Station(station_id))
            .await?;
        if !self.station_exists(station_id).await? {
            return Err(TicketError::NotFound);
        }
        let cursor_time = if let Some(id) = after {
            let stamp: Option<String> = sqlx::query_scalar(
                "SELECT queued_at::text FROM pos.production_jobs
                 WHERE (tenant_id,store_id,station_id,id) = ($1,$2,$3,$4)",
            )
            .bind(self.actor.tenant_id)
            .bind(self.actor.store_id)
            .bind(station_id)
            .bind(id)
            .fetch_optional(self.tx.as_mut())
            .await
            .map_err(unavailable)?;
            Some(stamp.ok_or(AuthError::InvalidRequest)?)
        } else {
            None
        };
        let mut rows: Vec<(Uuid, Uuid, Value)> =
            sqlx::query_as(include_str!("production_inbox.sql"))
                .bind(self.actor.tenant_id)
                .bind(self.actor.store_id)
                .bind(station_id)
                .bind(include_completed)
                .bind(cursor_time)
                .bind(after)
                .bind(i64::from(limit) + 1)
                .fetch_all(self.tx.as_mut())
                .await
                .map_err(unavailable)?;
        let next = if rows.len() > usize::from(limit) {
            rows.pop();
            rows.last().map(|(job, _, _)| *job)
        } else {
            None
        };
        let jobs = rows
            .into_iter()
            .map(|(_, ticket, mut job)| {
                job["short_id"] = json!(short_id(ticket));
                job
            })
            .collect();
        Ok(JobPage { jobs, next })
    }

    pub async fn transition_jobs(
        &mut self,
        command_id: Uuid,
        action: JobAction,
        mut jobs: Vec<JobVersion>,
        reason: Option<&str>,
        request_id: Uuid,
    ) -> TicketResult<TransitionReceipt> {
        if command_id.is_nil() {
            return Err(AuthError::InvalidRequest.into());
        }
        normalize_job_selection(&mut jobs)?;
        let reason = action.validate_reason(reason)?;
        let (from, to, capability) = action.transition();
        if self.actor.role != Role::Kitchen {
            self.require_production(capability, Target::Store).await?;
        }
        let hash = request_hash(&(action, &jobs, &reason))?;
        let action_name = action.event_type();
        if let Some(receipt) = self
            .lock_and_replay::<TransitionReceipt>(command_id, action_name, &hash)
            .await?
        {
            let stations = receipt.jobs.iter().map(|job| job.station_id).collect();
            self.require_station_access(capability, &stations).await?;
            return Ok(receipt);
        }

        let ids: Vec<_> = jobs.iter().map(|job| job.job_id).collect();
        let stations: Vec<Uuid> = sqlx::query_scalar(
            "SELECT DISTINCT station_id FROM pos.production_jobs
             WHERE (tenant_id,store_id) = ($1,$2) AND id = ANY($3::uuid[])",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(&ids)
        .fetch_all(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        if self.lock_active_stations(&stations).await? != stations.len() {
            return Err(TicketError::StationDenied);
        }
        let stations: BTreeSet<_> = stations.into_iter().collect();
        self.require_station_access(capability, &stations).await?;
        let locked: Vec<(Uuid, Uuid, i64, String)> = sqlx::query_as(
            "SELECT id,station_id,version,status FROM pos.production_jobs
             WHERE (tenant_id,store_id) = ($1,$2) AND id = ANY($3::uuid[]) ORDER BY id FOR UPDATE",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(&ids)
        .fetch_all(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        if locked.len() != jobs.len() {
            return Err(TicketError::NotFound);
        }
        for ((id, station, version, current), expected) in locked.iter().zip(&jobs) {
            if *id != expected.job_id
                || !stations.contains(station)
                || *version != expected.expected_version
            {
                return Err(TicketError::VersionConflict);
            }
            if current != from {
                return Err(TicketError::BusinessRuleViolation);
            }
        }
        let rows: Vec<JobRow> = sqlx::query_as(
            "WITH changed AS (
                 UPDATE pos.production_jobs SET status = $4, version = version + 1,
                   started_at = CASE WHEN $5 = 'WAITING' THEN GREATEST(clock_timestamp(),queued_at) ELSE started_at END,
                   ready_at = CASE WHEN $4 = 'READY' THEN GREATEST(clock_timestamp(),started_at)
                                   WHEN $5 = 'READY' AND $4 = 'PREPARING' THEN NULL ELSE ready_at END,
                   served_at = CASE WHEN $4 = 'SERVED' THEN GREATEST(clock_timestamp(),ready_at) ELSE served_at END
                 WHERE (tenant_id,store_id) = ($1,$2) AND id = ANY($3::uuid[])
                 RETURNING id,order_unit_id,station_id,status,version
             ), recorded AS (
                 INSERT INTO pos.production_events (tenant_id,store_id,id,job_id,from_status,to_status,actor_id,reason)
                 SELECT $1,$2,gen_random_uuid(),id,$5,status,$6,$7 FROM changed
             )
             SELECT c.id,c.order_unit_id,c.station_id,c.status,c.version,u.current_ticket_id
             FROM changed c JOIN pos.order_units u ON (u.tenant_id,u.store_id,u.id) = ($1,$2,c.order_unit_id)
             ORDER BY c.id",
        )
        .bind(self.actor.tenant_id).bind(self.actor.store_id).bind(ids).bind(to).bind(from)
        .bind(self.actor.membership_id).bind(reason.as_deref())
        .fetch_all(self.tx.as_mut()).await.map_err(unavailable)?;
        if rows.len() != jobs.len() {
            return Err(AuthError::Unavailable.into());
        }
        let rows: Vec<_> = rows.into_iter().map(changed_job).collect();
        let events: Vec<_> = rows
            .iter()
            .map(|(job, ticket)| job.stream_event(action_name, *ticket))
            .collect();
        let receipt = TransitionReceipt {
            jobs: rows.into_iter().map(|(job, _)| job).collect(),
        };
        self.insert_audit(
            action_name,
            "production_jobs",
            None,
            request_id,
            None,
            json!({"jobs": receipt.jobs}),
        )
        .await?;
        self.append_station_stream(&events).await?;
        self.record_command(command_id, action_name, &hash, &receipt)
            .await?;
        self.require_station_access(capability, &stations).await?;
        Ok(receipt)
    }

    /// Lock the ticket's job rows in the same order as production transitions.
    /// Served and cancelled jobs remain immutable operational history.
    pub(super) async fn cancel_ticket_jobs(
        &mut self,
        ticket_id: Uuid,
        selected_units: Option<&[Uuid]>,
        reason: &str,
    ) -> TicketResult<Vec<StreamEvent>> {
        let locked: Vec<(Uuid, String, i64)> = sqlx::query_as(
            "SELECT j.id,j.status,j.version
             FROM pos.production_jobs j
             JOIN pos.order_units u ON (u.tenant_id,u.store_id,u.id) = (j.tenant_id,j.store_id,j.order_unit_id)
             WHERE (u.tenant_id,u.store_id,u.current_ticket_id) = ($1,$2,$3)
               AND ($4::uuid[] IS NULL OR u.id = ANY($4::uuid[]))
             ORDER BY j.id FOR UPDATE OF j",
        )
        .bind(self.actor.tenant_id).bind(self.actor.store_id).bind(ticket_id).bind(selected_units)
        .fetch_all(self.tx.as_mut()).await.map_err(unavailable)?;
        let mut ids = Vec::new();
        for (id, status, version) in locked {
            if matches!(status.as_str(), "WAITING" | "PREPARING" | "READY") {
                if !(1..super::MAX_LAK).contains(&version) {
                    return Err(AuthError::InvalidRequest.into());
                }
                ids.push(id);
            }
        }
        if ids.is_empty() {
            return Ok(Vec::new());
        }
        let changed: Vec<JobRow> = sqlx::query_as(
            "WITH previous AS MATERIALIZED (
                SELECT id,status FROM pos.production_jobs
                WHERE (tenant_id,store_id) = ($1,$2) AND id = ANY($3::uuid[])
             ), changed AS (
                UPDATE pos.production_jobs j SET status = 'CANCELLED', version = j.version + 1
                FROM previous p WHERE (j.tenant_id,j.store_id,j.id) = ($1,$2,p.id)
                RETURNING j.id,j.order_unit_id,j.station_id,j.status,j.version,p.status AS from_status
             ), recorded AS (
                INSERT INTO pos.production_events
                  (tenant_id,store_id,id,job_id,from_status,to_status,actor_id,reason)
                SELECT $1,$2,gen_random_uuid(),id,from_status,status,$4,$5 FROM changed
             )
             SELECT c.id,c.order_unit_id,c.station_id,c.status,c.version,u.current_ticket_id
             FROM changed c JOIN pos.order_units u ON (u.tenant_id,u.store_id,u.id) = ($1,$2,c.order_unit_id)
             ORDER BY c.id",
        )
        .bind(self.actor.tenant_id).bind(self.actor.store_id).bind(&ids)
        .bind(self.actor.membership_id).bind(reason)
        .fetch_all(self.tx.as_mut()).await.map_err(unavailable)?;
        if changed.len() != ids.len() {
            return Err(AuthError::Unavailable.into());
        }
        Ok(changed
            .into_iter()
            .map(changed_job)
            .map(|(job, ticket)| job.stream_event("production.cancelled", ticket))
            .collect())
    }

    #[allow(clippy::too_many_arguments)]
    pub(super) async fn notify_production_transfer(
        &mut self,
        source: Uuid,
        target: Uuid,
        source_version: i64,
        target_version: i64,
        name: &str,
        units: &[Uuid],
    ) -> TicketResult<()> {
        let rows: Vec<(Uuid,Vec<Uuid>)> = sqlx::query_as(
            "SELECT station_id,array_agg(order_unit_id ORDER BY order_unit_id) FROM pos.production_jobs
             WHERE (tenant_id,store_id)=($1,$2) AND order_unit_id=ANY($3::uuid[])
             GROUP BY station_id ORDER BY station_id",
        ).bind(self.actor.tenant_id).bind(self.actor.store_id).bind(units)
        .fetch_all(self.tx.as_mut()).await.map_err(unavailable)?;
        let events: Vec<_> = rows.into_iter().map(|(station_id,unit_ids)| StreamEvent {
            event_type:"production.ticket_units_transferred", aggregate_id:target, aggregate_version:target_version,
            audience:station_audience(station_id),
            payload:json!({"station_id":station_id,"from_ticket_id":source,"to_ticket_id":target,
                 "from_version":source_version,"to_version":target_version,"unit_ids":unit_ids,
                 "short_id":short_id(target),"name":name}),
        }).collect();
        self.append_station_stream(&events).await
    }

    pub(super) async fn notify_production_label(
        &mut self,
        ticket_id: Uuid,
        name: &str,
        version: i64,
    ) -> TicketResult<()> {
        let stations: Vec<Uuid> = sqlx::query_scalar(
            "SELECT DISTINCT j.station_id FROM pos.production_jobs j
             JOIN pos.order_units u ON (u.tenant_id,u.store_id,u.id) = (j.tenant_id,j.store_id,j.order_unit_id)
             WHERE (u.tenant_id,u.store_id,u.current_ticket_id) = ($1,$2,$3)
               AND j.status IN ('WAITING','PREPARING','READY') ORDER BY j.station_id",
        ).bind(self.actor.tenant_id).bind(self.actor.store_id).bind(ticket_id)
            .fetch_all(self.tx.as_mut()).await.map_err(unavailable)?;
        let events: Vec<_> = stations
            .into_iter()
            .map(|station_id| StreamEvent {
                event_type: "production.ticket_label_changed",
                aggregate_id: ticket_id,
                aggregate_version: version,
                audience: station_audience(station_id),
                payload: json!({ "station_id": station_id, "ticket_id": ticket_id,
                             "short_id": short_id(ticket_id), "name": name }),
            })
            .collect();
        self.append_station_stream(&events).await
    }

    pub(super) async fn append_station_stream(
        &mut self,
        events: &[StreamEvent],
    ) -> TicketResult<()> {
        if events.is_empty() {
            return Ok(());
        }
        let count = i64::try_from(events.len()).map_err(|_| AuthError::Unavailable)?;
        let encoded = serde_json::to_value(events).map_err(|_| AuthError::Unavailable)?;
        sqlx::query(
            "WITH counter AS (
                 INSERT INTO pos.store_stream_counters AS c (tenant_id,store_id,last_cursor)
                 VALUES ($1,$2,$3) ON CONFLICT (tenant_id,store_id)
                 DO UPDATE SET last_cursor = c.last_cursor + EXCLUDED.last_cursor RETURNING last_cursor
             ), stored AS (
                 INSERT INTO pos.store_event_stream
                     (tenant_id,store_id,cursor,event_id,event_type,aggregate_id,aggregate_version,schema_version,audience,payload,committed_at)
                 SELECT $1,$2,counter.last_cursor - $3 + entry.ordinality,gen_random_uuid(),
                        event->>'event_type',(event->>'aggregate_id')::uuid,(event->>'aggregate_version')::bigint,
                        1,event->'audience',event->'payload',clock_timestamp()
                 FROM counter CROSS JOIN jsonb_array_elements($4) WITH ORDINALITY AS entry(event,ordinality)
                 RETURNING event_id
             )
             INSERT INTO pos.outbox_events (tenant_id,store_id,id,event_id,consumer)
             SELECT $1,$2,gen_random_uuid(),event_id,'store_notifications' FROM stored",
        )
        .bind(self.actor.tenant_id).bind(self.actor.store_id).bind(count).bind(encoded)
        .execute(self.tx.as_mut()).await.map_err(unavailable)?;
        Ok(())
    }

    async fn lock_active_stations(&mut self, ids: &[Uuid]) -> TicketResult<usize> {
        let locked: Vec<Uuid> = sqlx::query_scalar(
            "SELECT id FROM pos.stations WHERE (tenant_id,store_id) = ($1,$2)
               AND id = ANY($3::uuid[]) AND active ORDER BY id FOR SHARE",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(ids)
        .fetch_all(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        Ok(locked.len())
    }

    async fn require_station_access(
        &mut self,
        capability: Capability,
        stations: &BTreeSet<Uuid>,
    ) -> TicketResult<()> {
        for id in stations {
            self.require_production(capability, Target::Station(*id))
                .await?;
        }
        Ok(())
    }

    async fn require_production(
        &mut self,
        capability: Capability,
        target: Target,
    ) -> TicketResult<()> {
        match self.check(capability, target, None).await? {
            Decision::Allowed => Ok(()),
            Decision::StationDenied => Err(TicketError::StationDenied),
            _ => Err(AuthError::Forbidden.into()),
        }
    }

    async fn station_exists(&mut self, station_id: Uuid) -> TicketResult<bool> {
        Ok(sqlx::query_scalar(
            "SELECT EXISTS (SELECT 1 FROM pos.stations WHERE (tenant_id,store_id,id) = ($1,$2,$3))",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(station_id)
        .fetch_one(self.tx.as_mut())
        .await
        .map_err(unavailable)?)
    }
}
