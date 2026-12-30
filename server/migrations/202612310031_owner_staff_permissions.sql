-- Selected-store Staff permission overrides. Tenant-wide defaults remain read-only.
GRANT SELECT (auth_version) ON pos.memberships TO pos_owner_auth;
GRANT SELECT (tenant_id,id,membership_id,store_id,permission_key,allowed,amount_limit)
    ON pos.employee_permissions TO pos_owner_auth;
GRANT INSERT (tenant_id,id,membership_id,store_id,permission_key,allowed,amount_limit),
    DELETE ON pos.employee_permissions TO pos_owner_auth;

CREATE POLICY owner_staff_permission_read ON pos.employee_permissions FOR SELECT TO pos_owner_auth USING (
    EXISTS (SELECT 1 FROM pos_private.owner_device_request_scope() s
        JOIN pos.store_memberships a ON (a.tenant_id,a.store_id)=(s.tenant_id,s.store_id)
        JOIN pos.memberships m ON (m.tenant_id,m.id)=(a.tenant_id,a.membership_id)
        WHERE (a.tenant_id,a.membership_id)=(employee_permissions.tenant_id,employee_permissions.membership_id)
        AND m.role='STAFF' AND (employee_permissions.store_id=s.store_id OR employee_permissions.store_id IS NULL))
);
CREATE POLICY owner_staff_permission_insert ON pos.employee_permissions FOR INSERT TO pos_owner_auth WITH CHECK (
    EXISTS (SELECT 1 FROM pos_private.owner_device_request_scope() s
        JOIN pos.memberships m ON m.tenant_id=s.tenant_id
        WHERE (m.tenant_id,m.id)=(employee_permissions.tenant_id,employee_permissions.membership_id)
        AND m.role='STAFF' AND m.status='ACTIVE'
        AND (s.tenant_id,s.store_id)=(employee_permissions.tenant_id,employee_permissions.store_id)
        AND s.recent_mfa AND pos_private.employee_single_store(s.tenant_id,s.store_id,m.id))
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
CREATE POLICY owner_staff_permission_delete ON pos.employee_permissions FOR DELETE TO pos_owner_auth USING (
    EXISTS (SELECT 1 FROM pos_private.owner_device_request_scope() s
        JOIN pos.memberships m ON m.tenant_id=s.tenant_id
        WHERE (m.tenant_id,m.id)=(employee_permissions.tenant_id,employee_permissions.membership_id)
        AND m.role='STAFF' AND m.status='ACTIVE'
        AND (s.tenant_id,s.store_id)=(employee_permissions.tenant_id,employee_permissions.store_id)
        AND s.recent_mfa AND pos_private.employee_single_store(s.tenant_id,s.store_id,m.id))
);
CREATE POLICY owner_permission_command_read ON pos.processed_commands FOR SELECT TO pos_owner_auth USING (
    action='EMPLOYEE_PERMISSIONS_UPDATED' AND EXISTS (
        SELECT 1 FROM pos_private.owner_device_request_scope() s
        WHERE (s.tenant_id,s.store_id,s.membership_id)=(processed_commands.tenant_id,processed_commands.store_id,processed_commands.actor_id)
        AND s.recent_mfa)
);
CREATE POLICY owner_permission_command_write ON pos.processed_commands FOR INSERT TO pos_owner_auth WITH CHECK (
    action='EMPLOYEE_PERMISSIONS_UPDATED' AND EXISTS (
        SELECT 1 FROM pos_private.owner_device_request_scope() s
        WHERE (s.tenant_id,s.store_id,s.membership_id)=(processed_commands.tenant_id,processed_commands.store_id,processed_commands.actor_id)
        AND s.recent_mfa)
);
CREATE POLICY owner_permission_audit ON pos.audit_events FOR INSERT TO pos_owner_auth WITH CHECK (
    action='EMPLOYEE_PERMISSIONS_UPDATED' AND target_type='EMPLOYEE' AND EXISTS (
        SELECT 1 FROM pos_private.owner_device_request_scope() s
        WHERE (s.tenant_id,s.store_id,s.membership_id)=(audit_events.tenant_id,audit_events.store_id,audit_events.actor_id)
        AND s.recent_mfa)
);
