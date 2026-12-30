-- Self-service initial business setup; no existing tenant or membership IDs
-- are accepted. This account-scoped command receipt exists only in private auth.
CREATE TABLE pos_private.owner_business_provisions (
    user_id uuid NOT NULL REFERENCES pos.users(id) ON DELETE RESTRICT,
    command_id uuid NOT NULL,
    request_hash bytea NOT NULL CHECK (octet_length(request_hash)=32),
    tenant_id uuid NOT NULL REFERENCES pos.tenants(id) ON DELETE RESTRICT,
    store_id uuid NOT NULL,
    membership_id uuid NOT NULL,
    register_id uuid NOT NULL,
    receipt_series_id uuid NOT NULL,
    created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    PRIMARY KEY (user_id,command_id),
    UNIQUE (tenant_id),
    FOREIGN KEY (tenant_id,store_id) REFERENCES pos.stores(tenant_id,id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id,membership_id) REFERENCES pos.memberships(tenant_id,id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id,store_id,register_id) REFERENCES pos.registers(tenant_id,store_id,id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id,store_id,receipt_series_id) REFERENCES pos.receipt_series(tenant_id,store_id,id) ON DELETE RESTRICT
);
REVOKE ALL ON pos_private.owner_business_provisions FROM PUBLIC;

CREATE FUNCTION pos_private.owner_recent_business_account() RETURNS uuid
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
    SELECT s.user_id FROM pos_private.owner_web_sessions s
    JOIN pos_private.owner_web_families f ON (f.id,f.user_id)=(s.family_id,s.user_id)
    WHERE s.user_id=pos_private.owner_business_account()
      AND s.token_hash=CASE WHEN current_setting('app.owner_session_digest',true) ~ '^[0-9a-f]{64}$'
        THEN decode(current_setting('app.owner_session_digest',true),'hex') END
      AND f.created_at>statement_timestamp()-interval '5 minutes'
$$;
REVOKE ALL ON FUNCTION pos_private.owner_recent_business_account() FROM PUBLIC;

-- Only the fixed migration-owned operation inserts rows under its generated
-- IDs. Owner-auth receives no direct domain write grants.
CREATE FUNCTION pos_private.owner_provision_scope()
RETURNS TABLE(account uuid,tenant_id uuid,store_id uuid,member_id uuid,register_id uuid,series_id uuid)
LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
  SELECT pos_private.owner_recent_business_account(),
      pos_private.scope_uuid('app.provision_tenant'),
      pos_private.scope_uuid('app.provision_store'),
      pos_private.scope_uuid('app.provision_member'),
      pos_private.scope_uuid('app.provision_register'),
      pos_private.scope_uuid('app.provision_series')
  WHERE pos_private.owner_recent_business_account() IS NOT NULL
$$;
REVOKE ALL ON FUNCTION pos_private.owner_provision_scope() FROM PUBLIC;

CREATE POLICY owner_provision_tenant_insert ON pos.tenants FOR INSERT TO pos_migrator WITH CHECK (
    status='ACTIVE' AND EXISTS(SELECT 1 FROM pos_private.owner_provision_scope() p WHERE p.tenant_id=tenants.id)
);
CREATE POLICY owner_provision_store_insert ON pos.stores FOR INSERT TO pos_migrator WITH CHECK (
    status='ACTIVE' AND currency='LAK' AND EXISTS(SELECT 1 FROM pos_private.owner_provision_scope() p WHERE
       (p.tenant_id,p.store_id)=(stores.tenant_id,stores.id))
);
CREATE POLICY owner_provision_member_insert ON pos.memberships FOR INSERT TO pos_migrator WITH CHECK (
    status='ACTIVE' AND role='OWNER' AND EXISTS(SELECT 1 FROM pos_private.owner_provision_scope() p WHERE
       (p.tenant_id,p.member_id,p.account)=(memberships.tenant_id,memberships.id,memberships.user_id))
);
CREATE POLICY owner_provision_assignment_insert ON pos.store_memberships FOR INSERT TO pos_migrator WITH CHECK (
    active AND EXISTS(SELECT 1 FROM pos_private.owner_provision_scope() p WHERE
       (p.tenant_id,p.store_id,p.member_id)=(store_memberships.tenant_id,store_memberships.store_id,store_memberships.membership_id))
);
CREATE POLICY owner_provision_settings_insert ON pos.store_settings FOR INSERT TO pos_migrator WITH CHECK (
    settings='{}'::jsonb AND EXISTS(SELECT 1 FROM pos_private.owner_provision_scope() p WHERE
       (p.tenant_id,p.store_id)=(store_settings.tenant_id,store_settings.store_id))
);
CREATE POLICY owner_provision_series_insert ON pos.receipt_series FOR INSERT TO pos_migrator WITH CHECK (
    document_type='RECEIPT' AND next_no=1 AND EXISTS(SELECT 1 FROM pos_private.owner_provision_scope() p WHERE
       (p.tenant_id,p.store_id,p.series_id)=(receipt_series.tenant_id,receipt_series.store_id,receipt_series.id))
);
CREATE POLICY owner_provision_register_insert ON pos.registers FOR INSERT TO pos_migrator WITH CHECK (
    active AND EXISTS(SELECT 1 FROM pos_private.owner_provision_scope() p WHERE
       (p.tenant_id,p.store_id,p.register_id,p.series_id)=(registers.tenant_id,registers.store_id,registers.id,registers.receipt_series_id))
);
CREATE POLICY owner_provision_audit_insert ON pos.audit_events FOR INSERT TO pos_migrator WITH CHECK (
    action='OWNER_BUSINESS_PROVISIONED' AND target_type='TENANT' AND EXISTS(
       SELECT 1 FROM pos_private.owner_provision_scope() p WHERE
       (p.tenant_id,p.store_id,p.member_id,p.tenant_id)=(audit_events.tenant_id,audit_events.store_id,audit_events.actor_id,audit_events.target_id))
);

CREATE FUNCTION pos_private.provision_owner_business(
    command uuid,business_name text,branch_name text,owner_name text,register_name text,
    locale text,zone text,cutoff text,request_id uuid
) RETURNS TABLE(tenant_id uuid,store_id uuid,membership_id uuid,register_id uuid,receipt_series_id uuid)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE account uuid; digest bytea; prior pos_private.owner_business_provisions%ROWTYPE;
        tenant uuid; branch uuid; member uuid; register uuid; series uuid;
BEGIN
    account:=pos_private.owner_business_account();
    IF account IS NULL THEN RAISE EXCEPTION 'Verified Owner session required' USING ERRCODE='42501'; END IF;
    IF pos_private.owner_recent_business_account() IS DISTINCT FROM account THEN
        RAISE EXCEPTION 'Recent Owner MFA required' USING ERRCODE='P0401';
    END IF;
    IF command IS NULL OR command='00000000-0000-0000-0000-000000000000'::uuid
       OR request_id IS NULL OR business_name IS NULL OR branch_name IS NULL OR owner_name IS NULL OR register_name IS NULL
       OR EXISTS(SELECT 1 FROM unnest(ARRAY[business_name,branch_name,owner_name,register_name]) n
          WHERE n<>btrim(n) OR char_length(n) NOT BETWEEN 1 AND 120 OR n~'[[:cntrl:]]')
       OR locale IS NULL OR locale NOT IN ('lo','en','th')
       OR zone IS NULL OR NOT EXISTS(SELECT 1 FROM pg_timezone_names z WHERE z.name=zone)
       OR cutoff IS NULL OR cutoff!~'^([01][0-9]|2[0-3]):[0-5][0-9]$'
    THEN RAISE EXCEPTION 'Invalid business setup' USING ERRCODE='22023'; END IF;
    digest:=sha256(convert_to(jsonb_build_array(business_name,branch_name,owner_name,register_name,locale,zone,cutoff)::text,'UTF8'));
    PERFORM pg_advisory_xact_lock(hashtextextended(account::text,202612310039));
    SELECT * INTO prior FROM pos_private.owner_business_provisions r WHERE (r.user_id,r.command_id)=(account,command);
    IF FOUND THEN
        IF prior.request_hash<>digest THEN RAISE EXCEPTION 'Business command conflict' USING ERRCODE='23505'; END IF;
        IF NOT EXISTS(SELECT 1 FROM pos_private.owner_store_scope(account,prior.tenant_id,prior.store_id) s
              WHERE s.membership_id=prior.membership_id) THEN
            RAISE EXCEPTION 'Business scope unavailable' USING ERRCODE='42501';
        END IF;
        RETURN QUERY SELECT prior.tenant_id,prior.store_id,prior.membership_id,prior.register_id,prior.receipt_series_id;
        RETURN;
    END IF;
    IF (SELECT count(*) FROM pos_private.owner_business_provisions r WHERE r.user_id=account
          AND r.created_at>clock_timestamp()-interval '15 minutes')>=5 THEN
        RAISE EXCEPTION 'Business setup rate limited' USING ERRCODE='55000';
    END IF;
    tenant:=gen_random_uuid(); branch:=gen_random_uuid(); member:=gen_random_uuid();
    register:=gen_random_uuid(); series:=gen_random_uuid();
    PERFORM set_config('app.provision_tenant',tenant::text,true);
    PERFORM set_config('app.provision_store',branch::text,true);
    PERFORM set_config('app.provision_member',member::text,true);
    PERFORM set_config('app.provision_register',register::text,true);
    PERFORM set_config('app.provision_series',series::text,true);
    INSERT INTO pos.tenants(id,name,status,default_locale) VALUES(tenant,business_name,'ACTIVE',locale);
    INSERT INTO pos.stores(tenant_id,id,name,currency,timezone,day_cutoff,status)
      VALUES(tenant,branch,branch_name,'LAK',zone,cutoff::time,'ACTIVE');
    INSERT INTO pos.memberships(tenant_id,id,user_id,role,display_name,status)
      VALUES(tenant,member,account,'OWNER',owner_name,'ACTIVE');
    INSERT INTO pos.store_memberships(tenant_id,store_id,membership_id) VALUES(tenant,branch,member);
    INSERT INTO pos.store_settings(tenant_id,store_id,settings) VALUES(tenant,branch,'{}');
    -- Internal logical series only; statutory receipt policy remains open.
    INSERT INTO pos.receipt_series(tenant_id,store_id,id,document_type) VALUES(tenant,branch,series,'RECEIPT');
    INSERT INTO pos.registers(tenant_id,store_id,id,name,receipt_series_id) VALUES(tenant,branch,register,register_name,series);
    INSERT INTO pos.audit_events(tenant_id,id,store_id,actor_id,action,target_type,target_id,request_id)
      VALUES(tenant,gen_random_uuid(),branch,member,'OWNER_BUSINESS_PROVISIONED','TENANT',tenant,request_id);
    INSERT INTO pos_private.owner_business_provisions(user_id,command_id,request_hash,tenant_id,store_id,membership_id,register_id,receipt_series_id)
      VALUES(account,command,digest,tenant,branch,member,register,series);
    IF pos_private.owner_recent_business_account() IS DISTINCT FROM account THEN
        RAISE EXCEPTION 'Owner session changed' USING ERRCODE='42501';
    END IF;
    RETURN QUERY SELECT tenant,branch,member,register,series;
END $$;
REVOKE ALL ON FUNCTION pos_private.provision_owner_business(uuid,text,text,text,text,text,text,text,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION pos_private.provision_owner_business(uuid,text,text,text,text,text,text,text,uuid) TO pos_owner_auth;
