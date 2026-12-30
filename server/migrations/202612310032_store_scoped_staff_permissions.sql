-- A branch-specific override may be edited for Staff assigned to several stores.
-- Tenant-wide employee status/name and tenant-wide grants remain unchanged.
-- The authority epoch is membership-wide, so all current tokens revalidate;
-- other branches' grants are not modified.

-- The isolated migration-owned helper locks only an active Staff membership
-- assigned to the authenticated Owner's current branch. It exposes no user
-- credentials, grants or other stores. The application login gains no broader
-- membership UPDATE policy (in particular no multi-store status/name updates).
CREATE POLICY lock_owner_staff_assignment ON pos.store_memberships FOR SELECT TO pos_migrator USING (
    EXISTS (SELECT 1 FROM pos_private.owner_device_request_scope() s
       WHERE (s.tenant_id,s.store_id)=(store_memberships.tenant_id,store_memberships.store_id)
       AND s.recent_mfa)
);
CREATE POLICY lock_owner_staff_read ON pos.memberships FOR SELECT TO pos_migrator USING (
    role='STAFF' AND status='ACTIVE' AND EXISTS (
        SELECT 1 FROM pos_private.owner_device_request_scope() s
        JOIN pos.store_memberships a ON (a.tenant_id,a.store_id)=(s.tenant_id,s.store_id)
        WHERE (a.tenant_id,a.membership_id)=(memberships.tenant_id,memberships.id) AND s.recent_mfa)
);
CREATE POLICY lock_owner_staff_row ON pos.memberships FOR UPDATE TO pos_migrator USING (
    role='STAFF' AND status='ACTIVE' AND EXISTS (
        SELECT 1 FROM pos_private.owner_device_request_scope() s
        JOIN pos.store_memberships a ON (a.tenant_id,a.store_id)=(s.tenant_id,s.store_id)
        WHERE (a.tenant_id,a.membership_id)=(memberships.tenant_id,memberships.id) AND s.recent_mfa)
) WITH CHECK (
    role='STAFF' AND status='ACTIVE' AND EXISTS (
        SELECT 1 FROM pos_private.owner_device_request_scope() s
        JOIN pos.store_memberships a ON (a.tenant_id,a.store_id)=(s.tenant_id,s.store_id)
        WHERE (a.tenant_id,a.membership_id)=(memberships.tenant_id,memberships.id) AND s.recent_mfa)
);
CREATE FUNCTION pos_private.lock_owner_staff_permission_target(target_member uuid)
RETURNS bigint
LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $$
    SELECT m.auth_version
    FROM pos_private.owner_device_request_scope() s
    JOIN pos.store_memberships a ON (a.tenant_id,a.store_id)=(s.tenant_id,s.store_id)
    JOIN pos.memberships m ON (m.tenant_id,m.id)=(a.tenant_id,a.membership_id)
    WHERE m.id=target_member AND m.role='STAFF' AND m.status='ACTIVE' AND s.recent_mfa
    FOR UPDATE OF m
$$;
REVOKE ALL ON FUNCTION pos_private.lock_owner_staff_permission_target(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION pos_private.lock_owner_staff_permission_target(uuid) TO pos_owner_auth;

-- Restrict writes to the authoritative selected branch and assigned target,
-- regardless of the number of assignments. Never alter inherited grants.
ALTER POLICY owner_staff_permission_insert ON pos.employee_permissions WITH CHECK (
    EXISTS (SELECT 1 FROM pos_private.owner_device_request_scope() s
        JOIN pos.store_memberships a ON (a.tenant_id,a.store_id)=(s.tenant_id,s.store_id)
        JOIN pos.memberships m ON (m.tenant_id,m.id)=(a.tenant_id,a.membership_id)
        WHERE (m.tenant_id,m.id)=(employee_permissions.tenant_id,employee_permissions.membership_id)
        AND m.role='STAFF' AND m.status='ACTIVE'
        AND (s.tenant_id,s.store_id)=(employee_permissions.tenant_id,employee_permissions.store_id)
        AND s.recent_mfa)
    AND permission_key IN (
        'ticket.read_all','ticket.create','ticket.append','ticket.rename','ticket.merge',
        'ticket.cancel_waiting','ticket.cancel_started','ticket.bill_request','production.serve',
        'discount.apply','payment.collect','receipt.read','receipt.reprint','shift.open','shift.close',
        'shift.cash_move','shift.expected_cash.read','catalog.read','catalog.availability.write',
        'printer.use','report.read','report.export')
    AND (amount_limit IS NULL OR (allowed AND amount_limit BETWEEN 0 AND 9007199254740991
        AND permission_key IN ('ticket.cancel_waiting','ticket.cancel_started','discount.apply',
            'payment.collect','shift.cash_move')))
);
ALTER POLICY owner_staff_permission_delete ON pos.employee_permissions USING (
    EXISTS (SELECT 1 FROM pos_private.owner_device_request_scope() s
        JOIN pos.store_memberships a ON (a.tenant_id,a.store_id)=(s.tenant_id,s.store_id)
        JOIN pos.memberships m ON (m.tenant_id,m.id)=(a.tenant_id,a.membership_id)
        WHERE (m.tenant_id,m.id)=(employee_permissions.tenant_id,employee_permissions.membership_id)
        AND m.role='STAFF' AND m.status='ACTIVE'
        AND (s.tenant_id,s.store_id)=(employee_permissions.tenant_id,employee_permissions.store_id)
        AND s.recent_mfa)
);
