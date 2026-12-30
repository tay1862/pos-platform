-- Blueprint business selector: account-level, read-only and independent of a
-- selected branch. Fixed owner-auth operations use a current verified session.
CREATE FUNCTION pos_private.owner_business_account() RETURNS uuid
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
    SELECT s.user_id
    FROM pos_private.owner_web_sessions s
    JOIN pos_private.owner_web_families f ON (f.id,f.user_id)=(s.family_id,s.user_id)
    JOIN pos.owner_credentials c ON c.user_id=s.user_id AND c.credential_version=s.credential_version
    JOIN pos.users u ON u.id=s.user_id AND u.status='ACTIVE'
    JOIN pos_private.verified_owner_emails v ON v.user_id=u.id AND lower(v.delivery_email)=u.normalized_email
    WHERE s.token_hash=CASE WHEN current_setting('app.owner_session_digest',true) ~ '^[0-9a-f]{64}$'
        THEN decode(current_setting('app.owner_session_digest',true),'hex') END
      AND s.revoked_at IS NULL AND s.rotated_at IS NULL AND s.expires_at>statement_timestamp()
      AND f.revoked_at IS NULL AND f.expires_at>statement_timestamp()
$$;
REVOKE ALL ON FUNCTION pos_private.owner_business_account() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION pos_private.owner_business_account() TO pos_owner_auth;

-- Only the migration-owned validated outer functions may invoke this
-- scope reader. The read role has no new table or credential grant.
CREATE FUNCTION pos_private.owner_business_tenants(account uuid,cursor_id uuid,page_size integer)
RETURNS TABLE(id uuid,name text,default_locale text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
    SELECT t.id,t.name,t.default_locale
    FROM pos.memberships m
    JOIN pos.tenants t ON t.id=m.tenant_id AND t.status='ACTIVE'
    JOIN pos.users u ON u.id=m.user_id AND u.status='ACTIVE'
    WHERE m.user_id=account AND m.role='OWNER' AND m.status='ACTIVE'
      AND (cursor_id IS NULL OR t.id>cursor_id)
    ORDER BY t.id LIMIT LEAST(GREATEST(page_size,1),101)
$$;
CREATE FUNCTION pos_private.owner_business_stores(account uuid,tenant uuid,cursor_id uuid,page_size integer)
RETURNS TABLE(id uuid,name text,currency text,timezone text,day_cutoff text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
    SELECT st.id,st.name,st.currency::text,st.timezone,st.day_cutoff::text
    FROM pos.memberships m
    JOIN pos.tenants t ON t.id=m.tenant_id AND t.status='ACTIVE'
    JOIN pos.users u ON u.id=m.user_id AND u.status='ACTIVE'
    JOIN pos.store_memberships a ON (a.tenant_id,a.membership_id)=(m.tenant_id,m.id) AND a.active
    JOIN pos.stores st ON (st.tenant_id,st.id)=(a.tenant_id,a.store_id) AND st.status='ACTIVE'
    WHERE m.user_id=account AND m.role='OWNER' AND m.status='ACTIVE' AND m.tenant_id=tenant
      AND (cursor_id IS NULL OR st.id>cursor_id)
    ORDER BY st.id LIMIT LEAST(GREATEST(page_size,1),101)
$$;
CREATE FUNCTION pos_private.owner_business_has_tenant(account uuid,tenant uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
    SELECT EXISTS(SELECT 1 FROM pos.memberships m
      JOIN pos.tenants t ON t.id=m.tenant_id AND t.status='ACTIVE'
      JOIN pos.users u ON u.id=m.user_id AND u.status='ACTIVE'
      WHERE m.user_id=account AND m.role='OWNER' AND m.status='ACTIVE' AND m.tenant_id=tenant)
$$;
REVOKE ALL ON FUNCTION pos_private.owner_business_tenants(uuid,uuid,integer),
    pos_private.owner_business_stores(uuid,uuid,uuid,integer),
    pos_private.owner_business_has_tenant(uuid,uuid) FROM PUBLIC;
GRANT CREATE ON SCHEMA pos_private TO pos_scope_reader;
ALTER FUNCTION pos_private.owner_business_tenants(uuid,uuid,integer) OWNER TO pos_scope_reader;
ALTER FUNCTION pos_private.owner_business_stores(uuid,uuid,uuid,integer) OWNER TO pos_scope_reader;
ALTER FUNCTION pos_private.owner_business_has_tenant(uuid,uuid) OWNER TO pos_scope_reader;
REVOKE CREATE ON SCHEMA pos_private FROM pos_scope_reader;
SET LOCAL ROLE pos_scope_reader;
GRANT EXECUTE ON FUNCTION pos_private.owner_business_tenants(uuid,uuid,integer),
    pos_private.owner_business_stores(uuid,uuid,uuid,integer),
    pos_private.owner_business_has_tenant(uuid,uuid) TO pos_migrator;
RESET ROLE;

CREATE FUNCTION pos_private.list_owner_businesses(cursor_id uuid,page_size integer)
RETURNS TABLE(id uuid,name text,default_locale text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
    SELECT * FROM pos_private.owner_business_tenants(pos_private.owner_business_account(),cursor_id,page_size)
$$;
CREATE FUNCTION pos_private.list_owner_business_stores(tenant uuid,cursor_id uuid,page_size integer)
RETURNS TABLE(id uuid,name text,currency text,timezone text,day_cutoff text)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE account uuid;
BEGIN
    account:=pos_private.owner_business_account();
    IF account IS NULL OR NOT pos_private.owner_business_has_tenant(account,tenant) THEN
        RAISE EXCEPTION 'Business unavailable' USING ERRCODE='42501';
    END IF;
    RETURN QUERY SELECT * FROM pos_private.owner_business_stores(account,tenant,cursor_id,page_size);
END $$;
REVOKE ALL ON FUNCTION pos_private.list_owner_businesses(uuid,integer),
    pos_private.list_owner_business_stores(uuid,uuid,integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION pos_private.list_owner_businesses(uuid,integer),
    pos_private.list_owner_business_stores(uuid,uuid,integer) TO pos_owner_auth;
