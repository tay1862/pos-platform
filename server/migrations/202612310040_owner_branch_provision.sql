-- Explicit second-branch creation. A verified current Owner with full active
-- branch scope may create new identities, not add themselves to old stores.
CREATE TABLE pos_private.owner_branch_provisions (
    user_id uuid NOT NULL REFERENCES pos.users(id) ON DELETE RESTRICT,
    command_id uuid NOT NULL,
    request_hash bytea NOT NULL CHECK (octet_length(request_hash)=32),
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    membership_id uuid NOT NULL,
    register_id uuid NOT NULL,
    receipt_series_id uuid NOT NULL,
    created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    PRIMARY KEY (user_id,command_id),
    UNIQUE (tenant_id,store_id),
    FOREIGN KEY (tenant_id,store_id) REFERENCES pos.stores(tenant_id,id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id,membership_id) REFERENCES pos.memberships(tenant_id,id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id,store_id,register_id) REFERENCES pos.registers(tenant_id,store_id,id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id,store_id,receipt_series_id) REFERENCES pos.receipt_series(tenant_id,store_id,id) ON DELETE RESTRICT
);
REVOKE ALL ON pos_private.owner_branch_provisions FROM PUBLIC;

CREATE FUNCTION pos_private.owner_full_branch_scope(account uuid,tenant uuid,member uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
  SELECT EXISTS(SELECT 1 FROM pos.memberships m JOIN pos.users u ON u.id=m.user_id AND u.status='ACTIVE'
    JOIN pos.tenants t ON t.id=m.tenant_id AND t.status='ACTIVE'
    WHERE (m.tenant_id,m.id,m.user_id)=(tenant,member,account) AND m.role='OWNER' AND m.status='ACTIVE')
    AND EXISTS(SELECT 1 FROM pos.stores s WHERE s.tenant_id=tenant AND s.status='ACTIVE')
    AND NOT EXISTS(SELECT 1 FROM pos.stores s WHERE s.tenant_id=tenant AND s.status='ACTIVE'
       AND NOT EXISTS(SELECT 1 FROM pos.store_memberships a WHERE (a.tenant_id,a.store_id,a.membership_id)=(tenant,s.id,member) AND a.active))
$$;
REVOKE ALL ON FUNCTION pos_private.owner_full_branch_scope(uuid,uuid,uuid) FROM PUBLIC;
GRANT CREATE ON SCHEMA pos_private TO pos_scope_reader;
ALTER FUNCTION pos_private.owner_full_branch_scope(uuid,uuid,uuid) OWNER TO pos_scope_reader;
REVOKE CREATE ON SCHEMA pos_private FROM pos_scope_reader;
SET LOCAL ROLE pos_scope_reader;
GRANT EXECUTE ON FUNCTION pos_private.owner_full_branch_scope(uuid,uuid,uuid) TO pos_migrator;
RESET ROLE;

CREATE FUNCTION pos_private.owner_branch_actor()
RETURNS TABLE(account uuid,tenant_id uuid,member_id uuid)
LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
   SELECT pos_private.owner_recent_business_account(),s.tenant_id,s.membership_id
   FROM pos_private.owner_device_request_scope() s
   WHERE s.recent_mfa AND pos_private.owner_recent_business_account() IS NOT NULL
$$;
REVOKE ALL ON FUNCTION pos_private.owner_branch_actor() FROM PUBLIC;

CREATE POLICY owner_branch_actor_lock_read ON pos.memberships FOR SELECT TO pos_migrator USING (
    role='OWNER' AND status='ACTIVE' AND EXISTS(SELECT 1 FROM pos_private.owner_branch_actor() a
       WHERE (a.tenant_id,a.member_id,a.account)=(memberships.tenant_id,memberships.id,memberships.user_id))
);
CREATE POLICY owner_branch_actor_lock_update ON pos.memberships FOR UPDATE TO pos_migrator USING (
    role='OWNER' AND status='ACTIVE' AND EXISTS(SELECT 1 FROM pos_private.owner_branch_actor() a
       WHERE (a.tenant_id,a.member_id,a.account)=(memberships.tenant_id,memberships.id,memberships.user_id))
) WITH CHECK (false);
CREATE POLICY owner_branch_provision_audit ON pos.audit_events FOR INSERT TO pos_migrator WITH CHECK (
    action='OWNER_BRANCH_PROVISIONED' AND target_type='STORE' AND EXISTS(
       SELECT 1 FROM pos_private.owner_provision_scope() p WHERE
       (p.tenant_id,p.store_id,p.member_id,p.store_id)=(audit_events.tenant_id,audit_events.store_id,audit_events.actor_id,audit_events.target_id))
);

CREATE FUNCTION pos_private.provision_owner_branch(
    command uuid,tenant uuid,branch_name text,register_name text,zone text,cutoff text,request_id uuid
) RETURNS TABLE(tenant_id uuid,store_id uuid,membership_id uuid,register_id uuid,receipt_series_id uuid)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE actor record; digest bytea; prior pos_private.owner_branch_provisions%ROWTYPE;
        branch uuid; register uuid; series uuid; account uuid;
BEGIN
    account:=pos_private.owner_business_account();
    IF account IS NULL THEN RAISE EXCEPTION 'Verified Owner session required' USING ERRCODE='42501'; END IF;
    IF pos_private.owner_recent_business_account() IS DISTINCT FROM account THEN
        RAISE EXCEPTION 'Recent Owner MFA required' USING ERRCODE='P0401';
    END IF;
    SELECT * INTO actor FROM pos_private.owner_branch_actor() a WHERE a.tenant_id=tenant;
    IF NOT FOUND THEN RAISE EXCEPTION 'Selected Owner business required' USING ERRCODE='42501'; END IF;
    IF command IS NULL OR command='00000000-0000-0000-0000-000000000000'::uuid
       OR request_id IS NULL OR branch_name IS NULL OR register_name IS NULL
       OR EXISTS(SELECT 1 FROM unnest(ARRAY[branch_name,register_name]) n
          WHERE n<>btrim(n) OR char_length(n) NOT BETWEEN 1 AND 120 OR n~'[[:cntrl:]]')
       OR zone IS NULL OR NOT EXISTS(SELECT 1 FROM pg_timezone_names z WHERE z.name=zone)
       OR cutoff IS NULL OR cutoff!~'^([01][0-9]|2[0-3]):[0-5][0-9]$'
    THEN RAISE EXCEPTION 'Invalid branch setup' USING ERRCODE='22023'; END IF;
    digest:=sha256(convert_to(jsonb_build_array(tenant,branch_name,register_name,zone,cutoff)::text,'UTF8'));
    -- One account lock serializes its request identity, a separate tenant
    -- lock serializes simultaneous branch creation by different Owners.
    PERFORM pg_advisory_xact_lock(hashtextextended(account::text,202612310040));
    PERFORM pg_advisory_xact_lock(hashtextextended(tenant::text,202612310041));
    SELECT * INTO prior FROM pos_private.owner_branch_provisions r WHERE (r.user_id,r.command_id)=(account,command);
    IF FOUND THEN
        IF prior.request_hash<>digest THEN RAISE EXCEPTION 'Branch command conflict' USING ERRCODE='23505'; END IF;
        IF NOT EXISTS(SELECT 1 FROM pos_private.owner_store_scope(account,prior.tenant_id,prior.store_id) s
              WHERE s.membership_id=prior.membership_id) THEN
            RAISE EXCEPTION 'Branch scope unavailable' USING ERRCODE='42501';
        END IF;
        RETURN QUERY SELECT prior.tenant_id,prior.store_id,prior.membership_id,prior.register_id,prior.receipt_series_id;
        RETURN;
    END IF;
    PERFORM 1 FROM pos.memberships m WHERE (m.tenant_id,m.id,m.user_id)=(tenant,actor.member_id,account)
      AND m.role='OWNER' AND m.status='ACTIVE' FOR NO KEY UPDATE;
    IF NOT FOUND OR NOT pos_private.owner_full_branch_scope(account,tenant,actor.member_id) THEN
        RAISE EXCEPTION 'Full current Owner branch authority required' USING ERRCODE='42501';
    END IF;
    IF (SELECT count(*) FROM pos_private.owner_branch_provisions r WHERE r.user_id=account
          AND r.created_at>clock_timestamp()-interval '15 minutes')>=5 THEN
        RAISE EXCEPTION 'Branch setup rate limited' USING ERRCODE='55000';
    END IF;
    branch:=gen_random_uuid(); register:=gen_random_uuid(); series:=gen_random_uuid();
    PERFORM set_config('app.provision_tenant',tenant::text,true);
    PERFORM set_config('app.provision_store',branch::text,true);
    PERFORM set_config('app.provision_member',actor.member_id::text,true);
    PERFORM set_config('app.provision_register',register::text,true);
    PERFORM set_config('app.provision_series',series::text,true);
    INSERT INTO pos.stores(tenant_id,id,name,currency,timezone,day_cutoff,status)
      VALUES(tenant,branch,branch_name,'LAK',zone,cutoff::time,'ACTIVE');
    INSERT INTO pos.store_memberships(tenant_id,store_id,membership_id) VALUES(tenant,branch,actor.member_id);
    INSERT INTO pos.store_settings(tenant_id,store_id,settings) VALUES(tenant,branch,'{}');
    INSERT INTO pos.receipt_series(tenant_id,store_id,id,document_type) VALUES(tenant,branch,series,'RECEIPT');
    INSERT INTO pos.registers(tenant_id,store_id,id,name,receipt_series_id) VALUES(tenant,branch,register,register_name,series);
    INSERT INTO pos.audit_events(tenant_id,id,store_id,actor_id,action,target_type,target_id,request_id)
      VALUES(tenant,gen_random_uuid(),branch,actor.member_id,'OWNER_BRANCH_PROVISIONED','STORE',branch,request_id);
    INSERT INTO pos_private.owner_branch_provisions(user_id,command_id,request_hash,tenant_id,store_id,membership_id,register_id,receipt_series_id)
      VALUES(account,command,digest,tenant,branch,actor.member_id,register,series);
    IF NOT pos_private.owner_full_branch_scope(account,tenant,actor.member_id) OR NOT EXISTS(
        SELECT 1 FROM pos_private.owner_branch_actor() a WHERE (a.tenant_id,a.member_id)=(tenant,actor.member_id)
    ) THEN RAISE EXCEPTION 'Owner scope changed' USING ERRCODE='42501'; END IF;
    RETURN QUERY SELECT tenant,branch,actor.member_id,register,series;
END $$;
REVOKE ALL ON FUNCTION pos_private.provision_owner_branch(uuid,uuid,text,text,text,text,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION pos_private.provision_owner_branch(uuid,uuid,text,text,text,text,uuid) TO pos_owner_auth;
