-- Mutations of active owners serialize by user and by tenant. Updating a
-- private lock row also detects competing writes under stronger isolation.
CREATE TABLE pos_private.owner_change_locks (
    kind text NOT NULL CHECK (kind IN ('USER', 'TENANT')),
    subject_id uuid NOT NULL,
    PRIMARY KEY (kind, subject_id)
);
REVOKE ALL ON pos_private.owner_change_locks FROM PUBLIC;
GRANT SELECT, INSERT, UPDATE ON pos_private.owner_change_locks TO pos_scope_reader;

CREATE FUNCTION pos_private.lock_owner_change(lock_kind text, subject uuid) RETURNS void
LANGUAGE sql SET search_path = pg_catalog AS $$
    INSERT INTO pos_private.owner_change_locks (kind, subject_id) VALUES (lock_kind, subject)
    ON CONFLICT (kind, subject_id) DO UPDATE SET subject_id = EXCLUDED.subject_id;
$$;

CREATE FUNCTION pos_private.require_other_active_owner(tenant uuid, departing_user uuid) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pos.memberships m
        JOIN pos.users u ON u.id = m.user_id AND u.status = 'ACTIVE'
        WHERE m.tenant_id = tenant AND m.role = 'OWNER' AND m.status = 'ACTIVE'
          AND m.user_id <> departing_user
    ) THEN
        RAISE EXCEPTION 'The tenant must retain an active Owner'
            USING ERRCODE = '23514', CONSTRAINT = 'tenant_requires_active_owner';
    END IF;
END;
$$;

CREATE FUNCTION pos_private.protect_owner_membership() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    old_user uuid;
    new_user uuid;
    old_tenant uuid;
    new_tenant uuid;
    subject uuid;
BEGIN
    IF TG_OP <> 'INSERT' AND OLD.role = 'OWNER' AND OLD.status = 'ACTIVE' THEN
        old_user := OLD.user_id;
        old_tenant := OLD.tenant_id;
    END IF;
    IF TG_OP <> 'DELETE' AND NEW.role = 'OWNER' AND NEW.status = 'ACTIVE' THEN
        new_user := NEW.user_id;
        new_tenant := NEW.tenant_id;
    END IF;

    IF (old_user, old_tenant) IS DISTINCT FROM (new_user, new_tenant) THEN
        FOR subject IN SELECT DISTINCT item FROM unnest(ARRAY[old_user, new_user]) AS v(item)
                       WHERE item IS NOT NULL ORDER BY item
        LOOP
            PERFORM pos_private.lock_owner_change('USER', subject);
        END LOOP;
        FOR subject IN SELECT DISTINCT item FROM unnest(ARRAY[old_tenant, new_tenant]) AS v(item)
                       WHERE item IS NOT NULL ORDER BY item
        LOOP
            PERFORM pos_private.lock_owner_change('TENANT', subject);
        END LOOP;
        IF new_user IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM pos.users u WHERE u.id = new_user AND u.status = 'ACTIVE'
        ) THEN
            RAISE EXCEPTION 'An active Owner needs an active account'
                USING ERRCODE = '23514', CONSTRAINT = 'owner_requires_active_account';
        END IF;
        IF old_user IS NOT NULL AND EXISTS (
            SELECT 1 FROM pos.users u WHERE u.id = old_user AND u.status = 'ACTIVE'
        ) THEN
            PERFORM pos_private.require_other_active_owner(old_tenant, old_user);
        END IF;
    END IF;
    IF TG_OP = 'DELETE' THEN
        RETURN OLD;
    END IF;
    RETURN NEW;
END;
$$;

CREATE FUNCTION pos_private.protect_owner_account() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    tenant uuid;
BEGIN
    PERFORM pos_private.lock_owner_change('USER', OLD.id);
    IF OLD.status = 'ACTIVE' AND NEW.status <> 'ACTIVE' THEN
        FOR tenant IN SELECT m.tenant_id FROM pos.memberships m
                      WHERE m.user_id = OLD.id AND m.role = 'OWNER' AND m.status = 'ACTIVE'
                      ORDER BY m.tenant_id
        LOOP
            PERFORM pos_private.lock_owner_change('TENANT', tenant);
            PERFORM pos_private.require_other_active_owner(tenant, OLD.id);
        END LOOP;
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER protect_owner_membership
    BEFORE INSERT OR UPDATE OF tenant_id, user_id, role, status OR DELETE ON pos.memberships
    FOR EACH ROW EXECUTE FUNCTION pos_private.protect_owner_membership();
CREATE TRIGGER protect_owner_account BEFORE UPDATE OF status ON pos.users
    FOR EACH ROW WHEN (OLD.status IS DISTINCT FROM NEW.status)
    EXECUTE FUNCTION pos_private.protect_owner_account();

REVOKE ALL ON FUNCTION pos_private.lock_owner_change(text, uuid),
    pos_private.require_other_active_owner(uuid, uuid),
    pos_private.protect_owner_membership(), pos_private.protect_owner_account() FROM PUBLIC;
GRANT CREATE ON SCHEMA pos_private TO pos_scope_reader;
ALTER FUNCTION pos_private.lock_owner_change(text, uuid) OWNER TO pos_scope_reader;
ALTER FUNCTION pos_private.require_other_active_owner(uuid, uuid) OWNER TO pos_scope_reader;
ALTER FUNCTION pos_private.protect_owner_membership() OWNER TO pos_scope_reader;
ALTER FUNCTION pos_private.protect_owner_account() OWNER TO pos_scope_reader;
REVOKE CREATE ON SCHEMA pos_private FROM pos_scope_reader;
