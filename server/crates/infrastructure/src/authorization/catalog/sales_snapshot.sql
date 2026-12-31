-- Full initial/cache-refresh snapshot only. Read the same verified store and
-- normal RLS-scoped configuration once per relation before joining products.
-- Single-product sale/thumbnail resolution keeps sales_catalog.sql unchanged.
WITH scoped_store AS MATERIALIZED (
    SELECT s.tenant_id, s.id, s.catalog_version, s.routing_version, s.currency,
           COALESCE(counter.last_cursor, 0) AS cursor
    FROM pos.stores s
    LEFT JOIN pos.store_stream_counters counter
      ON (counter.tenant_id, counter.store_id) = (s.tenant_id, s.id)
    WHERE (s.tenant_id, s.id) = ($1, $2) AND s.status = 'ACTIVE'
      AND EXISTS (
          SELECT 1 FROM pos.memberships m
          WHERE (m.tenant_id, m.id, m.auth_version) = ($1, $3, $4)
            AND m.role IN ('OWNER','STAFF') AND m.status = 'ACTIVE'
      )
      AND ($5::uuid IS NULL OR EXISTS (
          SELECT 1 FROM pos.devices d
          WHERE (d.tenant_id, d.store_id, d.id, d.membership_id) = ($1,$2,$5,$3)
            AND d.status = 'ACTIVE'
      ))
), scoped_categories AS MATERIALIZED (
    SELECT c.tenant_id,c.id,c.name,c.sort_order,c.version
    FROM scoped_store s JOIN pos.categories c
      ON c.tenant_id=s.tenant_id AND c.archived_at IS NULL
), scoped_prices AS MATERIALIZED (
    SELECT sp.tenant_id,sp.product_id,sp.price_override,sp.availability,sp.version
    FROM scoped_store s JOIN pos.store_products sp
      ON (sp.tenant_id,sp.store_id)=(s.tenant_id,s.id)
), scoped_product_routes AS MATERIALIZED (
    SELECT pr.tenant_id,pr.product_id,pr.production_required,pr.station_id
    FROM scoped_store s JOIN pos.product_station_routes pr
      ON (pr.tenant_id,pr.store_id)=(s.tenant_id,s.id) AND NOT pr.inherit_category
), scoped_category_routes AS MATERIALIZED (
    SELECT cr.tenant_id,cr.category_id,cr.production_required,cr.station_id
    FROM scoped_store s JOIN pos.category_station_routes cr
      ON (cr.tenant_id,cr.store_id)=(s.tenant_id,s.id)
), scoped_stations AS MATERIALIZED (
    SELECT st.tenant_id,st.id,st.target_seconds
    FROM scoped_store s JOIN pos.stations st
      ON (st.tenant_id,st.store_id)=(s.tenant_id,s.id) AND st.active
), visible_products AS MATERIALIZED (
    SELECT p.id,p.category_id,p.name,p.normalized_sku,p.barcode,p.image_key,
           COALESCE(sp.price_override,p.base_price) AS effective_base_price_lak,
           COALESCE(sp.availability,true) AS available,
           p.version,COALESCE(sp.version,0) AS store_version,p.tax_profile_id,
           s.routing_version,
           CASE WHEN pr.product_id IS NOT NULL THEN pr.production_required
                ELSE cr.production_required END AS production_required,
           CASE WHEN pr.product_id IS NOT NULL THEN pr.station_id ELSE cr.station_id END AS routed_station
    FROM scoped_store s
    JOIN pos.products p ON p.tenant_id=s.tenant_id AND p.archived_at IS NULL
    JOIN scoped_categories c ON (c.tenant_id,c.id)=(p.tenant_id,p.category_id)
    LEFT JOIN scoped_prices sp ON (sp.tenant_id,sp.product_id)=(p.tenant_id,p.id)
    LEFT JOIN scoped_product_routes pr ON (pr.tenant_id,pr.product_id)=(p.tenant_id,p.id)
    LEFT JOIN scoped_category_routes cr ON (cr.tenant_id,cr.category_id)=(p.tenant_id,c.id)
), group_links AS MATERIALIZED (
    SELECT link.product_id,link.group_id,link.sort_order
    FROM visible_products p
    JOIN pos.product_modifier_groups link ON (link.tenant_id,link.product_id)=($1,p.id)
), group_lists AS (
    SELECT product_id,jsonb_agg(group_id ORDER BY sort_order,group_id) AS modifier_group_ids
    FROM group_links GROUP BY product_id
), group_views AS (
    SELECT g.id,g.name,g.min_select,g.max_select,g.version,COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
            'id',o.id,'name',o.name,'price_delta_lak',o.price_delta
        ) ORDER BY o.sort_order,o.id)
        FROM pos.modifier_options o
        WHERE (o.tenant_id,o.group_id)=(g.tenant_id,g.id) AND o.active
    ),'[]'::jsonb) AS options
    FROM pos.modifier_groups g
    WHERE g.tenant_id=$1 AND EXISTS (SELECT 1 FROM group_links l WHERE l.group_id=g.id)
), tax_views AS (
    SELECT t.id,t.name,t.rate_bps,t.inclusive,t.rounding_policy,t.version
    FROM pos.tax_profiles t WHERE t.tenant_id=$1
      AND EXISTS (SELECT 1 FROM visible_products p WHERE p.tax_profile_id=t.id)
), product_views AS (
    SELECT p.id,p.category_id,p.name,p.normalized_sku AS sku,p.barcode,p.image_key,
           p.effective_base_price_lak,p.available,p.version,p.store_version,p.tax_profile_id,
           COALESCE(gl.modifier_group_ids,'[]'::jsonb) AS modifier_group_ids,
           CASE
               WHEN p.production_required=false THEN
                   jsonb_build_object('kind','no_production','version',p.routing_version)
               WHEN p.production_required=true AND st.id IS NOT NULL THEN
                   jsonb_build_object('kind','station','station_id',st.id,
                                      'target_seconds',st.target_seconds,'version',p.routing_version)
               ELSE jsonb_build_object('kind','unconfigured','version',p.routing_version)
           END AS route
    FROM visible_products p
    LEFT JOIN group_lists gl ON gl.product_id=p.id
    LEFT JOIN scoped_stations st ON (st.tenant_id,st.id)=($1,p.routed_station)
)
SELECT jsonb_build_object(
    'tenant_id',s.tenant_id,'store_id',s.id,'catalog_version',s.catalog_version,
    'routing_version',s.routing_version,'cursor',s.cursor,
    'permission_epoch',$4::bigint,'currency',s.currency::text,
    'categories',COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
            'id',c.id,'name',c.name,'sort_order',c.sort_order,'version',c.version
        ) ORDER BY c.sort_order,c.id)
        FROM scoped_categories c
    ),'[]'::jsonb),
    'products',COALESCE((SELECT jsonb_agg(to_jsonb(p) ORDER BY p.sku,p.id) FROM product_views p),'[]'::jsonb),
    'modifier_groups',COALESCE((SELECT jsonb_agg(to_jsonb(g) ORDER BY g.id) FROM group_views g),'[]'::jsonb),
    'tax_profiles',COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.id) FROM tax_views t),'[]'::jsonb)
)
FROM scoped_store s
