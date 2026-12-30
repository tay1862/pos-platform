-- Typed nonfinancial settings, separate from business-time/profile and the
-- future entitlement/notification policies. Unknown retained keys are preserved.
CREATE FUNCTION pos_private.version_store_settings() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
BEGIN
    IF NEW.version IS DISTINCT FROM OLD.version THEN
        RAISE EXCEPTION 'Store setting version is derived' USING ERRCODE='55000';
    END IF;
    IF NEW.settings IS DISTINCT FROM OLD.settings THEN NEW.version:=OLD.version+1; END IF;
    RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION pos_private.version_store_settings() FROM PUBLIC;
CREATE TRIGGER store_settings_version_guard BEFORE UPDATE OF settings,version ON pos.store_settings
    FOR EACH ROW EXECUTE FUNCTION pos_private.version_store_settings();

CREATE FUNCTION pos_private.validate_store_operating_days(days jsonb) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$
DECLARE canonical jsonb; n integer;
BEGIN
    IF days IS NULL OR jsonb_typeof(days)<>'array' THEN
        RAISE EXCEPTION 'Operating days must be an array' USING ERRCODE='22023';
    END IF;
    n:=jsonb_array_length(days);
    IF n NOT BETWEEN 1 AND 7 OR EXISTS(SELECT 1 FROM jsonb_array_elements(days) d WHERE d::text!~'^[1-7]$')
       OR n<>(SELECT count(DISTINCT d) FROM jsonb_array_elements(days) d) THEN
        RAISE EXCEPTION 'Operating days must be unique ISO weekdays' USING ERRCODE='22023';
    END IF;
    SELECT jsonb_agg(d ORDER BY (d::text)::int) INTO canonical FROM jsonb_array_elements(days) d;
    RETURN canonical;
END $$;
REVOKE ALL ON FUNCTION pos_private.validate_store_operating_days(jsonb) FROM PUBLIC;

CREATE FUNCTION pos_private.store_settings_view(store_id uuid,raw jsonb,revision bigint) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$
DECLARE theme text; days jsonb;
BEGIN
    IF jsonb_typeof(raw)<>'object' THEN RAISE EXCEPTION 'Invalid retained settings' USING ERRCODE='55000'; END IF;
    theme:=COALESCE(raw->>'theme','SYSTEM');
    IF (raw?'theme' AND jsonb_typeof(raw->'theme')<>'string') OR theme NOT IN ('SYSTEM','LIGHT','DARK') THEN
        RAISE EXCEPTION 'Invalid retained theme' USING ERRCODE='55000'; END IF;
    BEGIN
        days:=pos_private.validate_store_operating_days(COALESCE(raw->'operating_days','[1,2,3,4,5,6,7]'::jsonb));
    EXCEPTION WHEN SQLSTATE '22023' THEN
        RAISE EXCEPTION 'Invalid retained operating days' USING ERRCODE='55000';
    END;
    RETURN jsonb_build_object('store_id',store_id,'version',revision,'theme',theme,'operating_days',days);
END $$;
REVOKE ALL ON FUNCTION pos_private.store_settings_view(uuid,jsonb,bigint) FROM PUBLIC;

CREATE POLICY owner_settings_read ON pos.store_settings FOR SELECT TO pos_migrator USING (
    EXISTS(SELECT 1 FROM pos_private.owner_device_request_scope() s
      WHERE (s.tenant_id,s.store_id)=(store_settings.tenant_id,store_settings.store_id))
);
CREATE POLICY owner_settings_write ON pos.store_settings FOR UPDATE TO pos_migrator USING (
    EXISTS(SELECT 1 FROM pos_private.owner_device_request_scope() s
      WHERE (s.tenant_id,s.store_id)=(store_settings.tenant_id,store_settings.store_id) AND s.recent_mfa)
) WITH CHECK(EXISTS(SELECT 1 FROM pos_private.owner_device_request_scope() s
      WHERE (s.tenant_id,s.store_id)=(store_settings.tenant_id,store_settings.store_id) AND s.recent_mfa));
CREATE POLICY owner_settings_initialize ON pos.store_settings FOR INSERT TO pos_migrator WITH CHECK (
    version=1 AND EXISTS(SELECT 1 FROM pos_private.owner_device_request_scope() s
      WHERE (s.tenant_id,s.store_id)=(store_settings.tenant_id,store_settings.store_id) AND s.recent_mfa)
);
CREATE POLICY owner_settings_command_read ON pos.processed_commands FOR SELECT TO pos_migrator USING (
    action='STORE_SETTINGS_UPDATED' AND EXISTS(SELECT 1 FROM pos_private.owner_device_request_scope() s
      WHERE (s.tenant_id,s.store_id,s.membership_id)=(processed_commands.tenant_id,processed_commands.store_id,processed_commands.actor_id) AND s.recent_mfa)
);
CREATE POLICY owner_settings_command_insert ON pos.processed_commands FOR INSERT TO pos_migrator WITH CHECK (
    action='STORE_SETTINGS_UPDATED' AND EXISTS(SELECT 1 FROM pos_private.owner_device_request_scope() s
      WHERE (s.tenant_id,s.store_id,s.membership_id)=(processed_commands.tenant_id,processed_commands.store_id,processed_commands.actor_id) AND s.recent_mfa)
);
CREATE POLICY owner_settings_audit_insert ON pos.audit_events FOR INSERT TO pos_migrator WITH CHECK (
    action='STORE_SETTINGS_UPDATED' AND target_type='STORE_SETTINGS' AND target_id=store_id
    AND EXISTS(SELECT 1 FROM pos_private.owner_device_request_scope() s
      WHERE (s.tenant_id,s.store_id,s.membership_id)=(audit_events.tenant_id,audit_events.store_id,audit_events.actor_id) AND s.recent_mfa)
);

CREATE FUNCTION pos_private.read_owner_store_settings() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
    SELECT pos_private.store_settings_view(s.store_id,COALESCE(x.settings,'{}'::jsonb),COALESCE(x.version,0))
    FROM pos_private.owner_device_request_scope() s
    LEFT JOIN pos.store_settings x ON (x.tenant_id,x.store_id)=(s.tenant_id,s.store_id)
$$;
REVOKE ALL ON FUNCTION pos_private.read_owner_store_settings() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION pos_private.read_owner_store_settings() TO pos_owner_auth;

CREATE FUNCTION pos_private.edit_owner_store_settings(
    command uuid,expected bigint,theme text,operating_days jsonb,request_id uuid
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE a record; prior record; old_raw jsonb; old_version bigint; next_raw jsonb; normalized jsonb;
        digest bytea; before_doc jsonb; saved jsonb;
BEGIN
    SELECT * INTO a FROM pos_private.owner_device_request_scope();
    IF NOT FOUND THEN RAISE EXCEPTION 'Selected Owner store required' USING ERRCODE='42501'; END IF;
    IF NOT a.recent_mfa THEN RAISE EXCEPTION 'Recent Owner MFA required' USING ERRCODE='P0401'; END IF;
    IF command IS NULL OR command='00000000-0000-0000-0000-000000000000'::uuid OR request_id IS NULL
       OR expected IS NULL OR expected NOT BETWEEN 0 AND 9007199254740990
       OR theme IS NULL OR theme NOT IN ('SYSTEM','LIGHT','DARK') THEN
        RAISE EXCEPTION 'Invalid settings' USING ERRCODE='22023'; END IF;
    normalized:=pos_private.validate_store_operating_days(operating_days);
    digest:=sha256(convert_to(jsonb_build_array(a.store_id,expected,theme,normalized)::text,'UTF8'));
    PERFORM pg_advisory_xact_lock(hashtextextended(a.tenant_id::text||':'||command::text,2026122901));
    SELECT p.request_hash,p.result INTO prior FROM pos.processed_commands p
      WHERE (p.tenant_id,p.store_id,p.actor_id,p.command_id)=(a.tenant_id,a.store_id,a.membership_id,command)
      AND p.action='STORE_SETTINGS_UPDATED';
    IF FOUND THEN
      IF prior.request_hash<>digest THEN RAISE EXCEPTION 'Settings command conflict' USING ERRCODE='23505'; END IF;
      IF pos_private.read_owner_store_settings() IS NULL THEN RAISE EXCEPTION 'Settings scope changed' USING ERRCODE='42501'; END IF;
      RETURN prior.result;
    END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended(a.tenant_id::text||':'||a.store_id::text,202612310043));
    SELECT x.settings,x.version INTO old_raw,old_version FROM pos.store_settings x
      WHERE (x.tenant_id,x.store_id)=(a.tenant_id,a.store_id) FOR NO KEY UPDATE;
    IF NOT FOUND THEN old_raw:='{}'; old_version:=0; END IF;
    IF old_version<>expected THEN RAISE EXCEPTION 'Settings version conflict' USING ERRCODE='40001'; END IF;
    before_doc:=pos_private.store_settings_view(a.store_id,old_raw,old_version);
    next_raw:=old_raw||jsonb_build_object('theme',theme,'operating_days',normalized);
    IF old_version=0 THEN
      INSERT INTO pos.store_settings(tenant_id,store_id,settings) VALUES(a.tenant_id,a.store_id,next_raw);
    ELSE
      IF next_raw=old_raw THEN RAISE EXCEPTION 'No settings change' USING ERRCODE='22023'; END IF;
      UPDATE pos.store_settings x SET settings=next_raw
        WHERE (x.tenant_id,x.store_id)=(a.tenant_id,a.store_id) AND x.version=expected;
    END IF;
    saved:=pos_private.read_owner_store_settings();
    IF saved IS NULL OR (saved->>'version')::bigint<>expected+1 THEN RAISE EXCEPTION 'Settings scope changed' USING ERRCODE='42501'; END IF;
    INSERT INTO pos.audit_events(tenant_id,id,store_id,actor_id,action,target_type,target_id,request_id,before_redacted,after_redacted)
      VALUES(a.tenant_id,gen_random_uuid(),a.store_id,a.membership_id,'STORE_SETTINGS_UPDATED','STORE_SETTINGS',a.store_id,request_id,before_doc,saved);
    INSERT INTO pos.processed_commands(tenant_id,store_id,actor_id,command_id,action,request_hash,result)
      VALUES(a.tenant_id,a.store_id,a.membership_id,command,'STORE_SETTINGS_UPDATED',digest,saved);
    RETURN saved;
END $$;
REVOKE ALL ON FUNCTION pos_private.edit_owner_store_settings(uuid,bigint,text,jsonb,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION pos_private.edit_owner_store_settings(uuid,bigint,text,jsonb,uuid) TO pos_owner_auth;
