-- Administrative aggregate of successful thumbnail command receipts.
-- Run only on an explicitly authorized disposable/staging database.
-- Receipt records are not object counts; noncurrent history is NOT an
-- orphan/delete decision and no object-store requests are made.
\set ON_ERROR_STOP on
BEGIN TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY;
SET LOCAL row_security = off;

WITH receipts AS MATERIALIZED (
    SELECT c.tenant_id,c.command_id,c.result,
           CASE WHEN jsonb_typeof(c.result->'id')='string'
                  AND c.result->>'id' ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
                THEN (c.result->>'id')::uuid END AS product_id
    FROM pos.processed_commands c
    WHERE c.action='catalog.product_image_saved'
), classified AS MATERIALIZED (
    SELECT CASE
      WHEN p.id IS NOT NULL
        AND r.tenant_id <> '00000000-0000-0000-0000-000000000000'::uuid
        AND r.product_id <> '00000000-0000-0000-0000-000000000000'::uuid
        AND r.command_id <> '00000000-0000-0000-0000-000000000000'::uuid
        AND jsonb_typeof(r.result->'image_key')='string'
        AND r.result->>'image_key' = format('tenants/%s/products/%s/assets/%s/thumbnail.jpg',
                                           r.tenant_id,r.product_id,r.command_id)
        AND jsonb_typeof(r.result->'version')='number'
        AND r.result->>'version' ~ '^[1-9][0-9]{0,15}$'
        AND r.result->'version' BETWEEN '1'::jsonb AND to_jsonb(p.version)
        AND r.result->'version' <= '9007199254740991'::jsonb
      THEN CASE WHEN p.image_key = r.result->>'image_key' THEN 'CURRENT'
                WHEN r.result->'version' < to_jsonb(p.version) THEN 'NONCURRENT_HISTORY'
                ELSE 'REVIEW' END
      ELSE 'REVIEW' END AS classification
    FROM receipts r
    LEFT JOIN pos.products p ON (p.tenant_id,p.id)=(r.tenant_id,r.product_id)
)
SELECT count(*) AS thumbnail_command_receipts,
       count(*) FILTER (WHERE classification='CURRENT') AS current_reference_receipts,
       count(*) FILTER (WHERE classification='NONCURRENT_HISTORY') AS noncurrent_history_receipts,
       count(*) FILTER (WHERE classification='REVIEW') AS receipts_requiring_review
FROM classified;
ROLLBACK;
