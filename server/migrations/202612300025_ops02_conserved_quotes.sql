-- OPS-02: one immutable original unit allocation freeze in the existing adjustment model.
ALTER TABLE pos.ticket_adjustments ADD CONSTRAINT ticket_adjustment_unit_quote_shape
    CHECK (kind <> 'UNIT_QUOTE_V1' OR (
        jsonb_typeof(policy_snapshot->'unit_id') = 'string'
        AND (policy_snapshot->>'unit_id') IS NOT NULL
        AND jsonb_typeof(policy_snapshot->'discount_lak') = 'number'
        AND (policy_snapshot->>'discount_lak') IS NOT NULL
        AND (policy_snapshot->>'discount_lak')::numeric = amount
        AND supersedes_id IS NULL
    ));
CREATE UNIQUE INDEX ticket_adjustments_original_unit_quote
    ON pos.ticket_adjustments (tenant_id, store_id, ((policy_snapshot->>'unit_id')::uuid))
    WHERE kind = 'UNIT_QUOTE_V1';
