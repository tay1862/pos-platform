ALTER TABLE pos.stores
    ADD COLUMN catalog_version bigint NOT NULL DEFAULT 1
        CHECK (catalog_version BETWEEN 1 AND 9007199254740991),
    ADD COLUMN routing_version bigint NOT NULL DEFAULT 1
        CHECK (routing_version >= 1 AND routing_version <= catalog_version);

ALTER TABLE pos.product_station_routes
    ADD COLUMN inherit_category boolean NOT NULL DEFAULT false,
    ADD CONSTRAINT product_route_inherit_check CHECK (NOT inherit_category OR NOT production_required);

-- Tenant-level edits affect every branch. Branch overrides, routes and station
-- changes advance only their own branch. Hold branch locks in a stable order.
GRANT UPDATE (catalog_version, routing_version) ON pos.stores TO pos_scope_reader;
CREATE POLICY catalog_version_update ON pos.stores FOR UPDATE TO pos_scope_reader
    USING (true) WITH CHECK (true);

CREATE FUNCTION pos_private.advance_sales_catalog() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    old_tenant uuid;
    old_store uuid;
    new_tenant uuid;
    new_store uuid;
    route_change boolean := TG_ARGV[1] = 'route';
    affected record;
BEGIN
    IF TG_OP = 'UPDATE' AND OLD IS NOT DISTINCT FROM NEW THEN
        RETURN NULL;
    END IF;
    IF TG_OP <> 'INSERT' THEN
        old_tenant := OLD.tenant_id;
        IF TG_ARGV[0] = 'store' THEN old_store := OLD.store_id; END IF;
    END IF;
    IF TG_OP <> 'DELETE' THEN
        new_tenant := NEW.tenant_id;
        IF TG_ARGV[0] = 'store' THEN new_store := NEW.store_id; END IF;
    END IF;
    IF TG_ARGV[1] = 'product' AND TG_OP = 'UPDATE' THEN
        route_change := OLD.category_id IS DISTINCT FROM NEW.category_id;
    END IF;
    FOR affected IN
        SELECT s.tenant_id, s.id FROM pos.stores s
        WHERE (s.tenant_id = old_tenant AND (old_store IS NULL OR s.id = old_store))
           OR (s.tenant_id = new_tenant AND (new_store IS NULL OR s.id = new_store))
        ORDER BY s.tenant_id, s.id
        -- Revisions do not change the referenced branch key. Command/FK
        -- checks may already hold compatible KEY SHARE locks on this row.
        FOR NO KEY UPDATE
    LOOP
        UPDATE pos.stores SET catalog_version = catalog_version + 1,
            routing_version = routing_version + CASE WHEN route_change THEN 1 ELSE 0 END
        WHERE (tenant_id, id) = (affected.tenant_id, affected.id);
    END LOOP;
    RETURN NULL;
END;
$$;

DO $catalog$
DECLARE
    entry record;
BEGIN
    FOR entry IN SELECT * FROM (VALUES
        ('categories', 'tenant', 'catalog'),
        ('products', 'tenant', 'product'),
        ('tax_profiles', 'tenant', 'catalog'),
        ('modifier_groups', 'tenant', 'catalog'),
        ('modifier_options', 'tenant', 'catalog'),
        ('product_modifier_groups', 'tenant', 'catalog'),
        ('store_products', 'store', 'catalog'),
        ('stations', 'store', 'route'),
        ('category_station_routes', 'store', 'route'),
        ('product_station_routes', 'store', 'route')
    ) AS affected(relation_name, scope_name, change_name)
    LOOP
        EXECUTE format(
            'CREATE TRIGGER sales_catalog_changed AFTER INSERT OR UPDATE OR DELETE ON pos.%I
             FOR EACH ROW EXECUTE FUNCTION pos_private.advance_sales_catalog(%L,%L)',
            entry.relation_name, entry.scope_name, entry.change_name
        );
    END LOOP;
END;
$catalog$;

REVOKE ALL ON FUNCTION pos_private.advance_sales_catalog() FROM PUBLIC;
GRANT CREATE ON SCHEMA pos_private TO pos_scope_reader;
ALTER FUNCTION pos_private.advance_sales_catalog() OWNER TO pos_scope_reader;
REVOKE CREATE ON SCHEMA pos_private FROM pos_scope_reader;
