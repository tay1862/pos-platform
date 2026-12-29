ALTER TABLE pos.store_event_stream ADD COLUMN schema_version integer NOT NULL DEFAULT 1
    CHECK (schema_version >= 1);

-- A shared catalog edit fans out within the authenticated tenant. Normal
-- runtime writes still use the selected branch's regular RLS policies.
GRANT SELECT (tenant_id, store_id, last_cursor),
      INSERT (tenant_id, store_id, last_cursor),
      UPDATE (last_cursor) ON pos.store_stream_counters TO pos_scope_reader;
GRANT INSERT (tenant_id, store_id, cursor, event_id, event_type, aggregate_id,
              aggregate_version, audience, payload, committed_at) ON pos.store_event_stream TO pos_scope_reader;
GRANT INSERT (tenant_id, store_id, id, event_id, consumer) ON pos.outbox_events TO pos_scope_reader;

CREATE POLICY catalog_counter_scope ON pos.store_stream_counters TO pos_scope_reader
    USING (tenant_id = pos_private.scope_uuid('app.tenant_id'))
    WITH CHECK (tenant_id = pos_private.scope_uuid('app.tenant_id'));
CREATE POLICY catalog_stream_scope ON pos.store_event_stream FOR INSERT TO pos_scope_reader
    WITH CHECK (tenant_id = pos_private.scope_uuid('app.tenant_id') AND event_type = 'catalog.updated');
CREATE POLICY catalog_outbox_scope ON pos.outbox_events FOR INSERT TO pos_scope_reader
    WITH CHECK (tenant_id = pos_private.scope_uuid('app.tenant_id') AND consumer = 'store_notifications');

CREATE FUNCTION pos_private.append_catalog_update(resource_id uuid, change_name text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    scoped_tenant uuid := pos_private.scope_uuid('app.tenant_id');
    scoped_store uuid := pos_private.scope_uuid('app.store_id');
    scoped_member uuid := pos_private.scope_uuid('app.membership_id');
    shared boolean;
    member_role text;
    branch record;
    event uuid;
    event_cursor bigint;
BEGIN
    CASE change_name
        WHEN 'catalog.category_saved', 'catalog.product_saved',
             'catalog.tax_profile_saved', 'catalog.modifier_group_saved' THEN shared := true;
        WHEN 'catalog.branch_price_saved', 'catalog.availability_saved',
             'catalog.category_route_saved', 'catalog.product_route_saved' THEN shared := false;
        ELSE RAISE EXCEPTION 'Unsupported catalog event' USING ERRCODE = '22023';
    END CASE;
    SELECT role INTO member_role FROM pos.memberships
    WHERE (tenant_id, id) = (scoped_tenant, scoped_member);
    IF scoped_store IS NULL OR NOT pos_private.can_access(scoped_tenant, scoped_store, false)
       OR (member_role IS DISTINCT FROM 'OWNER'
            AND (member_role IS DISTINCT FROM 'STAFF' OR change_name <> 'catalog.availability_saved'))
    THEN
        RAISE EXCEPTION 'Catalog event scope is unavailable' USING ERRCODE = '42501';
    END IF;

    -- Acquire the counter locks last, in the same branch order for every edit.
    FOR branch IN
        SELECT id, catalog_version, routing_version FROM pos.stores
        WHERE tenant_id = scoped_tenant AND (shared OR id = scoped_store)
        ORDER BY id
    LOOP
        INSERT INTO pos.store_stream_counters AS counter (tenant_id, store_id, last_cursor)
        VALUES (scoped_tenant, branch.id, 1)
        ON CONFLICT (tenant_id, store_id) DO UPDATE SET last_cursor = counter.last_cursor + 1
        RETURNING last_cursor INTO event_cursor;

        event := gen_random_uuid();
        INSERT INTO pos.store_event_stream (
            tenant_id, store_id, cursor, event_id, event_type, aggregate_id, aggregate_version,
            audience, payload, committed_at
        ) VALUES (
            scoped_tenant, branch.id, event_cursor, event, 'catalog.updated', branch.id, branch.catalog_version,
            '{"roles":["OWNER","STAFF"],"capability":"catalog.read"}'::jsonb,
            jsonb_build_object('resource_id', resource_id, 'change', change_name,
                'catalog_version', branch.catalog_version, 'routing_version', branch.routing_version),
            clock_timestamp()
        );
        INSERT INTO pos.outbox_events (tenant_id, store_id, id, event_id, consumer)
        VALUES (scoped_tenant, branch.id, gen_random_uuid(), event, 'store_notifications');
    END LOOP;
END;
$$;

REVOKE ALL ON FUNCTION pos_private.append_catalog_update(uuid, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION pos_private.append_catalog_update(uuid, text) TO pos_runtime;
GRANT CREATE ON SCHEMA pos_private TO pos_scope_reader;
ALTER FUNCTION pos_private.append_catalog_update(uuid, text) OWNER TO pos_scope_reader;
REVOKE CREATE ON SCHEMA pos_private FROM pos_scope_reader;
