-- Employee management never creates an Owner or links a caller-chosen global user.
-- The existing MFA-checked Owner session scope is reused for this specific action.
ALTER TABLE pos.memberships ADD COLUMN management_version bigint NOT NULL DEFAULT 1
    CHECK (management_version BETWEEN 1 AND 9007199254740991);

CREATE FUNCTION pos_private.version_employee_management() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF NEW.management_version IS DISTINCT FROM OLD.management_version THEN
        RAISE EXCEPTION 'Employee management version is derived' USING ERRCODE='55000';
    END IF;
    IF ROW(OLD.display_name,OLD.status) IS DISTINCT FROM ROW(NEW.display_name,NEW.status) THEN
        NEW.management_version := OLD.management_version + 1;
    END IF;
    RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION pos_private.version_employee_management() FROM PUBLIC;
CREATE TRIGGER employee_management_version BEFORE UPDATE OF display_name,status,management_version
    ON pos.memberships FOR EACH ROW EXECUTE FUNCTION pos_private.version_employee_management();

-- Provision a fresh non-email identity atomically inside a fixed, privileged function.
-- No global users INSERT/UPDATE grant is added to either app login role.
SET LOCAL ROLE pos_scope_reader;
GRANT EXECUTE ON FUNCTION pos_private.owner_store_scope(uuid,uuid,uuid) TO pos_migrator;
RESET ROLE;

CREATE POLICY employee_create_member_function ON pos.memberships FOR INSERT TO pos_migrator WITH CHECK (
    role IN ('STAFF','KITCHEN') AND status='ACTIVE' AND EXISTS (
        SELECT 1 FROM pos_private.owner_device_request_scope() s
        WHERE s.tenant_id=memberships.tenant_id AND s.recent_mfa
    )
);
CREATE POLICY employee_create_assignment_function ON pos.store_memberships FOR INSERT TO pos_migrator WITH CHECK (
    EXISTS (SELECT 1 FROM pos_private.owner_device_request_scope() s
        WHERE (s.tenant_id,s.store_id)=(store_memberships.tenant_id,store_memberships.store_id) AND s.recent_mfa)
);

CREATE FUNCTION pos_private.create_store_employee(new_member uuid,new_name text,new_role text)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE
    scope record;
    new_user uuid;
BEGIN
    SELECT * INTO scope FROM pos_private.owner_device_request_scope();
    IF NOT FOUND OR NOT scope.recent_mfa THEN
        RAISE EXCEPTION 'Owner scope or recent MFA required' USING ERRCODE='42501';
    END IF;
    IF new_member IS NULL OR new_member='00000000-0000-0000-0000-000000000000'::uuid
        OR new_role IS NULL OR new_role NOT IN ('STAFF','KITCHEN')
        OR new_name IS NULL OR char_length(btrim(new_name)) NOT BETWEEN 1 AND 120
        OR new_name ~ '[[:cntrl:]]'
    THEN
        RAISE EXCEPTION 'Invalid employee input' USING ERRCODE='22023';
    END IF;
    new_user:=gen_random_uuid();
    INSERT INTO pos.users (id,normalized_email,status) VALUES (new_user,NULL,'ACTIVE');
    INSERT INTO pos.memberships (tenant_id,id,user_id,role,display_name,status)
        VALUES (scope.tenant_id,new_member,new_user,new_role,btrim(new_name),'ACTIVE');
    INSERT INTO pos.store_memberships (tenant_id,store_id,membership_id)
        VALUES (scope.tenant_id,scope.store_id,new_member);
END
$$;
REVOKE ALL ON FUNCTION pos_private.create_store_employee(uuid,text,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION pos_private.create_store_employee(uuid,text,text) TO pos_owner_auth;

-- Editing a tenant-wide membership from a single store must not silently change
-- employees assigned elsewhere. A future multi-store control can use explicit authority.
GRANT CREATE ON SCHEMA pos_private TO pos_scope_reader;
CREATE FUNCTION pos_private.employee_single_store(row_tenant uuid,row_store uuid,row_member uuid)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
    SELECT count(*)=1 AND COALESCE(bool_and(store_id=row_store),false)
    FROM pos.store_memberships
    WHERE (tenant_id,membership_id)=(row_tenant,row_member)
$$;
REVOKE ALL ON FUNCTION pos_private.employee_single_store(uuid,uuid,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION pos_private.employee_single_store(uuid,uuid,uuid) TO pos_owner_auth;
ALTER FUNCTION pos_private.employee_single_store(uuid,uuid,uuid) OWNER TO pos_scope_reader;
REVOKE CREATE ON SCHEMA pos_private FROM pos_scope_reader;

GRANT SELECT (display_name,management_version) ON pos.memberships TO pos_owner_auth;
GRANT UPDATE (display_name,status) ON pos.memberships TO pos_owner_auth;
CREATE POLICY owner_employee_assignment_list ON pos.store_memberships FOR SELECT TO pos_owner_auth USING (
    EXISTS (SELECT 1 FROM pos_private.owner_device_request_scope() s
        WHERE (s.tenant_id,s.store_id)=(store_memberships.tenant_id,store_memberships.store_id))
);
CREATE POLICY owner_employee_list ON pos.memberships FOR SELECT TO pos_owner_auth USING (
    role IN ('STAFF','KITCHEN') AND EXISTS (
        SELECT 1 FROM pos_private.owner_device_request_scope() s JOIN pos.store_memberships a
        ON (a.tenant_id,a.store_id)=(s.tenant_id,s.store_id)
        WHERE (a.tenant_id,a.membership_id)=(memberships.tenant_id,memberships.id))
);
CREATE POLICY owner_employee_edit ON pos.memberships FOR UPDATE TO pos_owner_auth USING (
    role IN ('STAFF','KITCHEN') AND status IN ('ACTIVE','INACTIVE') AND EXISTS (
        SELECT 1 FROM pos_private.owner_device_request_scope() s
        WHERE s.tenant_id=memberships.tenant_id AND s.recent_mfa
        AND pos_private.employee_single_store(s.tenant_id,s.store_id,memberships.id))
) WITH CHECK (
    role IN ('STAFF','KITCHEN') AND status IN ('ACTIVE','INACTIVE') AND EXISTS (
        SELECT 1 FROM pos_private.owner_device_request_scope() s
        WHERE s.tenant_id=memberships.tenant_id AND s.recent_mfa
        AND pos_private.employee_single_store(s.tenant_id,s.store_id,memberships.id))
);

-- Command/result and audit access remain restricted to this Owner and store.
GRANT SELECT (result) ON pos.processed_commands TO pos_owner_auth;
GRANT INSERT (before_redacted,after_redacted) ON pos.audit_events TO pos_owner_auth;
CREATE POLICY owner_employee_command_read ON pos.processed_commands FOR SELECT TO pos_owner_auth USING (
    action IN ('EMPLOYEE_CREATED','EMPLOYEE_EDITED') AND EXISTS (
        SELECT 1 FROM pos_private.owner_device_request_scope() s
        WHERE (s.tenant_id,s.store_id,s.membership_id)=(processed_commands.tenant_id,processed_commands.store_id,processed_commands.actor_id)
        AND s.recent_mfa)
);
CREATE POLICY owner_employee_command_write ON pos.processed_commands FOR INSERT TO pos_owner_auth WITH CHECK (
    action IN ('EMPLOYEE_CREATED','EMPLOYEE_EDITED') AND EXISTS (
        SELECT 1 FROM pos_private.owner_device_request_scope() s
        WHERE (s.tenant_id,s.store_id,s.membership_id)=(processed_commands.tenant_id,processed_commands.store_id,processed_commands.actor_id)
        AND s.recent_mfa)
);
CREATE POLICY owner_employee_audit ON pos.audit_events FOR INSERT TO pos_owner_auth WITH CHECK (
    action IN ('EMPLOYEE_CREATED','EMPLOYEE_EDITED') AND target_type='EMPLOYEE' AND EXISTS (
        SELECT 1 FROM pos_private.owner_device_request_scope() s
        WHERE (s.tenant_id,s.store_id,s.membership_id)=(audit_events.tenant_id,audit_events.store_id,audit_events.actor_id)
        AND s.recent_mfa)
);
