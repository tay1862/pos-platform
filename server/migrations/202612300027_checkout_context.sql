-- Existing checkout rows remain readable by maintenance tooling. FIN-02 only
-- settles rows with an explicit, scoped register/shift and a typed frozen quote.
ALTER TABLE pos.shifts ADD CONSTRAINT shifts_register_identity
    UNIQUE (tenant_id, store_id, id, register_id);

ALTER TABLE pos.checkout_sessions
    ADD COLUMN version bigint NOT NULL DEFAULT 1 CHECK (version BETWEEN 1 AND 9007199254740991),
    ADD COLUMN register_id uuid,
    ADD COLUMN shift_id uuid,
    ADD CONSTRAINT checkout_shift_context_pair CHECK ((register_id IS NULL) = (shift_id IS NULL)),
    ADD CONSTRAINT checkout_shift_context_fk FOREIGN KEY (tenant_id, store_id, shift_id, register_id)
        REFERENCES pos.shifts (tenant_id, store_id, id, register_id) ON DELETE RESTRICT;

CREATE INDEX checkout_shift_context_idx ON pos.checkout_sessions (tenant_id, store_id, shift_id, register_id);

-- Keep the participant's fiscal quote and register context stable throughout review.
CREATE FUNCTION pos_private.guard_checkout_quote() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF ROW(OLD.tenant_id, OLD.store_id, OLD.id, OLD.ticket_id, OLD.ticket_version,
           OLD.total_due, OLD.actor_id, OLD.expires_at, OLD.quote_snapshot, OLD.register_id, OLD.shift_id)
        IS DISTINCT FROM
       ROW(NEW.tenant_id, NEW.store_id, NEW.id, NEW.ticket_id, NEW.ticket_version,
           NEW.total_due, NEW.actor_id, NEW.expires_at, NEW.quote_snapshot, NEW.register_id, NEW.shift_id)
    THEN
        RAISE EXCEPTION 'Checkout quote and context are immutable' USING ERRCODE = '55000';
    END IF;
    RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION pos_private.guard_checkout_quote() FROM PUBLIC;
CREATE TRIGGER immutable_checkout_quote BEFORE UPDATE ON pos.checkout_sessions
    FOR EACH ROW EXECUTE FUNCTION pos_private.guard_checkout_quote();
REVOKE DELETE ON pos.checkout_sessions, pos.payment_attempts FROM pos_runtime;
REVOKE UPDATE ON pos.payment_attempts FROM pos_runtime;
CREATE TRIGGER immutable_payment_attempt BEFORE UPDATE OR DELETE ON pos.payment_attempts
    FOR EACH ROW EXECUTE FUNCTION pos_private.reject_history_mutation();
