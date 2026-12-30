-- Selected store profile revisions are independent from catalog and immutable
-- receipt business-time snapshots. Store deactivation is a separate workflow.
ALTER TABLE pos.stores ADD COLUMN profile_version bigint NOT NULL DEFAULT 1
    CHECK (profile_version BETWEEN 1 AND 9007199254740991);
CREATE FUNCTION pos_private.version_store_profile() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
BEGIN
    IF NEW.profile_version IS DISTINCT FROM OLD.profile_version THEN
        RAISE EXCEPTION 'Store profile version is derived' USING ERRCODE='55000';
    END IF;
    IF ROW(OLD.name,OLD.timezone,OLD.day_cutoff) IS DISTINCT FROM ROW(NEW.name,NEW.timezone,NEW.day_cutoff) THEN
        NEW.profile_version:=OLD.profile_version+1;
    END IF;
    RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION pos_private.version_store_profile() FROM PUBLIC;
CREATE TRIGGER store_profile_version BEFORE UPDATE OF name,timezone,day_cutoff,profile_version
  ON pos.stores FOR EACH ROW EXECUTE FUNCTION pos_private.version_store_profile();

-- All shift/checkout writes share the business-time change gate. A profile
-- change takes its exclusive counterpart before reading the outstanding state.
CREATE FUNCTION pos_private.store_time_work_lock() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
BEGIN
    PERFORM pg_advisory_xact_lock_shared(hashtextextended(NEW.tenant_id::text||':'||NEW.store_id::text,202612310042));
    RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION pos_private.store_time_work_lock() FROM PUBLIC;
CREATE TRIGGER work_time_shift_guard BEFORE INSERT OR UPDATE ON pos.shifts
    FOR EACH ROW EXECUTE FUNCTION pos_private.store_time_work_lock();
CREATE TRIGGER work_time_checkout_guard BEFORE INSERT OR UPDATE ON pos.checkout_sessions
    FOR EACH ROW EXECUTE FUNCTION pos_private.store_time_work_lock();

CREATE POLICY owner_profile_read ON pos.stores FOR SELECT TO pos_migrator USING (
    EXISTS(SELECT 1 FROM pos_private.owner_device_request_scope() s
      WHERE (s.tenant_id,s.store_id)=(stores.tenant_id,stores.id))
);
CREATE POLICY owner_profile_update ON pos.stores FOR UPDATE TO pos_migrator USING (
    EXISTS(SELECT 1 FROM pos_private.owner_device_request_scope() s
      WHERE (s.tenant_id,s.store_id)=(stores.tenant_id,stores.id) AND s.recent_mfa)
) WITH CHECK (status='ACTIVE' AND EXISTS(SELECT 1 FROM pos_private.owner_device_request_scope() s
      WHERE (s.tenant_id,s.store_id)=(stores.tenant_id,stores.id) AND s.recent_mfa));
CREATE POLICY owner_profile_shift_read ON pos.shifts FOR SELECT TO pos_migrator USING (
    EXISTS(SELECT 1 FROM pos_private.owner_device_request_scope() s
      WHERE (s.tenant_id,s.store_id)=(shifts.tenant_id,shifts.store_id) AND s.recent_mfa)
);
CREATE POLICY owner_profile_checkout_read ON pos.checkout_sessions FOR SELECT TO pos_migrator USING (
    EXISTS(SELECT 1 FROM pos_private.owner_device_request_scope() s
      WHERE (s.tenant_id,s.store_id)=(checkout_sessions.tenant_id,checkout_sessions.store_id) AND s.recent_mfa)
);
CREATE POLICY owner_profile_command_read ON pos.processed_commands FOR SELECT TO pos_migrator USING (
    action='STORE_PROFILE_UPDATED' AND EXISTS(SELECT 1 FROM pos_private.owner_device_request_scope() s
      WHERE (s.tenant_id,s.store_id,s.membership_id)=(processed_commands.tenant_id,processed_commands.store_id,processed_commands.actor_id) AND s.recent_mfa)
);
CREATE POLICY owner_profile_command_insert ON pos.processed_commands FOR INSERT TO pos_migrator WITH CHECK (
    action='STORE_PROFILE_UPDATED' AND EXISTS(SELECT 1 FROM pos_private.owner_device_request_scope() s
      WHERE (s.tenant_id,s.store_id,s.membership_id)=(processed_commands.tenant_id,processed_commands.store_id,processed_commands.actor_id) AND s.recent_mfa)
);
CREATE POLICY owner_profile_audit_insert ON pos.audit_events FOR INSERT TO pos_migrator WITH CHECK (
    action='STORE_PROFILE_UPDATED' AND target_type='STORE' AND target_id=store_id
    AND EXISTS(SELECT 1 FROM pos_private.owner_device_request_scope() s
      WHERE (s.tenant_id,s.store_id,s.membership_id)=(audit_events.tenant_id,audit_events.store_id,audit_events.actor_id) AND s.recent_mfa)
);

CREATE FUNCTION pos_private.read_owner_store_profile(target uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
    SELECT jsonb_build_object('id',st.id,'name',st.name,'currency',st.currency::text,
        'timezone',st.timezone,'day_cutoff',st.day_cutoff::text,'version',st.profile_version,
        'business_time_version',st.business_time_version)
    FROM pos_private.owner_device_request_scope() s
    JOIN pos.stores st ON (st.tenant_id,st.id)=(s.tenant_id,s.store_id)
    WHERE st.id=target AND st.status='ACTIVE'
$$;
REVOKE ALL ON FUNCTION pos_private.read_owner_store_profile(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION pos_private.read_owner_store_profile(uuid) TO pos_owner_auth;

CREATE FUNCTION pos_private.edit_owner_store_profile(
    target uuid,command uuid,expected bigint,new_name text,zone text,cutoff text,request_id uuid
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE a record; previous record; prior record; digest bytea; before_doc jsonb; saved jsonb; cutoff_value time;
BEGIN
    SELECT * INTO a FROM pos_private.owner_device_request_scope() s WHERE s.store_id=target;
    IF NOT FOUND THEN RAISE EXCEPTION 'Selected Owner store required' USING ERRCODE='42501'; END IF;
    IF NOT a.recent_mfa THEN RAISE EXCEPTION 'Recent Owner MFA required' USING ERRCODE='P0401'; END IF;
    IF command IS NULL OR command='00000000-0000-0000-0000-000000000000'::uuid
       OR request_id IS NULL OR expected IS NULL OR expected NOT BETWEEN 1 AND 9007199254740990
       OR new_name IS NULL OR new_name<>btrim(new_name) OR char_length(new_name) NOT BETWEEN 1 AND 120 OR new_name~'[[:cntrl:]]'
       OR zone IS NULL OR NOT EXISTS(SELECT 1 FROM pg_timezone_names z WHERE z.name=zone)
       OR cutoff IS NULL OR cutoff!~'^([01][0-9]|2[0-3]):[0-5][0-9](:[0-5][0-9])?$'
    THEN RAISE EXCEPTION 'Invalid store profile' USING ERRCODE='22023'; END IF;
    cutoff_value:=cutoff::time;
    digest:=sha256(convert_to(jsonb_build_array(target,expected,new_name,zone,cutoff_value::text)::text,'UTF8'));
    PERFORM pg_advisory_xact_lock(hashtextextended(a.tenant_id::text||':'||command::text,2026122901));
    SELECT p.request_hash,p.result INTO prior FROM pos.processed_commands p
        WHERE (p.tenant_id,p.store_id,p.actor_id,p.command_id)=(a.tenant_id,a.store_id,a.membership_id,command)
        AND p.action='STORE_PROFILE_UPDATED';
    IF FOUND THEN
        IF prior.request_hash<>digest THEN RAISE EXCEPTION 'Profile command conflict' USING ERRCODE='23505'; END IF;
        IF pos_private.read_owner_store_profile(target) IS NULL THEN RAISE EXCEPTION 'Store scope changed' USING ERRCODE='42501'; END IF;
        RETURN prior.result;
    END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended(a.tenant_id::text||':'||a.store_id::text,202612310042));
    SELECT st.name,st.timezone,st.day_cutoff,st.profile_version INTO previous FROM pos.stores st
      WHERE (st.tenant_id,st.id)=(a.tenant_id,a.store_id) AND st.status='ACTIVE' FOR NO KEY UPDATE;
    IF NOT FOUND OR previous.profile_version<>expected THEN RAISE EXCEPTION 'Profile version conflict' USING ERRCODE='40001'; END IF;
    IF ROW(previous.timezone,previous.day_cutoff) IS DISTINCT FROM ROW(zone,cutoff_value)
       AND (EXISTS(SELECT 1 FROM pos.shifts sh WHERE (sh.tenant_id,sh.store_id)=(a.tenant_id,a.store_id) AND sh.closed_at IS NULL)
          OR EXISTS(SELECT 1 FROM pos.checkout_sessions c WHERE (c.tenant_id,c.store_id)=(a.tenant_id,a.store_id)
             AND (c.status IN ('ACTIVE','REVIEW') OR c.funds_review)))
    THEN RAISE EXCEPTION 'Close shifts and resolve uncertain checkout before business time changes' USING ERRCODE='P0422'; END IF;
    IF ROW(previous.name,previous.timezone,previous.day_cutoff) IS NOT DISTINCT FROM ROW(new_name,zone,cutoff_value) THEN
        RAISE EXCEPTION 'No store profile change' USING ERRCODE='22023';
    END IF;
    before_doc:=pos_private.read_owner_store_profile(target);
    UPDATE pos.stores st SET name=new_name,timezone=zone,day_cutoff=cutoff_value
      WHERE (st.tenant_id,st.id)=(a.tenant_id,a.store_id) AND st.profile_version=expected;
    saved:=pos_private.read_owner_store_profile(target);
    IF saved IS NULL OR (saved->>'version')::bigint<>expected+1 THEN RAISE EXCEPTION 'Profile update unavailable' USING ERRCODE='42501'; END IF;
    INSERT INTO pos.audit_events(tenant_id,id,store_id,actor_id,action,target_type,target_id,request_id,before_redacted,after_redacted)
      VALUES(a.tenant_id,gen_random_uuid(),a.store_id,a.membership_id,'STORE_PROFILE_UPDATED','STORE',target,request_id,before_doc,saved);
    INSERT INTO pos.processed_commands(tenant_id,store_id,actor_id,command_id,action,request_hash,result)
      VALUES(a.tenant_id,a.store_id,a.membership_id,command,'STORE_PROFILE_UPDATED',digest,saved);
    RETURN saved;
END $$;
REVOKE ALL ON FUNCTION pos_private.edit_owner_store_profile(uuid,uuid,bigint,text,text,text,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION pos_private.edit_owner_store_profile(uuid,uuid,bigint,text,text,text,uuid) TO pos_owner_auth;
