-- CORE-01: production and finance. See Master Blueprint section 11.

CREATE TABLE pos.production_jobs (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    id uuid NOT NULL,
    order_unit_id uuid NOT NULL,
    station_id uuid NOT NULL,
    status text NOT NULL DEFAULT 'WAITING' CHECK (status IN ('WAITING', 'PREPARING', 'READY', 'SERVED', 'CANCELLED')),
    target_seconds integer NOT NULL CHECK (target_seconds >= 1),
    queued_at timestamptz NOT NULL DEFAULT now(),
    started_at timestamptz,
    ready_at timestamptz,
    served_at timestamptz,
    version bigint NOT NULL DEFAULT 1 CHECK (version >= 1),
    UNIQUE (tenant_id, store_id, order_unit_id),
    PRIMARY KEY (tenant_id, store_id, id),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, order_unit_id)
        REFERENCES pos.order_units (tenant_id, store_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, station_id)
        REFERENCES pos.stations (tenant_id, store_id, id) ON DELETE RESTRICT
);
CREATE INDEX production_jobs__fk_0 ON pos.production_jobs (tenant_id, store_id, station_id);

CREATE TABLE pos.production_events (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    id uuid NOT NULL,
    job_id uuid NOT NULL,
    from_status text CHECK (from_status IN ('WAITING', 'PREPARING', 'READY', 'SERVED', 'CANCELLED')),
    to_status text NOT NULL CHECK (to_status IN ('WAITING', 'PREPARING', 'READY', 'SERVED', 'CANCELLED')),
    actor_id uuid NOT NULL,
    reason text,
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, store_id, id),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, job_id)
        REFERENCES pos.production_jobs (tenant_id, store_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, actor_id)
        REFERENCES pos.memberships (tenant_id, id) ON DELETE RESTRICT
);
CREATE INDEX production_events__fk_0 ON pos.production_events (tenant_id, store_id, job_id);
CREATE INDEX production_events__fk_1 ON pos.production_events (tenant_id, actor_id);

CREATE TABLE pos.shifts (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    id uuid NOT NULL,
    register_id uuid NOT NULL,
    opened_by uuid NOT NULL,
    opening_cash bigint NOT NULL CHECK (opening_cash >= 0),
    expected_at_close bigint,
    actual_cash bigint CHECK (actual_cash >= 0),
    opened_at timestamptz NOT NULL DEFAULT now(),
    closed_at timestamptz,
    version bigint NOT NULL DEFAULT 1 CHECK (version >= 1),
    CHECK (closed_at >= opened_at),
    CHECK ((closed_at IS NULL AND expected_at_close IS NULL AND actual_cash IS NULL) OR (closed_at IS NOT NULL AND expected_at_close IS NOT NULL AND actual_cash IS NOT NULL)),
    PRIMARY KEY (tenant_id, store_id, id),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, register_id)
        REFERENCES pos.registers (tenant_id, store_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, opened_by)
        REFERENCES pos.memberships (tenant_id, id) ON DELETE RESTRICT
);
CREATE INDEX shifts__fk_0 ON pos.shifts (tenant_id, store_id, register_id);
CREATE INDEX shifts__fk_1 ON pos.shifts (tenant_id, opened_by);

CREATE TABLE pos.checkout_sessions (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    id uuid NOT NULL,
    ticket_id uuid NOT NULL,
    ticket_version bigint NOT NULL CHECK (ticket_version >= 1),
    total_due bigint NOT NULL CHECK (total_due >= 0),
    status text NOT NULL CHECK (status IN ('ACTIVE', 'REVIEW', 'COMMITTED', 'CANCELLED', 'EXPIRED')),
    actor_id uuid NOT NULL,
    expires_at timestamptz NOT NULL,
    quote_snapshot jsonb NOT NULL CHECK (jsonb_typeof(quote_snapshot) = 'object'),
    funds_review boolean NOT NULL DEFAULT false,
    UNIQUE (tenant_id, store_id, id, ticket_id),
    PRIMARY KEY (tenant_id, store_id, id),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, ticket_id)
        REFERENCES pos.tickets (tenant_id, store_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, actor_id)
        REFERENCES pos.memberships (tenant_id, id) ON DELETE RESTRICT
);
CREATE INDEX checkout_sessions__fk_0 ON pos.checkout_sessions (tenant_id, store_id, ticket_id);
CREATE INDEX checkout_sessions__fk_1 ON pos.checkout_sessions (tenant_id, actor_id);

CREATE TABLE pos.payment_attempts (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    id uuid NOT NULL,
    checkout_id uuid NOT NULL,
    command_id uuid NOT NULL,
    outcome text NOT NULL,
    reference text,
    review_reason text,
    UNIQUE (tenant_id, store_id, command_id),
    PRIMARY KEY (tenant_id, store_id, id),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, checkout_id)
        REFERENCES pos.checkout_sessions (tenant_id, store_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, command_id)
        REFERENCES pos.processed_commands (tenant_id, store_id, command_id) DEFERRABLE INITIALLY DEFERRED
);
CREATE INDEX payment_attempts__fk_0 ON pos.payment_attempts (tenant_id, store_id, checkout_id);

CREATE TABLE pos.payments (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    id uuid NOT NULL,
    ticket_id uuid NOT NULL,
    checkout_id uuid NOT NULL,
    shift_id uuid NOT NULL,
    amount bigint NOT NULL CHECK (amount >= 0),
    currency char(3) NOT NULL DEFAULT 'LAK' CHECK (currency = 'LAK'),
    committed_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (tenant_id, store_id, ticket_id),
    UNIQUE (tenant_id, store_id, checkout_id),
    PRIMARY KEY (tenant_id, store_id, id),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, ticket_id)
        REFERENCES pos.tickets (tenant_id, store_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, checkout_id, ticket_id)
        REFERENCES pos.checkout_sessions (tenant_id, store_id, id, ticket_id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, shift_id)
        REFERENCES pos.shifts (tenant_id, store_id, id) ON DELETE RESTRICT
);
CREATE INDEX payments__fk_0 ON pos.payments (tenant_id, store_id, checkout_id, ticket_id);
CREATE INDEX payments__fk_1 ON pos.payments (tenant_id, store_id, shift_id);

CREATE TABLE pos.payment_tenders (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    id uuid NOT NULL,
    payment_id uuid NOT NULL,
    method text NOT NULL CHECK (method IN ('CASH', 'TRANSFER')),
    amount_applied bigint NOT NULL CHECK (amount_applied >= 1),
    received_amount bigint CHECK (received_amount >= 0),
    change_amount bigint NOT NULL DEFAULT 0 CHECK (change_amount >= 0),
    verification_type text NOT NULL,
    verified_by uuid,
    reference text,
    UNIQUE (tenant_id, store_id, id, method),
    CHECK ((method = 'CASH' AND received_amount IS NOT NULL AND received_amount - change_amount = amount_applied) OR (method = 'TRANSFER' AND change_amount = 0 AND (received_amount IS NULL OR received_amount = amount_applied))),
    PRIMARY KEY (tenant_id, store_id, id),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, payment_id)
        REFERENCES pos.payments (tenant_id, store_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, verified_by)
        REFERENCES pos.memberships (tenant_id, id) ON DELETE RESTRICT
);
CREATE INDEX payment_tenders__fk_0 ON pos.payment_tenders (tenant_id, store_id, payment_id);
CREATE INDEX payment_tenders__fk_1 ON pos.payment_tenders (tenant_id, verified_by);

CREATE TABLE pos.receipts (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    id uuid NOT NULL,
    payment_id uuid NOT NULL,
    series_id uuid NOT NULL,
    receipt_no bigint NOT NULL CHECK (receipt_no >= 1),
    subtotal bigint NOT NULL CHECK (subtotal >= 0),
    discount bigint NOT NULL CHECK (discount >= 0),
    tax bigint NOT NULL CHECK (tax >= 0),
    total bigint NOT NULL CHECK (total >= 0),
    business_date date NOT NULL,
    snapshot jsonb NOT NULL CHECK (jsonb_typeof(snapshot) = 'object'),
    UNIQUE (tenant_id, store_id, payment_id),
    UNIQUE (tenant_id, store_id, series_id, receipt_no),
    PRIMARY KEY (tenant_id, store_id, id),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, payment_id)
        REFERENCES pos.payments (tenant_id, store_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, series_id)
        REFERENCES pos.receipt_series (tenant_id, store_id, id) ON DELETE RESTRICT
);

CREATE TABLE pos.receipt_lines (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    id uuid NOT NULL,
    receipt_id uuid NOT NULL,
    order_unit_id uuid NOT NULL,
    gross bigint NOT NULL CHECK (gross >= 0),
    discount bigint NOT NULL CHECK (discount >= 0),
    tax bigint NOT NULL CHECK (tax >= 0),
    total bigint NOT NULL CHECK (total >= 0),
    snapshot jsonb NOT NULL CHECK (jsonb_typeof(snapshot) = 'object'),
    UNIQUE (tenant_id, store_id, receipt_id, order_unit_id),
    PRIMARY KEY (tenant_id, store_id, id),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, receipt_id)
        REFERENCES pos.receipts (tenant_id, store_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, order_unit_id)
        REFERENCES pos.order_units (tenant_id, store_id, id) ON DELETE RESTRICT
);
CREATE INDEX receipt_lines__fk_0 ON pos.receipt_lines (tenant_id, store_id, order_unit_id);

CREATE TABLE pos.refunds (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    id uuid NOT NULL,
    receipt_id uuid NOT NULL,
    shift_id uuid NOT NULL,
    amount bigint NOT NULL CHECK (amount >= 0),
    reason text NOT NULL,
    approved_by uuid NOT NULL,
    committed_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (tenant_id, store_id, receipt_id),
    PRIMARY KEY (tenant_id, store_id, id),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, receipt_id)
        REFERENCES pos.receipts (tenant_id, store_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, shift_id)
        REFERENCES pos.shifts (tenant_id, store_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, approved_by)
        REFERENCES pos.memberships (tenant_id, id) ON DELETE RESTRICT
);
CREATE INDEX refunds__fk_0 ON pos.refunds (tenant_id, store_id, shift_id);
CREATE INDEX refunds__fk_1 ON pos.refunds (tenant_id, approved_by);

CREATE TABLE pos.refund_tenders (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    id uuid NOT NULL,
    refund_id uuid NOT NULL,
    original_tender_id uuid NOT NULL,
    method text NOT NULL CHECK (method IN ('CASH', 'TRANSFER')),
    amount bigint NOT NULL CHECK (amount >= 1),
    reference text,
    UNIQUE (tenant_id, store_id, refund_id, original_tender_id),
    PRIMARY KEY (tenant_id, store_id, id),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, refund_id)
        REFERENCES pos.refunds (tenant_id, store_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, original_tender_id, method)
        REFERENCES pos.payment_tenders (tenant_id, store_id, id, method) ON DELETE RESTRICT
);
CREATE INDEX refund_tenders__fk_0 ON pos.refund_tenders (tenant_id, store_id, original_tender_id, method);

CREATE TABLE pos.refund_receipts (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    id uuid NOT NULL,
    refund_id uuid NOT NULL,
    series_id uuid NOT NULL,
    document_no bigint NOT NULL CHECK (document_no >= 1),
    business_date date NOT NULL,
    snapshot jsonb NOT NULL CHECK (jsonb_typeof(snapshot) = 'object'),
    UNIQUE (tenant_id, store_id, refund_id),
    UNIQUE (tenant_id, store_id, series_id, document_no),
    PRIMARY KEY (tenant_id, store_id, id),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, refund_id)
        REFERENCES pos.refunds (tenant_id, store_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, series_id)
        REFERENCES pos.receipt_series (tenant_id, store_id, id) ON DELETE RESTRICT
);

CREATE TABLE pos.cash_movements (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    id uuid NOT NULL,
    shift_id uuid NOT NULL,
    type text NOT NULL CHECK (type IN ('SALE', 'REFUND', 'IN', 'OUT', 'ADJUSTMENT')),
    signed_amount bigint NOT NULL,
    source_type text NOT NULL,
    source_id uuid NOT NULL,
    actor_id uuid NOT NULL,
    reason text,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (tenant_id, store_id, source_type, source_id, type),
    CHECK ((type IN ('SALE', 'IN') AND signed_amount > 0) OR (type IN ('REFUND', 'OUT') AND signed_amount < 0) OR (type = 'ADJUSTMENT' AND signed_amount <> 0)),
    PRIMARY KEY (tenant_id, store_id, id),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, shift_id)
        REFERENCES pos.shifts (tenant_id, store_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, actor_id)
        REFERENCES pos.memberships (tenant_id, id) ON DELETE RESTRICT
);
CREATE INDEX cash_movements__fk_0 ON pos.cash_movements (tenant_id, store_id, shift_id);
CREATE INDEX cash_movements__fk_1 ON pos.cash_movements (tenant_id, actor_id);
