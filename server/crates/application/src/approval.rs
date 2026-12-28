//! Exact approval input for cancellation of units after production starts.

use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use uuid::Uuid;

use crate::authentication::{AuthError, Result};

pub const APPROVAL_SECONDS: i32 = 120;

#[derive(Clone, Copy, Deserialize, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum OwnerDecision {
    Approve,
    Deny,
}

#[derive(Clone, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct CancellationUnit {
    pub unit_id: Uuid,
    pub job_id: Uuid,
    pub job_version: i64,
}

#[derive(Clone, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct Cancellation {
    pub target_id: Uuid,
    pub target_version: i64,
    pub reason: String,
    pub units: Vec<CancellationUnit>,
}

pub struct ExactCancellation(Cancellation);

impl ExactCancellation {
    pub fn new(mut request: Cancellation) -> Result<Self> {
        request.reason = request.reason.trim().to_owned();
        if request.target_id.is_nil()
            || request.target_version < 1
            || !(1..=400).contains(&request.reason.chars().count())
            || request.reason.chars().any(char::is_control)
            || !(1..=50).contains(&request.units.len())
            || request
                .units
                .iter()
                .any(|unit| unit.unit_id.is_nil() || unit.job_id.is_nil() || unit.job_version < 1)
        {
            return Err(AuthError::InvalidRequest);
        }
        request.units.sort_unstable_by_key(|unit| unit.unit_id);
        if request
            .units
            .windows(2)
            .any(|pair| pair[0].unit_id == pair[1].unit_id)
        {
            return Err(AuthError::InvalidRequest);
        }
        Ok(Self(request))
    }

    pub fn request(&self) -> &Cancellation {
        &self.0
    }

    pub fn payload_hash(&self) -> [u8; 32] {
        let request = self.request();
        let mut hash = Sha256::new();
        hash.update(b"pos.approval.ticket.cancel_started.v1\0");
        hash.update(request.target_id.as_bytes());
        hash.update(request.target_version.to_be_bytes());
        hash.update((request.units.len() as u32).to_be_bytes());
        for unit in &request.units {
            hash.update(unit.unit_id.as_bytes());
            hash.update(unit.job_id.as_bytes());
            hash.update(unit.job_version.to_be_bytes());
        }
        hash.update(request.reason.as_bytes());
        hash.finalize().into()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn cancellation() -> Cancellation {
        Cancellation {
            target_id: Uuid::from_u128(1),
            target_version: 2,
            reason: " ລູກຄ້າຂໍຍົກເລີກ ".into(),
            units: vec![
                CancellationUnit {
                    unit_id: Uuid::from_u128(2),
                    job_id: Uuid::from_u128(12),
                    job_version: 3,
                },
                CancellationUnit {
                    unit_id: Uuid::from_u128(3),
                    job_id: Uuid::from_u128(13),
                    job_version: 1,
                },
            ],
        }
    }

    #[test]
    fn approval_hash_binds_target_version_reason_and_job_versions() {
        let original = cancellation();
        let hash = ExactCancellation::new(original.clone())
            .unwrap()
            .payload_hash();
        let mut reversed = original.clone();
        reversed.units.reverse();
        assert_eq!(
            ExactCancellation::new(reversed).unwrap().payload_hash(),
            hash
        );

        let changes: [fn(&mut Cancellation); 6] = [
            |request| request.target_id = Uuid::from_u128(99),
            |request| request.target_version += 1,
            |request| request.units[0].unit_id = Uuid::from_u128(99),
            |request| request.units[0].job_id = Uuid::from_u128(99),
            |request| request.units[0].job_version += 1,
            |request| request.reason = "Changed reason".into(),
        ];
        for change in changes {
            let mut changed = original.clone();
            change(&mut changed);
            assert_ne!(
                ExactCancellation::new(changed).unwrap().payload_hash(),
                hash
            );
        }
        let mut duplicate = original;
        duplicate.units.push(duplicate.units[0].clone());
        assert!(matches!(
            ExactCancellation::new(duplicate),
            Err(AuthError::InvalidRequest)
        ));
    }
}
