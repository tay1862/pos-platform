ALTER TABLE pos.device_sessions
    ADD COLUMN access_token_hash bytea CHECK (octet_length(access_token_hash) = 32),
    ADD COLUMN access_expires_at timestamptz,
    ADD COLUMN issued_auth_version bigint CHECK (issued_auth_version >= 1),
    ADD COLUMN rotated_at timestamptz,
    ADD CHECK (
        (access_token_hash IS NULL) = (access_expires_at IS NULL)
        AND (access_token_hash IS NULL) = (issued_auth_version IS NULL)
        AND (access_expires_at IS NULL OR access_expires_at <= expires_at)
    );
CREATE UNIQUE INDEX device_sessions_access_token ON pos.device_sessions (access_token_hash)
    WHERE access_token_hash IS NOT NULL;
CREATE INDEX device_sessions_refresh_family ON pos.device_sessions (tenant_id, store_id, device_id, family_id);

CREATE TABLE pos_private.device_auth_peer_limits (
    subject_hash bytea PRIMARY KEY CHECK (octet_length(subject_hash) = 32),
    attempts integer NOT NULL CHECK (attempts > 0),
    window_end timestamptz NOT NULL
);
REVOKE ALL ON pos_private.device_auth_peer_limits FROM PUBLIC;
GRANT SELECT, INSERT, UPDATE ON pos_private.device_auth_peer_limits TO pos_device_auth;

-- The trusted auth login works before a user session exists. Its grants are limited
-- to identity facts and the rows it needs to authenticate or revoke a device.
GRANT SELECT (id, status) ON pos.users TO pos_device_auth;
GRANT SELECT (id, status) ON pos.tenants TO pos_device_auth;
GRANT SELECT (tenant_id, id, status) ON pos.stores TO pos_device_auth;
GRANT SELECT (tenant_id, id, user_id, role, status, auth_version) ON pos.memberships TO pos_device_auth;
GRANT SELECT (tenant_id, store_id, membership_id) ON pos.store_memberships TO pos_device_auth;
GRANT SELECT ON pos.activation_codes, pos.employee_credentials, pos.devices, pos.device_sessions TO pos_device_auth;
GRANT UPDATE (used_at) ON pos.activation_codes TO pos_device_auth;
GRANT UPDATE (failed_attempts, locked_until) ON pos.employee_credentials TO pos_device_auth;
GRANT UPDATE (last_seen_at) ON pos.devices TO pos_device_auth;
GRANT UPDATE (rotated_at, revoked_at) ON pos.device_sessions TO pos_device_auth;
GRANT INSERT ON pos.devices, pos.device_sessions TO pos_device_auth;
GRANT INSERT (tenant_id, id, store_id, actor_id, device_id, action, target_type, target_id, request_id)
    ON pos.audit_events TO pos_device_auth;

CREATE POLICY device_auth_read ON pos.tenants FOR SELECT TO pos_device_auth USING (true);
CREATE POLICY device_auth_read ON pos.stores FOR SELECT TO pos_device_auth USING (true);
CREATE POLICY device_auth_read ON pos.memberships FOR SELECT TO pos_device_auth USING (true);
CREATE POLICY device_auth_read ON pos.store_memberships FOR SELECT TO pos_device_auth USING (true);
CREATE POLICY device_auth_codes ON pos.activation_codes TO pos_device_auth USING (true) WITH CHECK (true);
CREATE POLICY device_auth_pins ON pos.employee_credentials TO pos_device_auth USING (true) WITH CHECK (true);
CREATE POLICY device_auth_devices ON pos.devices TO pos_device_auth USING (true) WITH CHECK (true);
CREATE POLICY device_auth_sessions ON pos.device_sessions TO pos_device_auth USING (true) WITH CHECK (true);
CREATE POLICY device_auth_audit ON pos.audit_events FOR INSERT TO pos_device_auth
    WITH CHECK (store_id IS NOT NULL AND device_id IS NOT NULL AND actor_id IS NOT NULL);
