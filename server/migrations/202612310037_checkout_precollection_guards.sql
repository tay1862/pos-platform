-- Prevent reuse of a manually verified bank credit reference across the
-- same business. Until account/provider policy is explicitly approved, a
-- normalized collision is an unresolved review, never a second payment.
-- Existing historical rows are not changed; duplicate retained references
-- block the unique index migration and require explicit reconciliation.
CREATE UNIQUE INDEX payment_tenders_unique_transfer_ref
    ON pos.payment_tenders (tenant_id,lower(btrim(reference)))
    WHERE method='TRANSFER' AND reference IS NOT NULL;
ALTER TABLE pos.payment_tenders ADD CONSTRAINT payment_tenders_transfer_verified_reference
    CHECK (method<>'TRANSFER' OR (reference IS NOT NULL AND char_length(btrim(reference)) BETWEEN 1 AND 240
         AND verification_type='MANUAL_VERIFIED' AND verified_by IS NOT NULL)) NOT VALID;

-- Reject invalid time-zone configuration before it can strand a settlement
-- after funds are received. Retained data is not rewritten; quote creation
-- also validates the current store value before a collectible checkout.
CREATE FUNCTION pos_private.validate_business_timezone() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
BEGIN
    IF NOT EXISTS(SELECT 1 FROM pg_catalog.pg_timezone_names t WHERE t.name=NEW.timezone) THEN
        RAISE EXCEPTION 'Unrecognized business timezone' USING ERRCODE='22023';
    END IF;
    RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION pos_private.validate_business_timezone() FROM PUBLIC;
CREATE TRIGGER store_business_timezone_guard BEFORE INSERT OR UPDATE OF timezone ON pos.stores
    FOR EACH ROW EXECUTE FUNCTION pos_private.validate_business_timezone();
