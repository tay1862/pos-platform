CREATE FUNCTION pos_private.owner_store_choices(
    account uuid, after_tenant uuid, after_store uuid, page_size bigint
) RETURNS TABLE(tenant_id uuid, store_id uuid, tenant_name text, store_name text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
    SELECT t.id, s.id, t.name, s.name
    FROM pos.memberships m
    JOIN pos.users u ON u.id = m.user_id AND u.status = 'ACTIVE'
    JOIN pos.tenants t ON t.id = m.tenant_id AND t.status = 'ACTIVE'
    JOIN pos.store_memberships a ON (a.tenant_id,a.membership_id) = (m.tenant_id,m.id)
    JOIN pos.stores s ON (s.tenant_id,s.id) = (a.tenant_id,a.store_id) AND s.status = 'ACTIVE'
    WHERE m.user_id = account AND m.role = 'OWNER' AND m.status = 'ACTIVE'
      AND (after_tenant IS NULL OR (t.id,s.id) > (after_tenant,after_store))
    ORDER BY t.id,s.id
    LIMIT LEAST(GREATEST(page_size,1),101);
$$;

REVOKE ALL ON FUNCTION pos_private.owner_store_choices(uuid, uuid, uuid, bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION pos_private.owner_store_choices(uuid, uuid, uuid, bigint) TO pos_owner_auth;
GRANT CREATE ON SCHEMA pos_private TO pos_scope_reader;
ALTER FUNCTION pos_private.owner_store_choices(uuid, uuid, uuid, bigint) OWNER TO pos_scope_reader;
REVOKE CREATE ON SCHEMA pos_private FROM pos_scope_reader;
