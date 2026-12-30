//! Server-side policy for the Master Blueprint section 5.1 capability matrix.

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Role {
    Owner,
    Staff,
    Kitchen,
}

impl Role {
    pub fn from_key(key: &str) -> Option<Self> {
        match key {
            "OWNER" => Some(Self::Owner),
            "STAFF" => Some(Self::Staff),
            "KITCHEN" => Some(Self::Kitchen),
            _ => None,
        }
    }
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Capability {
    TicketReadAll,
    TicketCreate,
    TicketAppend,
    TicketRename,
    TicketMerge,
    TicketSplit,
    TicketCancelWaiting,
    TicketCancelStarted,
    TicketBillRequest,
    ProductionServe,
    TicketVoid,
    DiscountApply,
    PaymentCollect,
    ReceiptRead,
    ReceiptReprint,
    PaymentRefund,
    ShiftOpen,
    ShiftClose,
    ShiftCashMove,
    ShiftExpectedCashRead,
    ProductionRead,
    ProductionStart,
    ProductionReady,
    ProductionRecall,
    CatalogRead,
    CatalogAvailabilityWrite,
    CatalogWrite,
    StationManage,
    RoutingManage,
    PrinterUse,
    PrinterManage,
    PrinterRetryUnknown,
    EmployeeManage,
    DeviceRevoke,
    PermissionManage,
    ReportRead,
    ReportExport,
    AuditRead,
    SettingsManage,
    ModuleManage,
}

#[derive(Clone, Copy)]
enum StaffRule {
    Default,
    Grant,
    Approval,
    Denied,
}

#[derive(Clone, Copy)]
enum KitchenRule {
    Station,
    Slip,
    Denied,
}

impl Capability {
    pub const ALL: [Self; 40] = [
        Self::TicketReadAll,
        Self::TicketCreate,
        Self::TicketAppend,
        Self::TicketRename,
        Self::TicketMerge,
        Self::TicketSplit,
        Self::TicketCancelWaiting,
        Self::TicketCancelStarted,
        Self::TicketBillRequest,
        Self::ProductionServe,
        Self::TicketVoid,
        Self::DiscountApply,
        Self::PaymentCollect,
        Self::ReceiptRead,
        Self::ReceiptReprint,
        Self::PaymentRefund,
        Self::ShiftOpen,
        Self::ShiftClose,
        Self::ShiftCashMove,
        Self::ShiftExpectedCashRead,
        Self::ProductionRead,
        Self::ProductionStart,
        Self::ProductionReady,
        Self::ProductionRecall,
        Self::CatalogRead,
        Self::CatalogAvailabilityWrite,
        Self::CatalogWrite,
        Self::StationManage,
        Self::RoutingManage,
        Self::PrinterUse,
        Self::PrinterManage,
        Self::PrinterRetryUnknown,
        Self::EmployeeManage,
        Self::DeviceRevoke,
        Self::PermissionManage,
        Self::ReportRead,
        Self::ReportExport,
        Self::AuditRead,
        Self::SettingsManage,
        Self::ModuleManage,
    ];

    pub fn from_key(key: &str) -> Option<Self> {
        Self::ALL
            .into_iter()
            .find(|capability| capability.key() == key)
    }

    pub fn key(self) -> &'static str {
        self.rule().0
    }

    /// Only Staff defaults, optional grants and approval-gated capabilities
    /// can be configured. An override never changes the underlying role.
    pub fn is_staff_configurable(self) -> bool {
        !matches!(self.rule().1, StaffRule::Denied)
    }

    /// Only monetary actions that evaluate an amount may carry a limit.
    pub fn supports_staff_amount_limit(self) -> bool {
        matches!(
            self,
            Self::TicketCancelWaiting
                | Self::TicketCancelStarted
                | Self::DiscountApply
                | Self::PaymentCollect
                | Self::ShiftCashMove
        )
    }

    fn rule(self) -> (&'static str, StaffRule, KitchenRule) {
        use KitchenRule as Kitchen;
        use StaffRule as Staff;
        match self {
            Self::TicketReadAll => ("ticket.read_all", Staff::Default, Kitchen::Denied),
            Self::TicketCreate => ("ticket.create", Staff::Default, Kitchen::Denied),
            Self::TicketAppend => ("ticket.append", Staff::Default, Kitchen::Denied),
            Self::TicketRename => ("ticket.rename", Staff::Default, Kitchen::Denied),
            Self::TicketMerge => ("ticket.merge", Staff::Default, Kitchen::Denied),
            Self::TicketSplit => ("ticket.split", Staff::Denied, Kitchen::Denied),
            Self::TicketCancelWaiting => ("ticket.cancel_waiting", Staff::Default, Kitchen::Denied),
            Self::TicketCancelStarted => {
                ("ticket.cancel_started", Staff::Approval, Kitchen::Denied)
            }
            Self::TicketBillRequest => ("ticket.bill_request", Staff::Default, Kitchen::Denied),
            Self::ProductionServe => ("production.serve", Staff::Default, Kitchen::Denied),
            Self::TicketVoid => ("ticket.void", Staff::Denied, Kitchen::Denied),
            Self::DiscountApply => ("discount.apply", Staff::Grant, Kitchen::Denied),
            Self::PaymentCollect => ("payment.collect", Staff::Grant, Kitchen::Denied),
            Self::ReceiptRead => ("receipt.read", Staff::Grant, Kitchen::Denied),
            Self::ReceiptReprint => ("receipt.reprint", Staff::Grant, Kitchen::Denied),
            Self::PaymentRefund => ("payment.refund", Staff::Denied, Kitchen::Denied),
            Self::ShiftOpen => ("shift.open", Staff::Grant, Kitchen::Denied),
            Self::ShiftClose => ("shift.close", Staff::Grant, Kitchen::Denied),
            Self::ShiftCashMove => ("shift.cash_move", Staff::Grant, Kitchen::Denied),
            Self::ShiftExpectedCashRead => {
                ("shift.expected_cash.read", Staff::Grant, Kitchen::Denied)
            }
            Self::ProductionRead => ("production.read", Staff::Denied, Kitchen::Station),
            Self::ProductionStart => ("production.start", Staff::Denied, Kitchen::Station),
            Self::ProductionReady => ("production.ready", Staff::Denied, Kitchen::Station),
            Self::ProductionRecall => ("production.recall", Staff::Denied, Kitchen::Station),
            Self::CatalogRead => ("catalog.read", Staff::Default, Kitchen::Denied),
            Self::CatalogAvailabilityWrite => {
                ("catalog.availability.write", Staff::Grant, Kitchen::Denied)
            }
            Self::CatalogWrite => ("catalog.write", Staff::Denied, Kitchen::Denied),
            Self::StationManage => ("station.manage", Staff::Denied, Kitchen::Denied),
            Self::RoutingManage => ("routing.manage", Staff::Denied, Kitchen::Denied),
            Self::PrinterUse => ("printer.use", Staff::Grant, Kitchen::Slip),
            Self::PrinterManage => ("printer.manage", Staff::Denied, Kitchen::Denied),
            Self::PrinterRetryUnknown => ("printer.retry_unknown", Staff::Denied, Kitchen::Denied),
            Self::EmployeeManage => ("employee.manage", Staff::Denied, Kitchen::Denied),
            Self::DeviceRevoke => ("device.revoke", Staff::Denied, Kitchen::Denied),
            Self::PermissionManage => ("permission.manage", Staff::Denied, Kitchen::Denied),
            Self::ReportRead => ("report.read", Staff::Grant, Kitchen::Denied),
            Self::ReportExport => ("report.export", Staff::Grant, Kitchen::Denied),
            Self::AuditRead => ("audit.read", Staff::Denied, Kitchen::Denied),
            Self::SettingsManage => ("settings.manage", Staff::Denied, Kitchen::Denied),
            Self::ModuleManage => ("module.manage", Staff::Denied, Kitchen::Denied),
        }
    }
}

#[derive(Clone, Copy)]
pub struct Grant {
    pub capability: Capability,
    pub allowed: bool,
    pub amount_limit_lak: Option<i64>,
}

impl Grant {
    fn allows(self, amount_lak: Option<i64>) -> bool {
        self.allowed
            && self
                .amount_limit_lak
                .is_none_or(|limit| amount_lak.is_some_and(|amount| (0..=limit).contains(&amount)))
    }
}

#[derive(Clone, Copy)]
pub enum Resource {
    Store,
    Station {
        assigned: bool,
    },
    ProductionSlip {
        assigned: bool,
        dispatch_device: bool,
    },
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Decision {
    Allowed,
    PermissionDenied,
    StationDenied,
    OwnerApprovalRequired,
}

/// Evaluate a capability for the server-validated tenant and store.
/// Grant and resource facts must come from current assignments in that scope.
pub fn authorize(
    role: Role,
    capability: Capability,
    grant: Option<Grant>,
    resource: Resource,
    amount_lak: Option<i64>,
) -> Decision {
    let (_, staff, kitchen) = capability.rule();
    let grant = grant.filter(|grant| grant.capability == capability);
    match role {
        Role::Owner => Decision::Allowed,
        Role::Staff => match staff {
            StaffRule::Default if grant.is_none_or(|grant| grant.allows(amount_lak)) => {
                Decision::Allowed
            }
            StaffRule::Grant if grant.is_some_and(|grant| grant.allows(amount_lak)) => {
                Decision::Allowed
            }
            StaffRule::Approval if grant.is_none_or(|grant| grant.allows(amount_lak)) => {
                Decision::OwnerApprovalRequired
            }
            _ => Decision::PermissionDenied,
        },
        Role::Kitchen => match (kitchen, resource) {
            (KitchenRule::Denied, _) => Decision::PermissionDenied,
            (KitchenRule::Station, Resource::Station { assigned: true })
            | (
                KitchenRule::Slip,
                Resource::ProductionSlip {
                    assigned: true,
                    dispatch_device: true,
                },
            ) => Decision::Allowed,
            _ => Decision::StationDenied,
        },
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use Capability::*;
    use Decision::*;

    #[test]
    fn blueprint_roles_and_default_permissions() {
        assert_eq!(Role::from_key("OWNER"), Some(Role::Owner));
        assert_eq!(Role::from_key("STAFF"), Some(Role::Staff));
        assert_eq!(Role::from_key("KITCHEN"), Some(Role::Kitchen));
        assert_eq!(Role::from_key("MANAGER"), None);
        assert_eq!(Capability::from_key("tenant.impersonate"), None);

        let default_staff = [
            TicketReadAll,
            TicketCreate,
            TicketAppend,
            TicketRename,
            TicketMerge,
            TicketCancelWaiting,
            TicketBillRequest,
            ProductionServe,
            CatalogRead,
        ];
        let grantable = [
            DiscountApply,
            PaymentCollect,
            ReceiptRead,
            ReceiptReprint,
            ShiftOpen,
            ShiftClose,
            ShiftCashMove,
            ShiftExpectedCashRead,
            CatalogAvailabilityWrite,
            PrinterUse,
            ReportRead,
            ReportExport,
        ];
        let assigned_kitchen = [
            ProductionRead,
            ProductionStart,
            ProductionReady,
            ProductionRecall,
        ];

        for capability in Capability::ALL {
            assert_eq!(Capability::from_key(capability.key()), Some(capability));
            let expected_staff = if default_staff.contains(&capability) {
                Allowed
            } else if capability == TicketCancelStarted {
                OwnerApprovalRequired
            } else {
                PermissionDenied
            };
            let expected_granted = if grantable.contains(&capability) {
                Allowed
            } else {
                expected_staff
            };
            let granted = Grant {
                capability,
                allowed: true,
                amount_limit_lak: None,
            };
            let disabled = Grant {
                allowed: false,
                ..granted
            };
            let station = Resource::Station { assigned: true };
            let slip = Resource::ProductionSlip {
                assigned: true,
                dispatch_device: true,
            };
            assert_eq!(
                authorize(Role::Owner, capability, None, Resource::Store, None),
                Allowed
            );
            assert_eq!(
                authorize(Role::Staff, capability, None, Resource::Store, None),
                expected_staff,
                "staff default for {}",
                capability.key(),
            );
            assert_eq!(
                authorize(
                    Role::Staff,
                    capability,
                    Some(granted),
                    Resource::Store,
                    None
                ),
                expected_granted,
                "staff grant for {}",
                capability.key(),
            );
            assert_eq!(
                authorize(
                    Role::Staff,
                    capability,
                    Some(disabled),
                    Resource::Store,
                    None
                ),
                PermissionDenied,
                "staff denial for {}",
                capability.key(),
            );
            let expected_kitchen =
                if assigned_kitchen.contains(&capability) || capability == PrinterUse {
                    Allowed
                } else {
                    PermissionDenied
                };
            let resource = if capability == PrinterUse {
                slip
            } else {
                station
            };
            assert_eq!(
                authorize(Role::Kitchen, capability, Some(granted), resource, None),
                expected_kitchen,
                "kitchen decision for {}",
                capability.key(),
            );
            if expected_kitchen == Allowed {
                assert_eq!(
                    authorize(Role::Kitchen, capability, None, Resource::Store, None),
                    StationDenied
                );
            }
        }
    }

    #[test]
    fn amounts_and_station_dispatch_remain_bound_to_the_requested_operation() {
        let grant = Some(Grant {
            capability: PaymentCollect,
            allowed: true,
            amount_limit_lak: Some(50_000),
        });
        for (amount, decision) in [
            (Some(50_000), Allowed),
            (Some(50_001), PermissionDenied),
            (Some(-1), PermissionDenied),
            (None, PermissionDenied),
        ] {
            assert_eq!(
                authorize(Role::Staff, PaymentCollect, grant, Resource::Store, amount),
                decision
            );
        }
        assert_eq!(
            authorize(Role::Staff, DiscountApply, grant, Resource::Store, Some(1)),
            PermissionDenied
        );
        assert_eq!(
            authorize(
                Role::Kitchen,
                ProductionReady,
                None,
                Resource::Station { assigned: false },
                None
            ),
            StationDenied
        );
        assert_eq!(
            authorize(
                Role::Kitchen,
                PrinterUse,
                None,
                Resource::Station { assigned: true },
                None
            ),
            StationDenied
        );
        for (assigned, dispatch_device, decision) in [
            (false, false, StationDenied),
            (true, false, StationDenied),
            (false, true, StationDenied),
            (true, true, Allowed),
        ] {
            assert_eq!(
                authorize(
                    Role::Kitchen,
                    PrinterUse,
                    None,
                    Resource::ProductionSlip {
                        assigned,
                        dispatch_device
                    },
                    None
                ),
                decision
            );
        }
    }
}
