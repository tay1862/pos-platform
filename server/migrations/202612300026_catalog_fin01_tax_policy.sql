-- Pre-FIN-02: keep writable catalog policy within the verified FIN-01 representation.
-- Retained invalid configurations are NOT reinterpreted or rewritten; they block
-- sale resolution and require explicit owner remediation before staging.
ALTER TABLE pos.tax_profiles ADD CONSTRAINT tax_profiles_fin01_policy
    CHECK (rate_bps BETWEEN 0 AND 10000 AND rounding_policy IN (
       'half_up','group_half_up','synthetic_half_up',
       'half_even','group_half_even','bankers',
       'floor','group_floor','down','ceil','group_ceil','up',
       'unit_half_up','unit_half_even','unit_floor','unit_ceil'
    )) NOT VALID;

-- New writes must satisfy the constraint regardless of validation status.
-- Clean upgrades validate immediately; retained invalid rows stay visible for repair.
DO $$
BEGIN
    -- VALIDATE scans retained rows even under FORCE RLS, unlike a SELECT
    -- performed by the unprivileged migration owner. Catch only check violations.
    BEGIN
        ALTER TABLE pos.tax_profiles VALIDATE CONSTRAINT tax_profiles_fin01_policy;
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE 'Retained tax profiles require explicit owner remediation before FIN-02';
    END;
END $$;
