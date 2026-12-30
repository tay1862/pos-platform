//! Production command inputs and the V1 kitchen state machine.

use serde::{Deserialize, Serialize};
use uuid::Uuid;

use crate::{authentication::AuthError, authorization::Capability, catalog::MAX_LAK};

use super::{TicketError, TicketResult, normalize_item_note, normalize_ticket_name};

pub const MAX_JOB_SELECTION: usize = 50;
pub const MAX_STATION_MEMBERS: usize = 100;

#[derive(Clone, Copy, Debug, Deserialize, Serialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum JobAction {
    Start,
    Ready,
    Served,
    Recall,
}

impl JobAction {
    pub fn transition(self) -> (&'static str, &'static str, Capability) {
        match self {
            Self::Start => ("WAITING", "PREPARING", Capability::ProductionStart),
            Self::Ready => ("PREPARING", "READY", Capability::ProductionReady),
            Self::Served => ("READY", "SERVED", Capability::ProductionServe),
            Self::Recall => ("READY", "PREPARING", Capability::ProductionRecall),
        }
    }

    pub fn event_type(self) -> &'static str {
        match self {
            Self::Start => "production.started",
            Self::Ready => "production.ready",
            Self::Served => "production.served",
            Self::Recall => "production.recalled",
        }
    }

    pub fn validate_reason(self, reason: Option<&str>) -> TicketResult<Option<String>> {
        let reason = normalize_item_note(reason)?;
        if self == Self::Recall && reason.is_none() {
            return Err(TicketError::BusinessRuleViolation);
        }
        Ok(reason)
    }
}

#[derive(Clone, Copy, Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct JobVersion {
    pub job_id: Uuid,
    pub expected_version: i64,
}

pub fn normalize_job_selection(jobs: &mut [JobVersion]) -> TicketResult<()> {
    if jobs.is_empty()
        || jobs.len() > MAX_JOB_SELECTION
        || jobs
            .iter()
            .any(|job| job.job_id.is_nil() || !(1..MAX_LAK).contains(&job.expected_version))
    {
        return Err(AuthError::InvalidRequest.into());
    }
    jobs.sort_unstable_by_key(|job| job.job_id);
    if jobs.windows(2).any(|pair| pair[0].job_id == pair[1].job_id) {
        return Err(AuthError::InvalidRequest.into());
    }
    Ok(())
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct StationInput {
    pub name: String,
    pub icon_key: String,
    pub target_seconds: i32,
    pub kds_enabled: bool,
    pub active: bool,
}

impl StationInput {
    pub fn normalize(mut self) -> TicketResult<Self> {
        self.name = normalize_ticket_name(&self.name)?;
        if self.target_seconds < 1
            || self.icon_key.is_empty()
            || self.icon_key.len() > 64
            || !self
                .icon_key
                .bytes()
                .all(|byte| byte.is_ascii_alphanumeric() || matches!(byte, b'_' | b'-'))
        {
            return Err(AuthError::InvalidRequest.into());
        }
        Ok(self)
    }
}

/// Per-operation bound, not a commercial station or employee quota.
pub const MAX_EMPLOYEE_STATION_SET: usize = 100;

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct EmployeeStationVersion {
    pub station_id: Uuid,
    pub expected_version: i64,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct EmployeeStationEdit {
    pub command_id: Uuid,
    pub expected_permission_epoch: i64,
    pub station_ids: Vec<Uuid>,
    pub station_versions: Vec<EmployeeStationVersion>,
}
