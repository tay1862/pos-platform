CREATE FUNCTION pos_private.owner_device_scope(access_hash bytea)
RETURNS TABLE(tenant_id uuid, store_id uuid, membership_id uuid, recent_mfa boolean)
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT f.tenant_id, f.store_id, scope.membership_id,
           f.created_at > statement_timestamp() - INTERVAL '5 minutes'
    FROM pos_private.owner_web_sessions s
    JOIN pos_private.owner_web_families f ON f.id = s.family_id
    JOIN pos.owner_credentials c ON c.user_id = s.user_id AND c.credential_version = s.credential_version
    JOIN LATERAL pos_private.owner_store_scope(s.user_id, f.tenant_id, f.store_id) scope ON true
    WHERE s.token_hash = access_hash AND s.revoked_at IS NULL AND s.rotated_at IS NULL
      AND f.revoked_at IS NULL AND f.expires_at > statement_timestamp()
      AND s.expires_at > statement_timestamp();
$$;

CREATE FUNCTION pos_private.owner_device_request_scope()
RETURNS TABLE(tenant_id uuid, store_id uuid, membership_id uuid, recent_mfa boolean)
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT scope.tenant_id, scope.store_id, scope.membership_id, scope.recent_mfa
    FROM pos_private.owner_device_scope(CASE
        WHEN current_setting('app.owner_session_digest', true) ~ '^[0-9a-f]{64}$'
        THEN decode(current_setting('app.owner_session_digest', true), 'hex') END) AS scope;
$$;

REVOKE ALL ON FUNCTION pos_private.owner_device_scope(bytea), pos_private.owner_device_request_scope() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION pos_private.owner_device_scope(bytea), pos_private.owner_device_request_scope() TO pos_owner_auth;

GRANT SELECT (tenant_id, store_id, id, membership_id, name, platform, status) ON pos.devices TO pos_owner_auth;
GRANT SELECT (tenant_id, store_id, device_id, revoked_at) ON pos.device_sessions TO pos_owner_auth;
GRANT SELECT (tenant_id, id, user_id, status, role) ON pos.memberships TO pos_owner_auth;
GRANT SELECT (tenant_id, store_id, membership_id) ON pos.store_memberships TO pos_owner_auth;
GRANT SELECT (tenant_id, membership_id) ON pos.employee_credentials TO pos_owner_auth;
GRANT INSERT (tenant_id, store_id, id, membership_id, token_hash, expires_at) ON pos.activation_codes TO pos_owner_auth;
GRANT UPDATE (status, revoked_at) ON pos.devices TO pos_owner_auth;
GRANT UPDATE (revoked_at) ON pos.device_sessions TO pos_owner_auth;
GRANT INSERT (tenant_id, id, store_id, actor_id, action, target_type, target_id, request_id) ON pos.audit_events TO pos_owner_auth;

CREATE POLICY owner_device_read ON pos.devices FOR SELECT TO pos_owner_auth USING (
    EXISTS (SELECT 1 FROM pos_private.owner_device_request_scope() s
        WHERE s.tenant_id = devices.tenant_id AND s.store_id = devices.store_id)
);
CREATE POLICY owner_device_revoke ON pos.devices FOR UPDATE TO pos_owner_auth USING (
    EXISTS (SELECT 1 FROM pos_private.owner_device_request_scope() s
        WHERE s.tenant_id = devices.tenant_id AND s.store_id = devices.store_id AND s.recent_mfa)
) WITH CHECK (status = 'REVOKED' AND revoked_at IS NOT NULL AND EXISTS (
    SELECT 1 FROM pos_private.owner_device_request_scope() s
        WHERE s.tenant_id = devices.tenant_id AND s.store_id = devices.store_id AND s.recent_mfa)
);
CREATE POLICY owner_device_session_read ON pos.device_sessions FOR SELECT TO pos_owner_auth USING (
    EXISTS (SELECT 1 FROM pos_private.owner_device_request_scope() s
        WHERE s.tenant_id = device_sessions.tenant_id AND s.store_id = device_sessions.store_id AND s.recent_mfa)
);
CREATE POLICY owner_device_session_revoke ON pos.device_sessions FOR UPDATE TO pos_owner_auth USING (
    EXISTS (SELECT 1 FROM pos_private.owner_device_request_scope() s
        WHERE s.tenant_id = device_sessions.tenant_id AND s.store_id = device_sessions.store_id AND s.recent_mfa)
) WITH CHECK (revoked_at IS NOT NULL AND EXISTS (
    SELECT 1 FROM pos_private.owner_device_request_scope() s
        WHERE s.tenant_id = device_sessions.tenant_id AND s.store_id = device_sessions.store_id AND s.recent_mfa)
);
CREATE POLICY owner_device_member_read ON pos.memberships FOR SELECT TO pos_owner_auth USING (
    EXISTS (SELECT 1 FROM pos_private.owner_device_request_scope() s
        WHERE s.tenant_id = memberships.tenant_id AND s.recent_mfa)
);
CREATE POLICY owner_device_assignment_read ON pos.store_memberships FOR SELECT TO pos_owner_auth USING (
    EXISTS (SELECT 1 FROM pos_private.owner_device_request_scope() s
        WHERE s.tenant_id = store_memberships.tenant_id AND s.store_id = store_memberships.store_id AND s.recent_mfa)
);
CREATE POLICY owner_device_pin_presence ON pos.employee_credentials FOR SELECT TO pos_owner_auth USING (
    EXISTS (SELECT 1 FROM pos_private.owner_device_request_scope() s
        WHERE s.tenant_id = employee_credentials.tenant_id AND s.recent_mfa)
);
CREATE POLICY owner_device_code_issue ON pos.activation_codes FOR INSERT TO pos_owner_auth WITH CHECK (
    EXISTS (SELECT 1 FROM pos_private.owner_device_request_scope() s
        WHERE s.tenant_id = activation_codes.tenant_id AND s.store_id = activation_codes.store_id AND s.recent_mfa)
);
CREATE POLICY owner_device_audit ON pos.audit_events FOR INSERT TO pos_owner_auth WITH CHECK (
    EXISTS (SELECT 1 FROM pos_private.owner_device_request_scope() s WHERE s.tenant_id = audit_events.tenant_id
        AND s.store_id = audit_events.store_id AND s.membership_id = audit_events.actor_id AND s.recent_mfa)
    AND action IN ('DEVICE_ACTIVATION_ISSUED', 'DEVICE_REVOKED')
);
