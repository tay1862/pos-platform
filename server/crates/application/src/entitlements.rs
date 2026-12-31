//! V1 baseline capability-group identifiers, not roles, paid plans or quotas.
//! The registry itself does not grant authority; API enforcement is separate.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum V1Module {
    BackOffice,
    Catalog,
    Payments,
    Printing,
    Production,
    Reports,
    Sales,
    StaffAdmin,
    Sync,
}

impl V1Module {
    pub const ALL: [Self; 9] = [
        Self::BackOffice,
        Self::Catalog,
        Self::Payments,
        Self::Printing,
        Self::Production,
        Self::Reports,
        Self::Sales,
        Self::StaffAdmin,
        Self::Sync,
    ];
    pub const fn key(self) -> &'static str {
        match self {
            Self::BackOffice => "BACK_OFFICE",
            Self::Catalog => "CATALOG",
            Self::Payments => "PAYMENTS",
            Self::Printing => "PRINTING",
            Self::Production => "PRODUCTION",
            Self::Reports => "REPORTS",
            Self::Sales => "SALES",
            Self::StaffAdmin => "STAFF_ADMIN",
            Self::Sync => "SYNC",
        }
    }
    pub fn from_key(key: &str) -> Option<Self> {
        Self::ALL.into_iter().find(|module| module.key() == key)
    }
}

/// Result of reviewing the V1 CATALOG row. This does not grant a role or
/// authority and must not be extrapolated to other V1 modules.
#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Serialize)]
#[serde(rename_all = "SCREAMING_SNAKE_CASE")]
pub enum CatalogBaselineState {
    Ready,
    Missing,
    Disabled,
    UnreviewedLimits,
}

impl CatalogBaselineState {
    pub const fn from_metadata(row: Option<(bool, bool)>) -> Self {
        match row {
            None => Self::Missing,
            Some((false, _)) => Self::Disabled,
            Some((true, false)) => Self::UnreviewedLimits,
            Some((true, true)) => Self::Ready,
        }
    }

    pub const fn permits_new_configuration(self) -> bool {
        matches!(self, Self::Ready)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn baseline_keys_are_unique_ordered_and_round_trip_without_paid_tiers() {
        let keys = V1Module::ALL.map(V1Module::key);
        assert!(keys.windows(2).all(|pair| pair[0] < pair[1]));
        for module in V1Module::ALL {
            assert_eq!(V1Module::from_key(module.key()), Some(module));
        }
        for unknown in ["INVENTORY", "LOYALTY", "PREMIUM", "catalog", ""] {
            assert_eq!(V1Module::from_key(unknown), None);
        }
    }
    #[test]
    fn catalog_policy_distinguishes_missing_disabled_and_unreviewed_limits() {
        for (row, state, allowed) in [
            (None, CatalogBaselineState::Missing, false),
            (Some((false, false)), CatalogBaselineState::Disabled, false),
            (Some((false, true)), CatalogBaselineState::Disabled, false),
            (
                Some((true, false)),
                CatalogBaselineState::UnreviewedLimits,
                false,
            ),
            (Some((true, true)), CatalogBaselineState::Ready, true),
        ] {
            let actual = CatalogBaselineState::from_metadata(row);
            assert_eq!(actual, state);
            assert_eq!(actual.permits_new_configuration(), allowed);
        }
    }
}
