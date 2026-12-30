-- Read-only release gate. Run only on an explicitly authorized staging
-- database using its designated administrative audit identity. This audit
-- never updates historical rows or chooses a tax policy. Invoke via psql;
-- treat any nonzero exit as an invalid audit, never consume partial results.
\set ON_ERROR_STOP on
BEGIN TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY;
-- This does not bypass authorization. PostgreSQL rejects a query if RLS
-- would filter rows for this identity rather than silently undercounting.
SET LOCAL row_security = off;
SELECT convalidated AS current_tax_constraint_validated
FROM pg_constraint
WHERE conrelid = 'pos.tax_profiles'::regclass
  AND conname = 'tax_profiles_fin01_policy';

SELECT count(*) AS incompatible_current_tax_profiles
FROM pos.tax_profiles
WHERE NOT (rate_bps BETWEEN 0 AND 10000 AND rounding_policy IN (
    'half_up','group_half_up','synthetic_half_up','half_even','group_half_even','bankers',
    'floor','group_floor','down','ceil','group_ceil','up',
    'unit_half_up','unit_half_even','unit_floor','unit_ceil'
));

-- Count historical snapshots needing review; '{}' is the explicit exempt
-- snapshot. A nonempty malformed snapshot is not an exemption.
SELECT count(*) AS historical_tax_snapshots_requiring_review
FROM pos.order_lines
WHERE tax_snapshot <> '{}'::jsonb AND NOT COALESCE((
    jsonb_typeof(tax_snapshot->'id') = 'string'
    AND (tax_snapshot->>'id') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    AND (tax_snapshot->>'id') <> '00000000-0000-0000-0000-000000000000'
    AND jsonb_typeof(tax_snapshot->'version') = 'number'
    AND (tax_snapshot->>'version') ~ '^[1-9][0-9]{0,18}$'
    AND tax_snapshot->'version' <= '9223372036854775807'::jsonb
    AND jsonb_typeof(tax_snapshot->'rate_bps') = 'number'
    AND (tax_snapshot->>'rate_bps') ~ '^[0-9]{1,5}$'
    AND tax_snapshot->'rate_bps' BETWEEN '0'::jsonb AND '10000'::jsonb
    AND jsonb_typeof(tax_snapshot->'inclusive') = 'boolean'
    AND jsonb_typeof(tax_snapshot->'rounding_policy') = 'string'
    AND btrim(tax_snapshot->>'rounding_policy') IN (
        'half_up','group_half_up','synthetic_half_up','half_even','group_half_even','bankers',
        'floor','group_floor','down','ceil','group_ceil','up',
        'unit_half_up','unit_half_even','unit_floor','unit_ceil')
    AND (NOT (tax_snapshot ? 'name') OR jsonb_typeof(tax_snapshot->'name') = 'string')
    AND tax_snapshot - ARRAY['id','version','rate_bps','inclusive','rounding_policy','name'] = '{}'::jsonb
),false);
ROLLBACK;
