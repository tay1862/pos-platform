-- Existing short-lived web sessions retain their original access-only lifetime.
CREATE TABLE pos_private.owner_web_families (
    id uuid PRIMARY KEY,
    user_id uuid NOT NULL REFERENCES pos.owner_credentials(user_id) ON DELETE RESTRICT,
    tenant_id uuid,
    store_id uuid,
    created_at timestamptz NOT NULL DEFAULT now(),
    expires_at timestamptz NOT NULL CHECK (expires_at > created_at),
    revoked_at timestamptz,
    UNIQUE (id, user_id),
    FOREIGN KEY (tenant_id, store_id) REFERENCES pos.stores(tenant_id, id) ON DELETE RESTRICT,
    CHECK ((tenant_id IS NULL) = (store_id IS NULL))
);
CREATE INDEX owner_web_families_expiry ON pos_private.owner_web_families (expires_at);
CREATE INDEX owner_web_families_user ON pos_private.owner_web_families (user_id);
CREATE INDEX owner_web_families_store ON pos_private.owner_web_families (tenant_id, store_id);

ALTER TABLE pos_private.owner_web_sessions
    ADD COLUMN family_id uuid,
    ADD COLUMN refresh_hash bytea CHECK (octet_length(refresh_hash) = 32),
    ADD COLUMN rotated_at timestamptz,
    ADD CONSTRAINT owner_web_session_family_fk FOREIGN KEY (family_id, user_id)
        REFERENCES pos_private.owner_web_families(id, user_id) ON DELETE RESTRICT,
    ADD CHECK ((family_id IS NULL) = (refresh_hash IS NULL) AND (family_id IS NOT NULL OR rotated_at IS NULL));
CREATE UNIQUE INDEX owner_web_refresh_hash ON pos_private.owner_web_sessions (refresh_hash)
    WHERE refresh_hash IS NOT NULL;
CREATE INDEX owner_web_sessions_family ON pos_private.owner_web_sessions (family_id, user_id);

ALTER TABLE pos_private.owner_auth_events ALTER COLUMN occurred_at SET DEFAULT clock_timestamp();
ALTER TABLE pos_private.owner_auth_events DROP CONSTRAINT owner_auth_events_action_check;
ALTER TABLE pos_private.owner_auth_events ADD CONSTRAINT owner_auth_events_action_check
    CHECK (action IN ('PASSKEY_ENROLLED', 'SIGNED_IN', 'SIGNED_OUT', 'SESSION_ROTATED', 'REFRESH_REUSED', 'STORE_SELECTED'));

REVOKE ALL ON pos_private.owner_web_families FROM PUBLIC;
GRANT SELECT, INSERT (id, user_id, expires_at) ON pos_private.owner_web_families TO pos_owner_auth;
GRANT UPDATE (tenant_id, store_id, revoked_at) ON pos_private.owner_web_families TO pos_owner_auth;
GRANT UPDATE (rotated_at) ON pos_private.owner_web_sessions TO pos_owner_auth;

GRANT CREATE ON SCHEMA pos_private TO pos_scope_reader;

CREATE FUNCTION pos_private.owner_store_scope(account uuid, requested_tenant uuid, requested_store uuid)
RETURNS TABLE(membership_id uuid, permission_epoch bigint)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
    SELECT m.id, m.auth_version
    FROM pos.memberships m
    JOIN pos.users u ON u.id = m.user_id AND u.status = 'ACTIVE'
    JOIN pos.tenants t ON t.id = m.tenant_id AND t.status = 'ACTIVE'
    JOIN pos.store_memberships a ON a.tenant_id = m.tenant_id AND a.membership_id = m.id
    JOIN pos.stores s ON s.tenant_id = a.tenant_id AND s.id = a.store_id AND s.status = 'ACTIVE'
    WHERE m.user_id = account AND m.role = 'OWNER' AND m.status = 'ACTIVE'
      AND m.tenant_id = requested_tenant AND s.id = requested_store;
$$;

REVOKE ALL ON FUNCTION pos_private.owner_store_scope(uuid, uuid, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION pos_private.owner_store_scope(uuid, uuid, uuid) TO pos_owner_auth;
ALTER FUNCTION pos_private.owner_store_scope(uuid, uuid, uuid) OWNER TO pos_scope_reader;
REVOKE CREATE ON SCHEMA pos_private FROM pos_scope_reader;
