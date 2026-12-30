-- Retain all assignment identities referenced by devices, grants and history.
-- A branch assignment can become inactive rather than being deleted.
ALTER TABLE pos.store_memberships
    ADD COLUMN active boolean NOT NULL DEFAULT true,
    ADD COLUMN management_version bigint NOT NULL DEFAULT 1
        CHECK (management_version BETWEEN 1 AND 9007199254740991);

-- All scope-reader predicates (including can_access, owner_store_scope,
-- permission/approval checks) see only active assignments. Device login
-- and activation also explicitly check active and use this restrictive policy.
ALTER POLICY read_assignment_fact ON pos.store_memberships USING (active);
ALTER POLICY device_auth_read ON pos.store_memberships USING (active);
GRANT SELECT (active) ON pos.store_memberships TO pos_device_auth;
GRANT SELECT (active,management_version) ON pos.store_memberships TO pos_owner_auth;

CREATE FUNCTION pos_private.version_store_assignment() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
BEGIN
    IF (NEW.tenant_id,NEW.store_id,NEW.membership_id)
        IS DISTINCT FROM (OLD.tenant_id,OLD.store_id,OLD.membership_id)
       OR NEW.management_version<>OLD.management_version
    THEN RAISE EXCEPTION 'Store assignment identity/version is derived' USING ERRCODE='55000'; END IF;
    IF NEW.active IS DISTINCT FROM OLD.active THEN
        NEW.management_version:=OLD.management_version+1;
    END IF;
    RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION pos_private.version_store_assignment() FROM PUBLIC;
CREATE TRIGGER store_assignment_version BEFORE UPDATE ON pos.store_memberships
    FOR EACH ROW EXECUTE FUNCTION pos_private.version_store_assignment();
SET LOCAL ROLE pos_scope_reader;
GRANT EXECUTE ON FUNCTION pos_private.advance_permission_epoch() TO pos_migrator;
RESET ROLE;
CREATE TRIGGER store_assignment_epoch AFTER UPDATE OF active ON pos.store_memberships
    FOR EACH ROW EXECUTE FUNCTION pos_private.advance_permission_epoch();

-- A branch override requires the target's active assignment, not historical
-- assignment existence. Other branches and inherited grants cannot be edited.
ALTER POLICY owner_staff_permission_read ON pos.employee_permissions USING (
    EXISTS (SELECT 1 FROM pos_private.owner_device_request_scope() s
        JOIN pos.store_memberships a ON (a.tenant_id,a.store_id)=(s.tenant_id,s.store_id) AND a.active
        JOIN pos.memberships m ON (m.tenant_id,m.id)=(a.tenant_id,a.membership_id)
        WHERE (a.tenant_id,a.membership_id)=(employee_permissions.tenant_id,employee_permissions.membership_id)
          AND m.role='STAFF' AND (employee_permissions.store_id=s.store_id OR employee_permissions.store_id IS NULL))
);
ALTER POLICY owner_staff_permission_insert ON pos.employee_permissions WITH CHECK (
    EXISTS (SELECT 1 FROM pos_private.owner_device_request_scope() s
        JOIN pos.store_memberships a ON (a.tenant_id,a.store_id)=(s.tenant_id,s.store_id) AND a.active
        JOIN pos.memberships m ON (m.tenant_id,m.id)=(a.tenant_id,a.membership_id)
        WHERE (m.tenant_id,m.id)=(employee_permissions.tenant_id,employee_permissions.membership_id)
        AND m.role='STAFF' AND m.status='ACTIVE'
        AND (s.tenant_id,s.store_id)=(employee_permissions.tenant_id,employee_permissions.store_id)
        AND s.recent_mfa)
    AND permission_key IN (
        'ticket.read_all','ticket.create','ticket.append','ticket.rename','ticket.merge',
        'ticket.cancel_waiting','ticket.cancel_started','ticket.bill_request','production.serve',
        'discount.apply','payment.collect','receipt.read','receipt.reprint','shift.open','shift.close',
        'shift.cash_move','shift.expected_cash.read','catalog.read','catalog.availability.write',
        'printer.use','report.read','report.export')
    AND (amount_limit IS NULL OR (allowed AND amount_limit BETWEEN 0 AND 9007199254740991
        AND permission_key IN ('ticket.cancel_waiting','ticket.cancel_started','discount.apply',
            'payment.collect','shift.cash_move')))
);
ALTER POLICY owner_staff_permission_delete ON pos.employee_permissions USING (
    EXISTS (SELECT 1 FROM pos_private.owner_device_request_scope() s
        JOIN pos.store_memberships a ON (a.tenant_id,a.store_id)=(s.tenant_id,s.store_id) AND a.active
        JOIN pos.memberships m ON (m.tenant_id,m.id)=(a.tenant_id,a.membership_id)
        WHERE (m.tenant_id,m.id)=(employee_permissions.tenant_id,employee_permissions.membership_id)
        AND m.role='STAFF' AND m.status='ACTIVE'
        AND (s.tenant_id,s.store_id)=(employee_permissions.tenant_id,employee_permissions.store_id)
        AND s.recent_mfa)
);
CREATE OR REPLACE FUNCTION pos_private.lock_owner_staff_permission_target(target_member uuid)
RETURNS bigint
LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $$
    SELECT m.auth_version
    FROM pos_private.owner_device_request_scope() s
    JOIN pos.store_memberships a ON (a.tenant_id,a.store_id)=(s.tenant_id,s.store_id) AND a.active
    JOIN pos.memberships m ON (m.tenant_id,m.id)=(a.tenant_id,a.membership_id)
    WHERE m.id=target_member AND m.role='STAFF' AND m.status='ACTIVE' AND s.recent_mfa
    FOR UPDATE OF m
$$;

-- Only the migration-owned fixed management adapter can read both selected
-- source and owner-authorized target branch assignments and mutate them.
CREATE FUNCTION pos_private.owner_assignment_actor()
RETURNS TABLE(user_id uuid,tenant_id uuid,store_id uuid,membership_id uuid,recent_mfa boolean)
LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
    SELECT w.user_id,s.tenant_id,s.store_id,s.membership_id,s.recent_mfa
    FROM pos_private.owner_device_request_scope() s
    JOIN pos_private.owner_web_sessions w ON w.token_hash=CASE
      WHEN current_setting('app.owner_session_digest',true) ~ '^[0-9a-f]{64}$'
      THEN decode(current_setting('app.owner_session_digest',true),'hex') END
$$;
REVOKE ALL ON FUNCTION pos_private.owner_assignment_actor() FROM PUBLIC;

CREATE POLICY owner_assignment_store_read ON pos.stores FOR SELECT TO pos_migrator USING (
    EXISTS (SELECT 1 FROM pos_private.owner_assignment_actor() a
        JOIN LATERAL pos_private.owner_store_scope(a.user_id,a.tenant_id,stores.id) scope ON true
        WHERE a.tenant_id=stores.tenant_id)
);
CREATE POLICY owner_assignment_read ON pos.store_memberships FOR SELECT TO pos_migrator USING (
    EXISTS (SELECT 1 FROM pos_private.owner_assignment_actor() a
        JOIN LATERAL pos_private.owner_store_scope(a.user_id,a.tenant_id,store_memberships.store_id) scope ON true
        WHERE a.tenant_id=store_memberships.tenant_id)
);
CREATE POLICY owner_assignment_employee_read ON pos.memberships FOR SELECT TO pos_migrator USING (
    role IN ('STAFF','KITCHEN') AND EXISTS (
        SELECT 1 FROM pos_private.owner_assignment_actor() a
        JOIN pos.store_memberships s ON (s.tenant_id,s.store_id)=(a.tenant_id,a.store_id)
        WHERE (s.tenant_id,s.membership_id)=(memberships.tenant_id,memberships.id))
);
CREATE POLICY owner_assignment_employee_lock ON pos.memberships FOR UPDATE TO pos_migrator USING (
    role IN ('STAFF','KITCHEN') AND EXISTS (
        SELECT 1 FROM pos_private.owner_assignment_actor() a
        JOIN pos.store_memberships s ON (s.tenant_id,s.store_id)=(a.tenant_id,a.store_id)
        WHERE (s.tenant_id,s.membership_id)=(memberships.tenant_id,memberships.id) AND a.recent_mfa)
) WITH CHECK (false);

CREATE FUNCTION pos_private.owner_assignment_target()
RETURNS TABLE(tenant_id uuid,store_id uuid,member_id uuid)
LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
    SELECT a.tenant_id,st.id,m.id
    FROM pos_private.owner_assignment_actor() a
    JOIN pos.store_memberships source ON (source.tenant_id,source.store_id)=(a.tenant_id,a.store_id)
    JOIN pos.memberships m ON (m.tenant_id,m.id)=(source.tenant_id,source.membership_id)
    JOIN pos.stores st ON st.tenant_id=a.tenant_id
    JOIN LATERAL pos_private.owner_store_scope(a.user_id,a.tenant_id,st.id) target ON true
    WHERE m.role IN ('STAFF','KITCHEN') AND m.status='ACTIVE' AND a.recent_mfa
      AND m.id=pos_private.scope_uuid('app.employee_assignment_member')
      AND st.id=pos_private.scope_uuid('app.employee_assignment_store')
$$;
REVOKE ALL ON FUNCTION pos_private.owner_assignment_target() FROM PUBLIC;

CREATE POLICY owner_assignment_insert ON pos.store_memberships FOR INSERT TO pos_migrator WITH CHECK (
    active AND management_version=1 AND EXISTS (
        SELECT 1 FROM pos_private.owner_assignment_actor() a
        JOIN LATERAL pos_private.owner_store_scope(a.user_id,a.tenant_id,store_memberships.store_id) target ON true
        WHERE a.recent_mfa AND a.tenant_id=store_memberships.tenant_id
          AND store_memberships.membership_id=pos_private.scope_uuid('app.employee_assignment_member')
          AND store_memberships.store_id=pos_private.scope_uuid('app.employee_assignment_store'))
);
CREATE POLICY owner_assignment_update ON pos.store_memberships FOR UPDATE TO pos_migrator USING (
    EXISTS (SELECT 1 FROM pos_private.owner_assignment_actor() a
        JOIN LATERAL pos_private.owner_store_scope(a.user_id,a.tenant_id,store_memberships.store_id) target ON true
        WHERE a.recent_mfa AND a.tenant_id=store_memberships.tenant_id
          AND store_memberships.membership_id=pos_private.scope_uuid('app.employee_assignment_member')
          AND store_memberships.store_id=pos_private.scope_uuid('app.employee_assignment_store'))
) WITH CHECK (
    EXISTS (SELECT 1 FROM pos_private.owner_assignment_actor() a
        JOIN LATERAL pos_private.owner_store_scope(a.user_id,a.tenant_id,store_memberships.store_id) target ON true
        WHERE a.recent_mfa AND a.tenant_id=store_memberships.tenant_id
          AND store_memberships.membership_id=pos_private.scope_uuid('app.employee_assignment_member')
          AND store_memberships.store_id=pos_private.scope_uuid('app.employee_assignment_store'))
);

-- All dependent scopes are bounded to the verified branch/employee. Never
-- remove a historical row or silently forget an outstanding checkout.
CREATE POLICY owner_assignment_permissions_read ON pos.employee_permissions FOR SELECT TO pos_migrator USING (
    EXISTS (SELECT 1 FROM pos_private.owner_assignment_target() t
        WHERE (t.tenant_id,t.store_id,t.member_id)=(employee_permissions.tenant_id,employee_permissions.store_id,employee_permissions.membership_id))
);
CREATE POLICY owner_assignment_stations_read ON pos.station_members FOR SELECT TO pos_migrator USING (
    EXISTS (SELECT 1 FROM pos_private.owner_assignment_target() t
        WHERE (t.tenant_id,t.store_id,t.member_id)=(station_members.tenant_id,station_members.store_id,station_members.membership_id))
);
CREATE POLICY owner_assignment_checkout_read ON pos.checkout_sessions FOR SELECT TO pos_migrator USING (
    EXISTS (SELECT 1 FROM pos_private.owner_assignment_target() t
        WHERE (t.tenant_id,t.store_id,t.member_id)=(checkout_sessions.tenant_id,checkout_sessions.store_id,checkout_sessions.actor_id))
);
CREATE POLICY owner_assignment_device_read ON pos.devices FOR SELECT TO pos_migrator USING (
    EXISTS (SELECT 1 FROM pos_private.owner_assignment_target() t
        WHERE (t.tenant_id,t.store_id,t.member_id)=(devices.tenant_id,devices.store_id,devices.membership_id))
);
CREATE POLICY owner_assignment_device_update ON pos.devices FOR UPDATE TO pos_migrator USING (
    EXISTS (SELECT 1 FROM pos_private.owner_assignment_target() t
        WHERE (t.tenant_id,t.store_id,t.member_id)=(devices.tenant_id,devices.store_id,devices.membership_id))
) WITH CHECK (status='REVOKED' AND EXISTS (SELECT 1 FROM pos_private.owner_assignment_target() t
    WHERE (t.tenant_id,t.store_id,t.member_id)=(devices.tenant_id,devices.store_id,devices.membership_id)));
CREATE POLICY owner_assignment_session_read ON pos.device_sessions FOR SELECT TO pos_migrator USING (
    EXISTS (SELECT 1 FROM pos_private.owner_assignment_target() t
        WHERE (t.tenant_id,t.store_id,t.member_id)=(device_sessions.tenant_id,device_sessions.store_id,device_sessions.membership_id))
);
CREATE POLICY owner_assignment_session_update ON pos.device_sessions FOR UPDATE TO pos_migrator USING (
    EXISTS (SELECT 1 FROM pos_private.owner_assignment_target() t
        WHERE (t.tenant_id,t.store_id,t.member_id)=(device_sessions.tenant_id,device_sessions.store_id,device_sessions.membership_id))
) WITH CHECK (revoked_at IS NOT NULL AND EXISTS (SELECT 1 FROM pos_private.owner_assignment_target() t
    WHERE (t.tenant_id,t.store_id,t.member_id)=(device_sessions.tenant_id,device_sessions.store_id,device_sessions.membership_id)));
CREATE POLICY owner_assignment_code_read ON pos.activation_codes FOR SELECT TO pos_migrator USING (
    EXISTS (SELECT 1 FROM pos_private.owner_assignment_target() t
        WHERE (t.tenant_id,t.store_id,t.member_id)=(activation_codes.tenant_id,activation_codes.store_id,activation_codes.membership_id))
);
CREATE POLICY owner_assignment_code_update ON pos.activation_codes FOR UPDATE TO pos_migrator USING (
    EXISTS (SELECT 1 FROM pos_private.owner_assignment_target() t
        WHERE (t.tenant_id,t.store_id,t.member_id)=(activation_codes.tenant_id,activation_codes.store_id,activation_codes.membership_id))
) WITH CHECK (expires_at<=statement_timestamp() AND EXISTS (SELECT 1 FROM pos_private.owner_assignment_target() t
    WHERE (t.tenant_id,t.store_id,t.member_id)=(activation_codes.tenant_id,activation_codes.store_id,activation_codes.membership_id)));

CREATE FUNCTION pos_private.list_employee_assignments(target_member uuid)
RETURNS TABLE(store_id uuid,store_name text,active boolean,version bigint)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
    SELECT st.id,st.name,COALESCE(target.active,false),COALESCE(target.management_version,0)
    FROM pos_private.owner_assignment_actor() a
    JOIN pos.store_memberships source ON (source.tenant_id,source.store_id)=(a.tenant_id,a.store_id)
    JOIN pos.memberships m ON (m.tenant_id,m.id)=(source.tenant_id,source.membership_id)
    JOIN pos.stores st ON st.tenant_id=a.tenant_id
    JOIN LATERAL pos_private.owner_store_scope(a.user_id,a.tenant_id,st.id) access ON true
    LEFT JOIN pos.store_memberships target ON (target.tenant_id,target.store_id,target.membership_id)=(m.tenant_id,st.id,m.id)
    WHERE m.id=target_member AND m.role IN ('STAFF','KITCHEN')
    ORDER BY st.id
$$;
REVOKE ALL ON FUNCTION pos_private.list_employee_assignments(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION pos_private.list_employee_assignments(uuid) TO pos_owner_auth;

CREATE FUNCTION pos_private.change_employee_assignment(target_member uuid,target_store uuid,expected_version bigint,want_active boolean)
RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t record; old_assignment record; actual_version bigint;
BEGIN
    IF target_member IS NULL OR target_store IS NULL OR want_active IS NULL
       OR expected_version IS NULL OR expected_version NOT BETWEEN 0 AND 9007199254740990
    THEN RAISE EXCEPTION 'Invalid assignment input' USING ERRCODE='22023'; END IF;
    PERFORM set_config('app.employee_assignment_member',target_member::text,true);
    PERFORM set_config('app.employee_assignment_store',target_store::text,true);
    SELECT * INTO t FROM pos_private.owner_assignment_target();
    IF NOT FOUND THEN RAISE EXCEPTION 'Assignment scope unavailable' USING ERRCODE='42501'; END IF;
    -- Serialize existing in-flight scoped operations with removal; other
    -- operations for the same member share this lock. The membership row lock
    -- also serializes permission and role changes without conflicting with
    -- FK key-share inserts for a concurrent activation.
    PERFORM pg_advisory_xact_lock(hashtextextended(t.tenant_id::text||':'||t.member_id::text,202612310035));
    PERFORM 1 FROM pos.memberships m WHERE (m.tenant_id,m.id)=(t.tenant_id,t.member_id)
        AND m.role IN ('STAFF','KITCHEN') AND m.status='ACTIVE' FOR NO KEY UPDATE;
    IF NOT FOUND OR NOT EXISTS (SELECT 1 FROM pos_private.owner_assignment_target()) THEN
        RAISE EXCEPTION 'Assignment scope unavailable' USING ERRCODE='42501';
    END IF;
    SELECT active,management_version INTO old_assignment FROM pos.store_memberships
      WHERE (tenant_id,store_id,membership_id)=(t.tenant_id,t.store_id,t.member_id) FOR UPDATE;
    IF NOT FOUND THEN
        IF expected_version<>0 OR NOT want_active THEN
            RAISE EXCEPTION 'Assignment version conflict' USING ERRCODE='40001';
        END IF;
        INSERT INTO pos.store_memberships(tenant_id,store_id,membership_id)
            VALUES(t.tenant_id,t.store_id,t.member_id);
        RETURN 1;
    END IF;
    IF old_assignment.management_version<>expected_version THEN
        RAISE EXCEPTION 'Assignment version conflict' USING ERRCODE='40001';
    END IF;
    IF old_assignment.active=want_active THEN RETURN old_assignment.management_version; END IF;
    IF NOT want_active THEN
        IF EXISTS (SELECT 1 FROM pos.employee_permissions p
              WHERE (p.tenant_id,p.store_id,p.membership_id)=(t.tenant_id,t.store_id,t.member_id))
          OR EXISTS (SELECT 1 FROM pos.station_members s
              WHERE (s.tenant_id,s.store_id,s.membership_id)=(t.tenant_id,t.store_id,t.member_id))
          OR EXISTS (SELECT 1 FROM pos.checkout_sessions c
              WHERE (c.tenant_id,c.store_id,c.actor_id)=(t.tenant_id,t.store_id,t.member_id) AND c.status IN ('ACTIVE','REVIEW'))
        THEN RAISE EXCEPTION 'Clear branch assignments and reconcile outstanding checkout first' USING ERRCODE='55000'; END IF;
        UPDATE pos.activation_codes SET expires_at=LEAST(expires_at,statement_timestamp())
          WHERE (tenant_id,store_id,membership_id)=(t.tenant_id,t.store_id,t.member_id) AND used_at IS NULL;
        UPDATE pos.devices SET status='REVOKED',revoked_at=COALESCE(revoked_at,clock_timestamp())
          WHERE (tenant_id,store_id,membership_id)=(t.tenant_id,t.store_id,t.member_id) AND status='ACTIVE';
        UPDATE pos.device_sessions SET revoked_at=clock_timestamp()
          WHERE (tenant_id,store_id,membership_id)=(t.tenant_id,t.store_id,t.member_id) AND revoked_at IS NULL;
    END IF;
    UPDATE pos.store_memberships SET active=want_active
      WHERE (tenant_id,store_id,membership_id,management_version)=(t.tenant_id,t.store_id,t.member_id,expected_version)
      RETURNING management_version INTO actual_version;
    RETURN actual_version;
END $$;
REVOKE ALL ON FUNCTION pos_private.change_employee_assignment(uuid,uuid,bigint,boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION pos_private.change_employee_assignment(uuid,uuid,bigint,boolean) TO pos_owner_auth;

CREATE POLICY owner_assignment_command_read ON pos.processed_commands FOR SELECT TO pos_owner_auth USING (
    action='EMPLOYEE_STORE_ASSIGNMENT_UPDATED' AND EXISTS (SELECT 1 FROM pos_private.owner_device_request_scope() s
        WHERE (s.tenant_id,s.store_id,s.membership_id)=(processed_commands.tenant_id,processed_commands.store_id,processed_commands.actor_id) AND s.recent_mfa)
);
CREATE POLICY owner_assignment_command_write ON pos.processed_commands FOR INSERT TO pos_owner_auth WITH CHECK (
    action='EMPLOYEE_STORE_ASSIGNMENT_UPDATED' AND EXISTS (SELECT 1 FROM pos_private.owner_device_request_scope() s
        WHERE (s.tenant_id,s.store_id,s.membership_id)=(processed_commands.tenant_id,processed_commands.store_id,processed_commands.actor_id) AND s.recent_mfa)
);
CREATE POLICY owner_assignment_audit ON pos.audit_events FOR INSERT TO pos_owner_auth WITH CHECK (
    action='EMPLOYEE_STORE_ASSIGNMENT_UPDATED' AND target_type='EMPLOYEE' AND EXISTS (
        SELECT 1 FROM pos_private.owner_device_request_scope() s WHERE (s.tenant_id,s.store_id,s.membership_id)=(audit_events.tenant_id,audit_events.store_id,audit_events.actor_id) AND s.recent_mfa)
);
