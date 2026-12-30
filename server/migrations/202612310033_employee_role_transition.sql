-- Role changes preserve the immutable membership identity and all history.
-- Only already-disabled single-store Staff/Kitchen may change between these
-- two roles, after explicit removal of old grants and station assignments.
SET LOCAL ROLE pos_scope_reader;
GRANT EXECUTE ON FUNCTION pos_private.employee_single_store(uuid,uuid,uuid) TO pos_migrator;
RESET ROLE;

CREATE OR REPLACE FUNCTION pos_private.version_employee_management() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
BEGIN
    IF NEW.management_version IS DISTINCT FROM OLD.management_version THEN
        RAISE EXCEPTION 'Employee management version is derived' USING ERRCODE='55000';
    END IF;
    IF ROW(OLD.display_name,OLD.status,OLD.role) IS DISTINCT FROM ROW(NEW.display_name,NEW.status,NEW.role) THEN
        NEW.management_version:=OLD.management_version+1;
    END IF;
    RETURN NEW;
END
$$;
DROP TRIGGER employee_management_version ON pos.memberships;
CREATE TRIGGER employee_management_version BEFORE UPDATE OF display_name,status,role,management_version
    ON pos.memberships FOR EACH ROW EXECUTE FUNCTION pos_private.version_employee_management();

-- Privileges are limited to the existing offline trusted migration role;
-- owner-auth logins receive EXECUTE on one fixed operation, not UPDATE(role).
CREATE POLICY owner_role_transition_read ON pos.memberships FOR SELECT TO pos_migrator USING (
    role IN ('STAFF','KITCHEN') AND status='INACTIVE' AND EXISTS (
        SELECT 1 FROM pos_private.owner_device_request_scope() s
        WHERE s.tenant_id=memberships.tenant_id AND s.recent_mfa
        AND pos_private.employee_single_store(s.tenant_id,s.store_id,memberships.id))
);
CREATE POLICY owner_role_transition_update ON pos.memberships FOR UPDATE TO pos_migrator USING (
    role IN ('STAFF','KITCHEN') AND status='INACTIVE' AND EXISTS (
        SELECT 1 FROM pos_private.owner_device_request_scope() s
        WHERE s.tenant_id=memberships.tenant_id AND s.recent_mfa
        AND pos_private.employee_single_store(s.tenant_id,s.store_id,memberships.id))
) WITH CHECK (
    role IN ('STAFF','KITCHEN') AND status='INACTIVE' AND EXISTS (
        SELECT 1 FROM pos_private.owner_device_request_scope() s
        WHERE s.tenant_id=memberships.tenant_id AND s.recent_mfa
        AND pos_private.employee_single_store(s.tenant_id,s.store_id,memberships.id))
);
CREATE POLICY owner_role_transition_permission_read ON pos.employee_permissions FOR SELECT TO pos_migrator USING (
    EXISTS (SELECT 1 FROM pos_private.owner_device_request_scope() s
        WHERE s.tenant_id=employee_permissions.tenant_id AND s.recent_mfa
        AND (employee_permissions.store_id=s.store_id OR employee_permissions.store_id IS NULL)
        AND pos_private.employee_single_store(s.tenant_id,s.store_id,employee_permissions.membership_id))
);
CREATE POLICY owner_role_transition_station_read ON pos.station_members FOR SELECT TO pos_migrator USING (
    EXISTS (SELECT 1 FROM pos_private.owner_device_request_scope() s
        WHERE (s.tenant_id,s.store_id)=(station_members.tenant_id,station_members.store_id)
        AND s.recent_mfa AND pos_private.employee_single_store(s.tenant_id,s.store_id,station_members.membership_id))
);
CREATE FUNCTION pos_private.change_store_employee_role(target_member uuid, expected_version bigint, new_role text)
RETURNS bigint
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE
    scope record;
    current_member record;
    saved_version bigint;
BEGIN
    SELECT * INTO scope FROM pos_private.owner_device_request_scope();
    IF NOT FOUND OR NOT scope.recent_mfa THEN
        RAISE EXCEPTION 'Owner scope or recent MFA required' USING ERRCODE='42501';
    END IF;
    IF target_member IS NULL OR new_role IS NULL OR new_role NOT IN ('STAFF','KITCHEN')
        OR expected_version IS NULL OR expected_version NOT BETWEEN 1 AND 9007199254740990 THEN
        RAISE EXCEPTION 'Invalid role transition' USING ERRCODE='22023';
    END IF;
    SELECT role,status,management_version INTO current_member
    FROM pos.memberships WHERE (tenant_id,id)=(scope.tenant_id,target_member)
        AND role IN ('STAFF','KITCHEN') AND status='INACTIVE'
        AND pos_private.employee_single_store(scope.tenant_id,scope.store_id,id)
    FOR UPDATE;
    IF NOT FOUND OR current_member.role=new_role OR current_member.management_version<>expected_version THEN
        RAISE EXCEPTION 'Employee role transition ineligible or stale' USING ERRCODE='55000';
    END IF;
    IF EXISTS (SELECT 1 FROM pos.employee_permissions p
        WHERE (p.tenant_id,p.membership_id)=(scope.tenant_id,target_member))
      OR EXISTS (SELECT 1 FROM pos.station_members a
        WHERE (a.tenant_id,a.membership_id)=(scope.tenant_id,target_member))
    THEN
        RAISE EXCEPTION 'Clear existing grants and station assignments before role transition' USING ERRCODE='55000';
    END IF;
    UPDATE pos.memberships SET role=new_role
    WHERE (tenant_id,id,management_version)=(scope.tenant_id,target_member,expected_version)
      AND status='INACTIVE'
    RETURNING management_version INTO saved_version;
    RETURN saved_version;
END
$$;
REVOKE ALL ON FUNCTION pos_private.change_store_employee_role(uuid,bigint,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION pos_private.change_store_employee_role(uuid,bigint,text) TO pos_owner_auth;
