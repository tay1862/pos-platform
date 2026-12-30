-- A physical return can be unresolved before any immutable reversal exists.
ALTER TABLE pos.registers ADD COLUMN refund_series_id uuid,
    ADD FOREIGN KEY (tenant_id,store_id,refund_series_id)
        REFERENCES pos.receipt_series (tenant_id,store_id,id) ON DELETE RESTRICT;
ALTER TABLE pos.shifts ADD COLUMN opened_business_date date, ADD COLUMN closed_business_date date,
    ADD COLUMN closed_by uuid, ADD COLUMN business_time_snapshot jsonb,
    ADD FOREIGN KEY (tenant_id,closed_by) REFERENCES pos.memberships (tenant_id,id) ON DELETE RESTRICT;
REVOKE DELETE ON pos.shifts FROM pos_runtime;

CREATE TABLE pos.refund_return_requests (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    id uuid NOT NULL,
    receipt_id uuid NOT NULL,
    register_id uuid NOT NULL,
    shift_id uuid NOT NULL,
    requested_by uuid NOT NULL,
    reason text NOT NULL,
    version bigint NOT NULL DEFAULT 1 CHECK (version BETWEEN 1 AND 9007199254740991),
    status text NOT NULL DEFAULT 'PENDING' CHECK (status IN ('PENDING','REVIEW','CANCELLED','COMMITTED')),
    PRIMARY KEY (tenant_id,store_id,id),
    FOREIGN KEY (tenant_id,store_id,receipt_id) REFERENCES pos.receipts (tenant_id,store_id,id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id,store_id,shift_id,register_id)
        REFERENCES pos.shifts (tenant_id,store_id,id,register_id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id,requested_by) REFERENCES pos.memberships (tenant_id,id) ON DELETE RESTRICT
);
CREATE UNIQUE INDEX refund_return_one_unresolved ON pos.refund_return_requests (tenant_id,store_id,receipt_id)
    WHERE status IN ('PENDING','REVIEW');
CREATE INDEX refund_return_open_shift ON pos.refund_return_requests (tenant_id,store_id,shift_id)
    WHERE status IN ('PENDING','REVIEW');
ALTER TABLE pos.refund_return_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE pos.refund_return_requests FORCE ROW LEVEL SECURITY;
CREATE POLICY scoped_refund_return ON pos.refund_return_requests TO pos_runtime
    USING (pos_private.can_access(tenant_id,store_id,false))
    WITH CHECK (pos_private.can_access(tenant_id,store_id,false));
GRANT SELECT, INSERT ON pos.refund_return_requests TO pos_runtime;
GRANT UPDATE (status,version) ON pos.refund_return_requests TO pos_runtime;

-- Keep the invariant even if a writer uses SQL instead of the application service.
CREATE FUNCTION pos_private.check_refund_tender_origin() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pos.refunds f JOIN pos.receipts r
          ON (f.tenant_id,f.store_id,f.receipt_id)=(r.tenant_id,r.store_id,r.id)
        JOIN pos.payment_tenders t ON (t.tenant_id,t.store_id,t.payment_id)=(r.tenant_id,r.store_id,r.payment_id)
        WHERE (f.tenant_id,f.store_id,f.id,t.id,t.method,t.amount_applied)=
              (NEW.tenant_id,NEW.store_id,NEW.refund_id,NEW.original_tender_id,NEW.method,NEW.amount)
    ) THEN
        RAISE EXCEPTION 'Refund tender must exactly reverse its original receipt tender' USING ERRCODE='23514';
    END IF;
    RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION pos_private.check_refund_tender_origin() FROM PUBLIC;
CREATE TRIGGER refund_tender_exact_origin BEFORE INSERT ON pos.refund_tenders
    FOR EACH ROW EXECUTE FUNCTION pos_private.check_refund_tender_origin();

CREATE FUNCTION pos_private.guard_fin03_shift() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF OLD.closed_at IS NOT NULL OR
       ROW(OLD.tenant_id,OLD.store_id,OLD.id,OLD.register_id,OLD.opened_by,OLD.opening_cash,
           OLD.opened_at,OLD.opened_business_date,OLD.business_time_snapshot)
       IS DISTINCT FROM
       ROW(NEW.tenant_id,NEW.store_id,NEW.id,NEW.register_id,NEW.opened_by,NEW.opening_cash,
           NEW.opened_at,NEW.opened_business_date,NEW.business_time_snapshot)
    THEN
        RAISE EXCEPTION 'Shift opening and closed history are immutable' USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION pos_private.guard_fin03_shift() FROM PUBLIC;
CREATE TRIGGER guard_fin03_shift BEFORE UPDATE ON pos.shifts
    FOR EACH ROW EXECUTE FUNCTION pos_private.guard_fin03_shift();

CREATE FUNCTION pos_private.guard_fin03_return() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF OLD.status NOT IN ('PENDING','REVIEW') OR NEW.status='PENDING'
       OR NEW.version<>OLD.version+1 OR
       ROW(OLD.tenant_id,OLD.store_id,OLD.id,OLD.receipt_id,OLD.register_id,OLD.shift_id,OLD.requested_by,OLD.reason)
       IS DISTINCT FROM
       ROW(NEW.tenant_id,NEW.store_id,NEW.id,NEW.receipt_id,NEW.register_id,NEW.shift_id,NEW.requested_by,NEW.reason)
    THEN
        RAISE EXCEPTION 'Refund request identity and final outcomes are immutable' USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION pos_private.guard_fin03_return() FROM PUBLIC;
CREATE TRIGGER guard_fin03_return BEFORE UPDATE ON pos.refund_return_requests
    FOR EACH ROW EXECUTE FUNCTION pos_private.guard_fin03_return();

-- Check new reversals at commit so a partial write or missing document/ledger
-- cannot persist. Historic refunds remain unchanged.
CREATE FUNCTION pos_private.check_full_fin03_refund() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    original_payment uuid;
    original_total bigint;
    return_total numeric;
    cash_total numeric;
    returns bigint;
    ledger_rows bigint;
    ledger_cash numeric;
BEGIN
    SELECT p.id, p.amount INTO original_payment, original_total
      FROM pos.receipts r JOIN pos.payments p
        ON (r.tenant_id,r.store_id,r.payment_id)=(p.tenant_id,p.store_id,p.id)
      WHERE (r.tenant_id,r.store_id,r.id)=(NEW.tenant_id,NEW.store_id,NEW.receipt_id)
        AND r.total=p.amount;
    SELECT count(*),coalesce(sum(amount),0),coalesce(sum(amount) FILTER (WHERE method='CASH'),0)
        INTO returns,return_total,cash_total
      FROM pos.refund_tenders WHERE (tenant_id,store_id,refund_id)=(NEW.tenant_id,NEW.store_id,NEW.id);
    SELECT count(*),coalesce(sum(signed_amount),0) INTO ledger_rows,ledger_cash
      FROM pos.cash_movements WHERE (tenant_id,store_id,shift_id,source_id)=(NEW.tenant_id,NEW.store_id,NEW.shift_id,NEW.id)
        AND source_type='REFUND' AND type='REFUND' AND created_at=NEW.committed_at;
    IF original_total IS DISTINCT FROM NEW.amount OR return_total<>NEW.amount
       OR returns<>(SELECT count(*) FROM pos.payment_tenders
          WHERE (tenant_id,store_id,payment_id)=(NEW.tenant_id,NEW.store_id,original_payment))
       OR ledger_rows<>(CASE WHEN cash_total=0 THEN 0 ELSE 1 END) OR ledger_cash<>-cash_total
       OR NOT EXISTS (SELECT 1 FROM pos.refund_receipts
          WHERE (tenant_id,store_id,refund_id)=(NEW.tenant_id,NEW.store_id,NEW.id))
    THEN
        RAISE EXCEPTION 'Refund must reverse the full original receipt and match cash ledger and document' USING ERRCODE='23514';
    END IF;
    RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION pos_private.check_full_fin03_refund() FROM PUBLIC;
CREATE CONSTRAINT TRIGGER check_full_fin03_refund AFTER INSERT ON pos.refunds
    DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION pos_private.check_full_fin03_refund();
