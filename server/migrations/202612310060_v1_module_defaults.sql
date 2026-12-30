-- Blueprint V1 baseline default metadata. No billing, quotas or runtime write grant.
CREATE FUNCTION pos_private.v1_baseline_module_keys() RETURNS text[]
LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$
    SELECT ARRAY['BACK_OFFICE','CATALOG','PAYMENTS','PRINTING','PRODUCTION','REPORTS','SALES','STAFF_ADMIN','SYNC']::text[]
$$;
REVOKE ALL ON FUNCTION pos_private.v1_baseline_module_keys() FROM PUBLIC;

-- FORCE RLS on these domain tables remains enabled. The migration-only
-- policies are created and removed in this SQLx migration's transaction.
-- Explicit legacy rows (including disabled/unknown keys and limits) remain.
CREATE POLICY v1_module_backfill_tenants ON pos.tenants
    FOR SELECT TO pos_migrator USING (true);
CREATE POLICY v1_module_backfill_read ON pos.tenant_modules
    FOR SELECT TO pos_migrator USING (true);
CREATE POLICY v1_module_backfill_insert ON pos.tenant_modules
    FOR INSERT TO pos_migrator WITH CHECK (
      module_key=ANY(pos_private.v1_baseline_module_keys()) AND enabled AND limits='{}'::jsonb
    );
INSERT INTO pos.tenant_modules(tenant_id,module_key,enabled,limits)
SELECT t.id,k,true,'{}'::jsonb FROM pos.tenants t
CROSS JOIN unnest(pos_private.v1_baseline_module_keys()) AS k
ON CONFLICT (tenant_id,module_key) DO NOTHING;
DROP POLICY v1_module_backfill_insert ON pos.tenant_modules;
DROP POLICY v1_module_backfill_read ON pos.tenant_modules;
DROP POLICY v1_module_backfill_tenants ON pos.tenants;

-- The existing migration-owned provisioning function can seed exactly its
-- own freshly generated tenant, in the same transaction. No broad direct
-- Owner-auth/runtime/worker write policy and no support bypass.
CREATE POLICY owner_provision_module_insert ON pos.tenant_modules
    FOR INSERT TO pos_migrator WITH CHECK (
      module_key=ANY(pos_private.v1_baseline_module_keys()) AND enabled AND limits='{}'::jsonb
      AND EXISTS(SELECT 1 FROM pos_private.owner_provision_scope() p WHERE p.tenant_id=tenant_modules.tenant_id)
    );

CREATE OR REPLACE FUNCTION pos_private.provision_owner_business(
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
    INSERT INTO pos.tenant_modules(tenant_id,module_key,enabled,limits)
      SELECT tenant,k,true,'{}'::jsonb
      FROM unnest(pos_private.v1_baseline_module_keys()) AS k;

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
