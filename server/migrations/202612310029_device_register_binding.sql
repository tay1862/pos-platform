-- Owner register assignment is distinct from device login, revocation and PIN.
ALTER TABLE pos.devices
    ADD COLUMN register_binding_version bigint NOT NULL DEFAULT 1
    CHECK (register_binding_version BETWEEN 1 AND 9007199254740991);

CREATE FUNCTION pos_private.version_device_register_binding() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF NEW.register_binding_version IS DISTINCT FROM OLD.register_binding_version THEN
        RAISE EXCEPTION 'Device register binding version is derived' USING ERRCODE = '55000';
    END IF;
    IF NEW.register_id IS DISTINCT FROM OLD.register_id THEN
        NEW.register_binding_version := OLD.register_binding_version + 1;
    END IF;
    RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION pos_private.version_device_register_binding() FROM PUBLIC;
CREATE TRIGGER device_register_binding_version BEFORE UPDATE OF register_id, register_binding_version
    ON pos.devices FOR EACH ROW EXECUTE FUNCTION pos_private.version_device_register_binding();

-- Existing scoped SELECT policies remain. Only the binding column is writable
-- by the scoped runtime, with an additional Owner-only restrictive policy.
GRANT CREATE ON SCHEMA pos_private TO pos_scope_reader;
CREATE FUNCTION pos_private.is_current_register_owner(row_tenant uuid, row_store uuid)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
    SELECT pos_private.can_access(row_tenant,row_store,false) AND EXISTS (
        SELECT 1 FROM pos.memberships m
        WHERE m.tenant_id=row_tenant AND m.id=pos_private.scope_uuid('app.membership_id')
          AND m.user_id=pos_private.scope_uuid('app.user_id')
          AND m.role='OWNER' AND m.status='ACTIVE'
    )
$$;
REVOKE ALL ON FUNCTION pos_private.is_current_register_owner(uuid,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION pos_private.is_current_register_owner(uuid,uuid) TO pos_runtime;
ALTER FUNCTION pos_private.is_current_register_owner(uuid,uuid) OWNER TO pos_scope_reader;
REVOKE CREATE ON SCHEMA pos_private FROM pos_scope_reader;

GRANT UPDATE (register_id) ON pos.devices TO pos_runtime;
GRANT SELECT (register_id, register_binding_version) ON pos.devices TO pos_owner_auth;
CREATE POLICY runtime_owner_device_register_binding ON pos.devices AS RESTRICTIVE FOR UPDATE TO pos_runtime
    USING (pos_private.is_current_register_owner(tenant_id,store_id))
    WITH CHECK (
        pos_private.is_current_register_owner(tenant_id,store_id)
        AND status='ACTIVE'
        AND EXISTS (SELECT 1 FROM pos.memberships m
            WHERE (m.tenant_id,m.id)=(devices.tenant_id,devices.membership_id) AND m.role='STAFF' AND m.status='ACTIVE')
        AND (register_id IS NULL OR EXISTS (SELECT 1 FROM pos.registers r
            WHERE (r.tenant_id,r.store_id,r.id)=(devices.tenant_id,devices.store_id,devices.register_id) AND r.active))
        AND NOT EXISTS (SELECT 1 FROM pos.checkout_sessions c
            WHERE (c.tenant_id,c.store_id,c.actor_id)=(devices.tenant_id,devices.store_id,devices.membership_id)
            AND (c.status IN ('ACTIVE','REVIEW') OR c.funds_review))
    );
