-- Global membership name/status changes require explicit full coverage of
-- every currently active branch; do not expose branches outside Owner scope.
GRANT CREATE ON SCHEMA pos_private TO pos_scope_reader;
CREATE FUNCTION pos_private.employee_exact_active_stores(row_tenant uuid,row_member uuid,provided uuid[])
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
    SELECT count(*)=cardinality(provided) AND count(*)>0
       AND COALESCE(bool_and(store_id=ANY(provided)),false)
    FROM pos.store_memberships
    WHERE (tenant_id,membership_id)=(row_tenant,row_member) AND active
$$;
REVOKE ALL ON FUNCTION pos_private.employee_exact_active_stores(uuid,uuid,uuid[]) FROM PUBLIC;
ALTER FUNCTION pos_private.employee_exact_active_stores(uuid,uuid,uuid[]) OWNER TO pos_scope_reader;
SET LOCAL ROLE pos_scope_reader;
GRANT EXECUTE ON FUNCTION pos_private.employee_exact_active_stores(uuid,uuid,uuid[]) TO pos_migrator;
RESET ROLE;
REVOKE CREATE ON SCHEMA pos_private FROM pos_scope_reader;

CREATE FUNCTION pos_private.global_employee_edit_scope()
RETURNS TABLE(tenant_id uuid,member_id uuid,store_ids uuid[])
LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
    SELECT a.tenant_id,s.membership_id,proposed.ids
    FROM pos_private.owner_assignment_actor() a
    JOIN pos.store_memberships s ON (s.tenant_id,s.store_id)=(a.tenant_id,a.store_id) AND s.active
    CROSS JOIN (SELECT NULLIF(current_setting('app.global_employee_stores',true),'')::uuid[] AS ids) proposed
    WHERE a.recent_mfa AND s.membership_id=pos_private.scope_uuid('app.global_employee_id')
      AND pos_private.employee_exact_active_stores(a.tenant_id,s.membership_id,proposed.ids)
      AND NOT EXISTS (SELECT 1 FROM unnest(proposed.ids) branch(id)
        WHERE NOT EXISTS (SELECT 1 FROM pos_private.owner_store_scope(a.user_id,a.tenant_id,branch.id)))
$$;
REVOKE ALL ON FUNCTION pos_private.global_employee_edit_scope() FROM PUBLIC;

-- Only fixed migration-owned function can use this additional policy; the
-- owner-auth role still cannot directly update a multi-store membership.
CREATE POLICY global_employee_update ON pos.memberships FOR UPDATE TO pos_migrator USING (
    role IN ('STAFF','KITCHEN') AND status IN ('ACTIVE','INACTIVE') AND EXISTS (
        SELECT 1 FROM pos_private.global_employee_edit_scope() s
        WHERE (s.tenant_id,s.member_id)=(memberships.tenant_id,memberships.id))
) WITH CHECK (
    role IN ('STAFF','KITCHEN') AND status IN ('ACTIVE','INACTIVE') AND EXISTS (
        SELECT 1 FROM pos_private.global_employee_edit_scope() s
        WHERE (s.tenant_id,s.member_id)=(memberships.tenant_id,memberships.id))
);
CREATE POLICY global_employee_code_read ON pos.activation_codes FOR SELECT TO pos_migrator USING (
    EXISTS (SELECT 1 FROM pos_private.global_employee_edit_scope() s
      WHERE (s.tenant_id,s.member_id)=(activation_codes.tenant_id,activation_codes.membership_id)
      AND activation_codes.store_id=ANY(s.store_ids))
);
CREATE POLICY global_employee_code_update ON pos.activation_codes FOR UPDATE TO pos_migrator USING (
    EXISTS (SELECT 1 FROM pos_private.global_employee_edit_scope() s
      WHERE (s.tenant_id,s.member_id)=(activation_codes.tenant_id,activation_codes.membership_id)
      AND activation_codes.store_id=ANY(s.store_ids))
) WITH CHECK (
    expires_at<=statement_timestamp() AND EXISTS (SELECT 1 FROM pos_private.global_employee_edit_scope() s
      WHERE (s.tenant_id,s.member_id)=(activation_codes.tenant_id,activation_codes.membership_id)
      AND activation_codes.store_id=ANY(s.store_ids))
);

CREATE FUNCTION pos_private.change_scoped_employee_details(target_member uuid,expected_version bigint,new_name text,new_status text,affected_stores uuid[])
RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE s record; before_edit record; actual_version bigint;
BEGIN
    IF target_member IS NULL OR expected_version IS NULL OR expected_version NOT BETWEEN 1 AND 9007199254740990
      OR new_name IS NULL OR char_length(btrim(new_name)) NOT BETWEEN 1 AND 120 OR new_name ~ '[[:cntrl:]]'
      OR new_status IS NULL OR new_status NOT IN ('ACTIVE','INACTIVE')
      OR affected_stores IS NULL OR cardinality(affected_stores) NOT BETWEEN 1 AND 100
      OR cardinality(affected_stores)<>(SELECT count(DISTINCT id) FROM unnest(affected_stores) branch(id))
    THEN RAISE EXCEPTION 'Invalid scoped employee change' USING ERRCODE='22023'; END IF;
    PERFORM set_config('app.global_employee_id',target_member::text,true);
    PERFORM set_config('app.global_employee_stores',affected_stores::text,true);
    SELECT * INTO s FROM pos_private.global_employee_edit_scope();
    IF NOT FOUND THEN RAISE EXCEPTION 'Full current active store authority required' USING ERRCODE='42501'; END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended(s.tenant_id::text||':'||s.member_id::text,202612310035));
    SELECT role,status,display_name,management_version INTO before_edit
    FROM pos.memberships WHERE (tenant_id,id)=(s.tenant_id,s.member_id)
      AND role IN ('STAFF','KITCHEN') AND status IN ('ACTIVE','INACTIVE') FOR NO KEY UPDATE;
    IF NOT FOUND OR before_edit.management_version<>expected_version THEN
        RAISE EXCEPTION 'Employee version conflict' USING ERRCODE='40001';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pos_private.global_employee_edit_scope()) THEN
        RAISE EXCEPTION 'Full current active store authority required' USING ERRCODE='42501';
    END IF;
    IF before_edit.display_name=btrim(new_name) AND before_edit.status=new_status THEN
        RAISE EXCEPTION 'No employee change' USING ERRCODE='55000';
    END IF;
    IF before_edit.status='ACTIVE' AND new_status='INACTIVE' THEN
        -- Existing membership status trigger invalidates all old sessions,
        -- including after reactivation. Also discard unused activation codes
        -- so they cannot obtain new access after a future re-enable.
        UPDATE pos.activation_codes SET expires_at=LEAST(expires_at,statement_timestamp())
          WHERE (tenant_id,membership_id)=(s.tenant_id,s.member_id)
          AND store_id=ANY(s.store_ids) AND used_at IS NULL;
    END IF;
    UPDATE pos.memberships SET display_name=btrim(new_name),status=new_status
      WHERE (tenant_id,id,management_version)=(s.tenant_id,s.member_id,expected_version)
      RETURNING management_version INTO actual_version;
    RETURN actual_version;
END $$;
REVOKE ALL ON FUNCTION pos_private.change_scoped_employee_details(uuid,bigint,text,text,uuid[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION pos_private.change_scoped_employee_details(uuid,bigint,text,text,uuid[]) TO pos_owner_auth;
