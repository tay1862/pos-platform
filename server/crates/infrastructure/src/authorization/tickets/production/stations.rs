//! Versioned station configuration and scoped Kitchen assignments.

use pos_application::{
    authentication::AuthError,
    authorization::{Capability, Decision, Role},
    catalog::MAX_LAK,
    tickets::{
        TicketError, TicketResult,
        production::{
            EmployeeStationEdit, MAX_EMPLOYEE_STATION_SET, MAX_STATION_MEMBERS, StationInput,
        },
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

#[derive(Clone, Deserialize, Serialize)]
pub struct EmployeeStationRef {
    pub station_id: Uuid,
    pub version: i64,
    pub active: bool,
}

#[derive(Deserialize, Serialize)]
pub struct EmployeeStationSet {
    pub membership_id: Uuid,
    pub permission_epoch: i64,
    pub stations: Vec<EmployeeStationRef>,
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

    async fn employee_station_state(&mut self, member: Uuid) -> TicketResult<EmployeeStationSet> {
        let epoch: Option<i64> = sqlx::query_scalar(
            "SELECT m.auth_version FROM pos.memberships m JOIN pos.store_memberships sm
              ON (sm.tenant_id,sm.membership_id)=(m.tenant_id,m.id)
             WHERE (m.tenant_id,sm.store_id,m.id)=($1,$2,$3)
               AND m.role='KITCHEN' AND m.status='ACTIVE' AND sm.active",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(member)
        .fetch_optional(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        let permission_epoch = epoch.ok_or(TicketError::NotFound)?;
        if !(1..=MAX_LAK).contains(&permission_epoch) {
            return Err(AuthError::Unavailable.into());
        }
        let rows: Vec<(Uuid, i64, bool)> = sqlx::query_as(
            "SELECT s.id,s.version,s.active FROM pos.station_members a JOIN pos.stations s
               ON (s.tenant_id,s.store_id,s.id)=(a.tenant_id,a.store_id,a.station_id)
             WHERE (a.tenant_id,a.store_id,a.membership_id)=($1,$2,$3) ORDER BY s.id LIMIT $4",
        )
        .bind(self.actor.tenant_id)
        .bind(self.actor.store_id)
        .bind(member)
        .bind((2 * MAX_EMPLOYEE_STATION_SET + 1) as i64)
        .fetch_all(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        if rows.len() > 2 * MAX_EMPLOYEE_STATION_SET
            || rows.iter().any(|(_, v, _)| !(1..=MAX_LAK).contains(v))
        {
            return Err(TicketError::BusinessRuleViolation);
        }
        Ok(EmployeeStationSet {
            membership_id: member,
            permission_epoch,
            stations: rows
                .into_iter()
                .map(|(station_id, version, active)| EmployeeStationRef {
                    station_id,
                    version,
                    active,
                })
                .collect(),
        })
    }

    pub async fn list_employee_stations(
        &mut self,
        member: Uuid,
    ) -> TicketResult<EmployeeStationSet> {
        if self.actor.role != Role::Owner
            || self
                .check(Capability::StationManage, Target::Store, None)
                .await?
                != Decision::Allowed
        {
            return Err(AuthError::Forbidden.into());
        }
        if member.is_nil() {
            return Err(AuthError::InvalidRequest.into());
        }
        self.employee_station_state(member).await
    }

    pub async fn replace_employee_stations(
        &mut self,
        member: Uuid,
        mut input: EmployeeStationEdit,
        request_id: Uuid,
    ) -> TicketResult<EmployeeStationSet> {
        use std::collections::BTreeSet;
        self.require_production(Capability::StationManage, Target::Store)
            .await?;
        if self.actor.role != Role::Owner || member == self.actor.membership_id {
            return Err(AuthError::Forbidden.into());
        }
        if member.is_nil()
            || input.command_id.is_nil()
            || !(1..MAX_LAK).contains(&input.expected_permission_epoch)
            || input.station_ids.len() > MAX_EMPLOYEE_STATION_SET
            || input.station_versions.len() > 2 * MAX_EMPLOYEE_STATION_SET
            || input.station_ids.iter().any(Uuid::is_nil)
            || input
                .station_versions
                .iter()
                .any(|v| v.station_id.is_nil() || !(1..MAX_LAK).contains(&v.expected_version))
        {
            return Err(AuthError::InvalidRequest.into());
        }
        input.station_ids.sort_unstable();
        input
            .station_versions
            .sort_unstable_by_key(|v| v.station_id);
        if input.station_ids.windows(2).any(|v| v[0] == v[1])
            || input
                .station_versions
                .windows(2)
                .any(|v| v[0].station_id == v[1].station_id)
        {
            return Err(AuthError::InvalidRequest.into());
        }
        // Match employee lifecycle's Owner-family -> target lock order.
        // Verified older ticket/station paths may take domain locks before
        // their Owner guard; bound *every* domain lock wait in this new path
        // and fail closed rather than create a cyclic cross-path wait.
        self.require_recent_owner_for_ticket().await?;
        sqlx::query("SET LOCAL lock_timeout = '750ms'")
            .execute(self.tx.as_mut())
            .await
            .map_err(unavailable)?;
        let action = "employee.stations_updated";
        let hash = request_hash(&(member, &input))?;
        if let Some(prior) = self
            .lock_and_replay::<EmployeeStationSet>(input.command_id, action, &hash)
            .await?
        {
            self.employee_station_state(member).await?;
            self.require_recent_owner_for_ticket().await?;
            self.require_production(Capability::StationManage, Target::Store)
                .await?;
            return Ok(prior);
        }
        // Immediate retryable contention, rather than waiting for an old
        // station/employee path that may itself be waiting for this Owner.
        let global: bool = sqlx::query_scalar(
            "SELECT pg_try_advisory_xact_lock(hashtextextended($1::uuid::text,2026123003))",
        )
        .bind(self.actor.tenant_id)
        .fetch_one(self.tx.as_mut())
        .await
        .map_err(unavailable)?;
        if !global {
            return Err(AuthError::Unavailable.into());
        }
        let target:bool=sqlx::query_scalar("SELECT pg_try_advisory_xact_lock(hashtextextended($1::uuid::text||':'||$2::uuid::text,202612310035))")
            .bind(self.actor.tenant_id).bind(member).fetch_one(self.tx.as_mut()).await.map_err(unavailable)?;
        if !target {
            return Err(AuthError::Unavailable.into());
        }
        let before = self.employee_station_state(member).await?;
        if before.permission_epoch != input.expected_permission_epoch {
            return Err(TicketError::VersionConflict);
        }
        let old: BTreeSet<_> = before.stations.iter().map(|v| v.station_id).collect();
        let desired: BTreeSet<_> = input.station_ids.iter().copied().collect();
        let affected: Vec<_> = old.union(&desired).copied().collect();
        if affected
            != input
                .station_versions
                .iter()
                .map(|v| v.station_id)
                .collect::<Vec<_>>()
        {
            return Err(TicketError::VersionConflict);
        }
        for v in &input.station_versions {
            self.lock_station_version(v.station_id, v.expected_version)
                .await?;
            if desired.contains(&v.station_id) {
                let active: bool = sqlx::query_scalar(
                    "SELECT active FROM pos.stations WHERE (tenant_id,store_id,id)=($1,$2,$3)",
                )
                .bind(self.actor.tenant_id)
                .bind(self.actor.store_id)
                .bind(v.station_id)
                .fetch_one(self.tx.as_mut())
                .await
                .map_err(unavailable)?;
                if !active {
                    return Err(TicketError::BusinessRuleViolation);
                }
            }
            if desired.contains(&v.station_id) && !old.contains(&v.station_id) {
                let count:i64=sqlx::query_scalar("SELECT count(*) FROM pos.station_members WHERE (tenant_id,store_id,station_id)=($1,$2,$3)")
                    .bind(self.actor.tenant_id).bind(self.actor.store_id).bind(v.station_id)
                    .fetch_one(self.tx.as_mut()).await.map_err(unavailable)?;
                if count >= MAX_STATION_MEMBERS as i64 {
                    return Err(TicketError::BusinessRuleViolation);
                }
            }
        }
        self.require_recent_owner_for_ticket().await?;
        let mut events = Vec::new();
        for v in &input.station_versions {
            let had = old.contains(&v.station_id);
            let wants = desired.contains(&v.station_id);
            if had == wants {
                continue;
            }
            let rows = if wants {
                sqlx::query("INSERT INTO pos.station_members (tenant_id,store_id,station_id,membership_id) VALUES ($1,$2,$3,$4)")
                    .bind(self.actor.tenant_id).bind(self.actor.store_id).bind(v.station_id).bind(member)
                    .execute(self.tx.as_mut()).await.map_err(unavailable)?.rows_affected()
            } else {
                sqlx::query("DELETE FROM pos.station_members WHERE (tenant_id,store_id,station_id,membership_id)=($1,$2,$3,$4)")
                    .bind(self.actor.tenant_id).bind(self.actor.store_id).bind(v.station_id).bind(member)
                    .execute(self.tx.as_mut()).await.map_err(unavailable)?.rows_affected()
            };
            if rows != 1 {
                return Err(TicketError::VersionConflict);
            }
            let version:i64=sqlx::query_scalar("UPDATE pos.stations SET version=version+1 WHERE (tenant_id,store_id,id,version)=($1,$2,$3,$4) RETURNING version")
                .bind(self.actor.tenant_id).bind(self.actor.store_id).bind(v.station_id).bind(v.expected_version)
                .fetch_one(self.tx.as_mut()).await.map_err(unavailable)?;
            events.push(station_event(v.station_id, version, "members_updated"));
        }
        let saved = self.employee_station_state(member).await?;
        if saved
            .stations
            .iter()
            .map(|v| v.station_id)
            .collect::<Vec<_>>()
            != input.station_ids
        {
            return Err(AuthError::Unavailable.into());
        }
        self.insert_audit(
            action,
            "employee",
            Some(member),
            request_id,
            Some(json!(before)),
            json!(saved),
        )
        .await?;
        self.append_station_stream(&events).await?;
        self.record_command(input.command_id, action, &hash, &saved)
            .await?;
        self.require_recent_owner_for_ticket().await?;
        self.require_production(Capability::StationManage, Target::Store)
            .await?;
        Ok(saved)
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
