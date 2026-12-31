-- Factor the existing products tenant-scope predicate into its invariant
-- statement-level portion and row tenant equality. The authoritative
-- can_access function is unchanged and still validates current account,
-- membership, tenant and selected-store facts on every statement.
--
-- This is equivalent because can_access(row_tenant,NULL,false) itself
-- requires row_tenant to equal the validated app.tenant_id. A missing or
-- invalid context, or an unauthorized selected tenant, yields no candidate
-- row; PostgreSQL RLS rejects NULL just as rejection by the original EXISTS.
-- Keep the existing WITH CHECK expression for mutations, every role/grant,
-- FORCE RLS and other table policies unchanged.
ALTER POLICY scoped_access ON pos.products
USING (
    tenant_id = (
        SELECT candidate
        FROM (
            SELECT CASE WHEN value ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
                   THEN value::uuid END AS candidate
            FROM (SELECT pg_catalog.current_setting('app.tenant_id', true) AS value) AS setting
        ) AS scope
        WHERE pos_private.can_access(candidate, NULL::uuid, false)
    )
);
