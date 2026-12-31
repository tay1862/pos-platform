-- Read-only database-side readiness report for the explicitly authorized
-- synthetic/staging database administrator. Output counts only. This does
-- not inspect private storage, modify references, or authorize object deletion.
\set ON_ERROR_STOP on
BEGIN TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY;
-- Fail rather than report a misleading partial count from an RLS scope.
SET LOCAL row_security = off;

WITH references_to_review AS MATERIALIZED (
    SELECT p.tenant_id, p.id, p.version, p.image_key,
      p.tenant_id <> '00000000-0000-0000-0000-000000000000'::uuid
      AND p.id <> '00000000-0000-0000-0000-000000000000'::uuid
      AND pos_private.product_media_key_matches(p.tenant_id,p.id,p.image_key) AS canonical
    FROM pos.products p
    WHERE p.image_key IS NOT NULL
), canonical_references AS MATERIALIZED (
    SELECT tenant_id,id,version,image_key,
      split_part(image_key,'/',6)::uuid AS asset_command_id
    FROM references_to_review WHERE canonical
), receipt_review AS (
    SELECT r.tenant_id,r.id
    FROM canonical_references r
    WHERE NOT EXISTS (
        SELECT 1 FROM pos.processed_commands c
        WHERE (c.tenant_id,c.command_id)=(r.tenant_id,r.asset_command_id)
          AND c.action='catalog.product_image_saved'
          AND jsonb_typeof(c.result->'id')='string'
          AND c.result->>'id'=r.id::text
          AND jsonb_typeof(c.result->'image_key')='string'
          AND c.result->>'image_key'=r.image_key
          AND jsonb_typeof(c.result->'version')='number'
          AND c.result->>'version' ~ '^[1-9][0-9]{0,15}$'
          AND c.result->'version' BETWEEN '1'::jsonb AND to_jsonb(r.version)
          AND c.result->'version' <= '9007199254740991'::jsonb
    )
)
SELECT
    (SELECT count(*) FROM references_to_review) AS current_image_references,
    (SELECT count(*) FROM references_to_review WHERE NOT canonical) AS noncanonical_current_references,
    (SELECT count(*) FROM receipt_review) AS canonical_references_requiring_receipt_review;
ROLLBACK;
