//! Versioned station configuration and scoped Kitchen assignments.

use pos_application::{
    authentication::AuthError,
    authorization::{Capability, Role},
    catalog::MAX_LAK,
    tickets::{
        TicketError, TicketResult,
        production::{MAX_STATION_MEMBERS, StationInput},
    },
};
use serde::{Deserialize, Serialize};
use serde_json::json;
use uuid::Uuid;

use super::{StoreAuthorization, StreamEvent, Target, request_hash, station_audience, unavailable};

#[derive(Deserialize, Serialize)]
pub struct Station {
    pub id: Uuid,
    pub name: String,
    pub icon_key: String,
    pub target_seconds: i32,
    pub kds_enabled: bool,
    pub active: bool,
    pub version: i64,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub membership_ids: Option<Vec<Uuid>>,
}

type StationRow = (
    Uuid,
    String,
    String,
    i32,
    bool,
    bool,
    i64,
    Option<Vec<Uuid>>,
);

#[derive(Deserialize, Serialize)]
pub struct StationAssignments {
    pub station_id: Uuid,
    pub membership_ids: Vec<Uuid>,
    pub version: i64,
}

fn station_event(station_id: Uuid, version: i64, change: &'static str) -> StreamEvent {
    StreamEvent {
        event_type: "station.changed",
        aggregate_id: station_id,
        aggregate_version: version,
        audience: station_audience(station_id),
        payload: json!({"station_id": station_id, "change": change}),
    }
}

impl StoreAuthorization<'_> {
    pub async fn list_stations(&mut self) -> TicketResult<Vec<Station>> {
        let owner = self.actor.role == Role::Owner;
        if !owner && self.actor.role != Role::Kitchen {
            return Err(AuthError::Forbidden.into());
        }
        let rows: Vec<StationRow> = sqlx::query_as(
            "SELECT s.id,s.name,s.icon_key,s.target_seconds,s.kds_enabled,s.active,s.version,
                    CASE WHEN $3 THEN ARRAY(
                        SELECT a.membership_id FROM pos.station_members a
                        WHERE (a.tenant_id,a.store_id,a.station_id) = (s.tenant_id,s.store_id,s.id)
                        ORDER BY a.membership_id
                    ) END
             FROM pos.stations s WHERE (s.tenant_id,s.store_id) = ($1,$2)
               AND ($3 OR (s.active AND EXISTS (
                   SELECT 1 FROM pos.station_members a
                   WHERE (a.tenant_id,a.store_id,a.station_id,a.membership_id) = (s.tenant_id,s.store_id,s.id,$4)
               ))) ORDER BY s.name,s.id",
        )
        .bind(self.actor.tenant_id).bind(self.actor.store_id).bind(owner).bind(self.actor.membership_id)
        .fetch_all(self.tx.as_mut()).await.map_err(unavailable)?;
        Ok(rows
            .into_iter()
            .map(
                |(
                    id,
                    name,
                    icon_key,
                    target_seconds,
                    kds_enabled,
                    active,
                    version,
                    membership_ids,
                )| Station {
                    id,
                    name,
                    icon_key,
                    target_seconds,
                    kds_enabled,
                    active,
                    version,
                    membership_ids,
                },
            )
            .collect())
    }

    pub async fn save_station(
        &mut self,
        command: Uuid,
        id: Uuid,
        expected: i64,
        input: StationInput,
        request_id: Uuid,
    ) -> TicketResult<Station> {
        self.require_production(Capability::StationManage, Target::Store)
            .await?;
        if command.is_nil() || id.is_nil() || !(0..MAX_LAK).contains(&expected) {
            return Err(AuthError::InvalidRequest.into());
        }
        let input = input.normalize()?;
        let hash = request_hash(&(id, expected, &input))?;
        let action = "station.save";
        if let Some(station) = self
            .lock_and_replay::<Station>(command, action, &hash)
            .await?
        {
            self.require_production(Capability::StationManage, Target::Store)
                .await?;
            return Ok(station);
        }
        let version = expected + 1;
        if expected > 0 {
            self.lock_station_version(id, expected).await?;
            if !input.active {
                let outstanding: bool = sqlx::query_scalar(
                    "SELECT EXISTS (SELECT 1 FROM pos.production_jobs
                      WHERE (tenant_id,store_id,station_id) = ($1,$2,$3)
                        AND status IN ('WAITING','PREPARING','READY'))",
                )
                .bind(self.actor.tenant_id)
                .bind(self.actor.store_id)
                .bind(id)
                .fetch_one(self.tx.as_mut())
                .await
                .map_err(unavailable)?;
                if outstanding {
                    return Err(TicketError::BusinessRuleViolation);
                }
            }
        }
        let result: Option<i64> = sqlx::query_scalar(
            "WITH created AS (
                 INSERT INTO pos.stations (tenant_id,store_id,id,name,icon_key,target_seconds,kds_enabled,active)
                 SELECT $1,$2,$3,$5,$6,$7,$8,$9 WHERE $4::bigint = 0
                 ON CONFLICT (tenant_id,store_id,id) DO NOTHING RETURNING version
             ), changed AS (
                 UPDATE pos.stations SET name = $5,icon_key = $6,target_seconds = $7,
                     kds_enabled = $8,active = $9,version = version + 1
                 WHERE (tenant_id,store_id,id,version) = ($1,$2,$3,$4) AND $4 > 0 RETURNING version
             ) SELECT COALESCE((SELECT version FROM created),(SELECT version FROM changed))",
        ).bind(self.actor.tenant_id).bind(self.actor.store_id).bind(id).bind(expected)
            .bind(&input.name).bind(&input.icon_key).bind(input.target_seconds)
            .bind(input.kds_enabled).bind(input.active).fetch_one(self.tx.as_mut()).await.map_err(unavailable)?;
        if result != Some(version) {
            return Err(TicketError::VersionConflict);
        }
        let station = Station {
            id,
            name: input.name,
            icon_key: input.icon_key,
            target_seconds: input.target_seconds,
            kds_enabled: input.kds_enabled,
            active: input.active,
            version,
            membership_ids: None,
        };
        self.insert_audit(
            "station.saved",
            "station",
            Some(id),
            request_id,
            (expected > 0).then(|| json!({"version": expected})),
            json!(station),
        )
        .await?;
        self.append_station_stream(&[station_event(id, version, "saved")])
            .await?;
        self.record_command(command, action, &hash, &station)
            .await?;
        self.require_production(Capability::StationManage, Target::Store)
            .await?;
        Ok(station)
    }

    pub async fn assign_station_members(
        &mut self,
        command: Uuid,
        id: Uuid,
        expected: i64,
        mut members: Vec<Uuid>,
        request_id: Uuid,
    ) -> TicketResult<StationAssignments> {
        self.require_production(Capability::StationManage, Target::Store)
            .await?;
        if command.is_nil()
            || id.is_nil()
            || !(1..MAX_LAK).contains(&expected)
            || members.len() > MAX_STATION_MEMBERS
            || members.iter().any(Uuid::is_nil)
        {
            return Err(AuthError::InvalidRequest.into());
        }
        members.sort_unstable();
        if members.windows(2).any(|pair| pair[0] == pair[1]) {
            return Err(AuthError::InvalidRequest.into());
        }
        let hash = request_hash(&(id, expected, &members))?;
        let action = "station.assign_members";
        if let Some(assignment) = self
            .lock_and_replay::<StationAssignments>(command, action, &hash)
            .await?
        {
            self.require_production(Capability::StationManage, Target::Store)
                .await?;
            return Ok(assignment);
        }
        // Assignments to different stations can update the same Kitchen permission epochs.
        sqlx::query("SELECT pg_advisory_xact_lock(hashtextextended($1::uuid::text,2026123003))")
            .bind(self.actor.tenant_id)
            .execute(self.tx.as_mut())
            .await
            .map_err(unavailable)?;
        self.lock_station_version(id, expected).await?;
        for member in &members {
            sqlx::query("SELECT pg_advisory_xact_lock_shared(hashtextextended($1::uuid::text||':'||$2::uuid::text,202612310035))")
                .bind(self.actor.tenant_id).bind(member).execute(self.tx.as_mut()).await.map_err(unavailable)?;
        }
        let valid_members: i64 = sqlx::query_scalar(
            "SELECT count(*) FROM pos.store_memberships s
             JOIN pos.memberships m ON (m.tenant_id,m.id) = (s.tenant_id,s.membership_id)
             WHERE (s.tenant_id,s.store_id) = ($1,$2) AND m.id = ANY($3::uuid[])
               AND s.active AND m.status = 'ACTIVE' AND m.role = 'KITCHEN'",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(&members)
        .fetch_one(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        if usize::try_from(valid_members).ok() != Some(members.len()) {
            return Err(TicketError::BusinessRuleViolation);
        }
        let before: Vec<Uuid> = sqlx::query_scalar(
            "SELECT membership_id FROM pos.station_members
             WHERE (tenant_id,store_id,station_id) = ($1,$2,$3) ORDER BY membership_id",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(id)
        .fetch_all(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        sqlx::query(
            "DELETE FROM pos.station_members WHERE (tenant_id,store_id,station_id) = ($1,$2,$3)
             AND NOT (membership_id = ANY($4::uuid[]))",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(id)
        .bind(&members)
        .execute(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        sqlx::query(
            "INSERT INTO pos.station_members (tenant_id,store_id,station_id,membership_id)
             SELECT $1,$2,$3,member FROM unnest($4::uuid[]) AS member ON CONFLICT DO NOTHING",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(id)
        .bind(&members)
        .execute(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        let version: i64 = sqlx::query_scalar(
            "UPDATE pos.stations SET version = version + 1
             WHERE (tenant_id,store_id,id) = ($1,$2,$3) RETURNING version",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(id)
        .fetch_one(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        let assignment = StationAssignments {
            station_id: id,
            membership_ids: members,
            version,
        };
        self.insert_audit(
            "station.members_updated",
            "station",
            Some(id),
            request_id,
            Some(json!({"membership_ids": before, "version": expected})),
            json!(assignment),
        )
        .await?;
        self.append_station_stream(&[station_event(id, version, "members_updated")])
            .await?;
        self.record_command(command, action, &hash, &assignment)
            .await?;
        self.require_production(Capability::StationManage, Target::Store)
            .await?;
        Ok(assignment)
    }

    async fn lock_station_version(&mut self, id: Uuid, expected: i64) -> TicketResult<()> {
        let version: Option<i64> = sqlx::query_scalar(
            "SELECT version FROM pos.stations WHERE (tenant_id,store_id,id) = ($1,$2,$3) FOR UPDATE",
        ).bind(self.actor.tenant_id).bind(self.actor.store_id).bind(id)
            .fetch_optional(self.tx.as_mut()).await.map_err(unavailable)?;
        if version.ok_or(TicketError::NotFound)? != expected {
            return Err(TicketError::VersionConflict);
        }
        Ok(())
    }
}
