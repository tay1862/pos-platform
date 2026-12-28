-- Invalidate previously issued device authority when a grant or station
-- assignment changes. Only internal triggers may update the epoch here.
GRANT UPDATE (auth_version) ON pos.memberships TO pos_scope_reader;
CREATE POLICY authorization_epoch_update ON pos.memberships FOR UPDATE TO pos_scope_reader
    USING (true) WITH CHECK (true);

CREATE FUNCTION pos_private.advance_permission_epoch() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    old_tenant uuid;
    old_member uuid;
    new_tenant uuid;
    new_member uuid;
    affected record;
BEGIN
    IF TG_OP = 'UPDATE' AND OLD IS NOT DISTINCT FROM NEW THEN
        RETURN NULL;
    END IF;
    IF TG_OP <> 'INSERT' THEN
        old_tenant := OLD.tenant_id;
        old_member := OLD.membership_id;
    END IF;
    IF TG_OP <> 'DELETE' THEN
        new_tenant := NEW.tenant_id;
        new_member := NEW.membership_id;
    END IF;
    FOR affected IN
        SELECT DISTINCT v.tenant_id, v.membership_id
        FROM (VALUES (old_tenant, old_member), (new_tenant, new_member)) AS v(tenant_id, membership_id)
        WHERE v.membership_id IS NOT NULL
        ORDER BY v.tenant_id, v.membership_id
    LOOP
        UPDATE pos.memberships SET auth_version = auth_version + 1
        WHERE (tenant_id, id) = (affected.tenant_id, affected.membership_id);
    END LOOP;
    RETURN NULL;
END;
$$;

CREATE TRIGGER permission_grant_epoch AFTER INSERT OR UPDATE OR DELETE ON pos.employee_permissions
    FOR EACH ROW EXECUTE FUNCTION pos_private.advance_permission_epoch();
CREATE TRIGGER station_assignment_epoch AFTER INSERT OR UPDATE OR DELETE ON pos.station_members
    FOR EACH ROW EXECUTE FUNCTION pos_private.advance_permission_epoch();

REVOKE ALL ON FUNCTION pos_private.advance_permission_epoch() FROM PUBLIC;
GRANT CREATE ON SCHEMA pos_private TO pos_scope_reader;
ALTER FUNCTION pos_private.advance_permission_epoch() OWNER TO pos_scope_reader;
REVOKE CREATE ON SCHEMA pos_private FROM pos_scope_reader;
