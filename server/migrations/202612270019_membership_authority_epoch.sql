-- Permission-only changes permit safely rotating a native session to the new
-- role and epoch. Disabling or replacing the member invalidates the session.
ALTER TABLE pos.memberships
    ADD COLUMN session_epoch_floor bigint NOT NULL DEFAULT 1,
    ADD CONSTRAINT membership_session_epoch_floor
        CHECK (session_epoch_floor >= 1 AND session_epoch_floor <= auth_version);

GRANT SELECT (session_epoch_floor) ON pos.memberships TO pos_device_auth;

CREATE FUNCTION pos_private.advance_membership_identity_epoch() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF (NEW.role, NEW.status, NEW.user_id, NEW.tenant_id, NEW.id)
        IS DISTINCT FROM (OLD.role, OLD.status, OLD.user_id, OLD.tenant_id, OLD.id)
    THEN
        NEW.auth_version := GREATEST(NEW.auth_version, OLD.auth_version + 1);
        IF (NEW.status, NEW.user_id, NEW.tenant_id, NEW.id)
            IS DISTINCT FROM (OLD.status, OLD.user_id, OLD.tenant_id, OLD.id)
        THEN
            NEW.session_epoch_floor := NEW.auth_version;
        END IF;
    END IF;
    RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION pos_private.advance_membership_identity_epoch() FROM PUBLIC;
CREATE TRIGGER membership_identity_epoch
    BEFORE UPDATE OF role, status, user_id, tenant_id, id ON pos.memberships
    FOR EACH ROW EXECUTE FUNCTION pos_private.advance_membership_identity_epoch();
