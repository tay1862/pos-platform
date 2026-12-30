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
    #[serde(deserialize_with = "required_option")]
    pub job_id: Option<Uuid>,
    #[serde(deserialize_with = "required_option")]
    pub job_version: Option<i64>,
}

fn required_option<'de, D, T>(deserializer: D) -> std::result::Result<Option<T>, D::Error>
where
    D: serde::Deserializer<'de>,
    T: Deserialize<'de>,
{
    Option::<T>::deserialize(deserializer)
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
            || request.units.iter().any(|unit| {
                unit.unit_id.is_nil()
                    || match (unit.job_id, unit.job_version) {
                        (Some(id), Some(version)) => id.is_nil() || version < 1,
                        (None, None) => false,
                        _ => true,
                    }
            })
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
        // Keep the existing v1 byte encoding for routed-only approvals.
        // A separate domain and explicit presence byte bind counter-only units.
        let mixed = request.units.iter().any(|unit| unit.job_id.is_none());
        if mixed {
            hash.update(b"pos.approval.ticket.cancel_started.v2\0");
        } else {
            hash.update(b"pos.approval.ticket.cancel_started.v1\0");
        }
        hash.update(request.target_id.as_bytes());
        hash.update(request.target_version.to_be_bytes());
        hash.update((request.units.len() as u32).to_be_bytes());
        for unit in &request.units {
            hash.update(unit.unit_id.as_bytes());
            match (unit.job_id, unit.job_version) {
                (Some(id), Some(version)) => {
                    if mixed {
                        hash.update([1]);
                    }
                    hash.update(id.as_bytes());
                    hash.update(version.to_be_bytes());
                }
                (None, None) => hash.update([0]),
                _ => unreachable!("ExactCancellation validates job ID/version pairs"),
            }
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
                    job_id: Some(Uuid::from_u128(12)),
                    job_version: Some(3),
                },
                CancellationUnit {
                    unit_id: Uuid::from_u128(3),
                    job_id: Some(Uuid::from_u128(13)),
                    job_version: Some(1),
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
            |request| request.units[0].job_id = Some(Uuid::from_u128(99)),
            |request| request.units[0].job_version = Some(4),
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

    #[test]
    fn approval_hash_preserves_legacy_routed_bytes_and_binds_counter_units() {
        let original = cancellation();
        let routed = ExactCancellation::new(original.clone()).unwrap();
        let request = routed.request();
        let mut legacy = Sha256::new();
        legacy.update(b"pos.approval.ticket.cancel_started.v1\0");
        legacy.update(request.target_id.as_bytes());
        legacy.update(request.target_version.to_be_bytes());
        legacy.update((request.units.len() as u32).to_be_bytes());
        for unit in &request.units {
            legacy.update(unit.unit_id.as_bytes());
            legacy.update(unit.job_id.unwrap().as_bytes());
            legacy.update(unit.job_version.unwrap().to_be_bytes());
        }
        legacy.update(request.reason.as_bytes());
        let legacy_hash: [u8; 32] = legacy.finalize().into();
        assert_eq!(routed.payload_hash(), legacy_hash);
        let mut mixed = original;
        mixed.units[1].job_id = None;
        mixed.units[1].job_version = None;
        let mixed_hash = ExactCancellation::new(mixed.clone())
            .unwrap()
            .payload_hash();
        assert_ne!(mixed_hash, legacy_hash);
        mixed.units.reverse();
        assert_eq!(
            ExactCancellation::new(mixed.clone())
                .unwrap()
                .payload_hash(),
            mixed_hash
        );
        mixed.units[0].job_version = Some(1);
        assert!(ExactCancellation::new(mixed).is_err());
        let no_job =
            serde_json::json!({"unit_id": Uuid::from_u128(4), "job_id": null, "job_version": null});
        assert!(serde_json::from_value::<CancellationUnit>(no_job).is_ok());
        let missing = serde_json::json!({"unit_id": Uuid::from_u128(4)});
        assert!(serde_json::from_value::<CancellationUnit>(missing).is_err());
    }
}
