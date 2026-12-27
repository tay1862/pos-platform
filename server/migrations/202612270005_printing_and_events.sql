-- CORE-01: printing and events. See Master Blueprint section 11.

CREATE TABLE pos.printers (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    id uuid NOT NULL,
    name text NOT NULL,
    transport text NOT NULL,
    profile text NOT NULL,
    paper_width_mm integer NOT NULL CHECK (paper_width_mm IN (58, 80)),
    capability jsonb NOT NULL CHECK (jsonb_typeof(capability) = 'object'),
    active boolean NOT NULL,
    version bigint NOT NULL DEFAULT 1 CHECK (version >= 1),
    PRIMARY KEY (tenant_id, store_id, id),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT
);

CREATE TABLE pos.printer_routes (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    id uuid NOT NULL,
    printer_id uuid NOT NULL,
    station_id uuid,
    document_type text NOT NULL,
    copy_index integer NOT NULL DEFAULT 0 CHECK (copy_index >= 0),
    active boolean NOT NULL,
    version bigint NOT NULL DEFAULT 1 CHECK (version >= 1),
    UNIQUE (tenant_id, store_id, id, printer_id),
    PRIMARY KEY (tenant_id, store_id, id),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, printer_id)
        REFERENCES pos.printers (tenant_id, store_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, station_id)
        REFERENCES pos.stations (tenant_id, store_id, id) ON DELETE RESTRICT
);
CREATE INDEX printer_routes__fk_0 ON pos.printer_routes (tenant_id, store_id, printer_id);
CREATE INDEX printer_routes__fk_1 ON pos.printer_routes (tenant_id, store_id, station_id);

CREATE TABLE pos.printer_bindings (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    printer_id uuid NOT NULL,
    device_id uuid NOT NULL,
    connection_config jsonb NOT NULL CHECK (jsonb_typeof(connection_config) = 'object'),
    active boolean NOT NULL,
    PRIMARY KEY (tenant_id, store_id, printer_id, device_id),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, printer_id)
        REFERENCES pos.printers (tenant_id, store_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, device_id)
        REFERENCES pos.devices (tenant_id, store_id, id) ON DELETE RESTRICT
);
CREATE INDEX printer_bindings__fk_0 ON pos.printer_bindings (tenant_id, store_id, device_id);

CREATE TABLE pos.receipt_templates (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    id uuid NOT NULL,
    document_type text NOT NULL,
    config jsonb NOT NULL CHECK (jsonb_typeof(config) = 'object'),
    version bigint NOT NULL DEFAULT 1 CHECK (version >= 1),
    UNIQUE (tenant_id, store_id, document_type, version),
    PRIMARY KEY (tenant_id, store_id, id),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT
);

CREATE TABLE pos.print_jobs (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    id uuid NOT NULL,
    route_id uuid NOT NULL,
    printer_id uuid NOT NULL,
    document_key text NOT NULL,
    revision bigint NOT NULL CHECK (revision >= 1),
    payload jsonb NOT NULL CHECK (jsonb_typeof(payload) = 'object'),
    status text NOT NULL DEFAULT 'PENDING' CHECK (status IN ('PENDING', 'SENDING', 'ACCEPTED', 'FAILED', 'UNKNOWN', 'CONFIRMED')),
    copy_of uuid,
    lease_generation bigint NOT NULL DEFAULT 0 CHECK (lease_generation >= 0),
    lease_expires_at timestamptz,
    reason text,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (tenant_id, store_id, document_key, route_id, revision),
    CHECK (copy_of <> id),
    CHECK (copy_of IS NULL OR length(btrim(reason)) > 0 AND reason IS NOT NULL),
    CHECK (status <> 'SENDING' OR lease_expires_at IS NOT NULL AND lease_generation > 0),
    PRIMARY KEY (tenant_id, store_id, id),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, route_id, printer_id)
        REFERENCES pos.printer_routes (tenant_id, store_id, id, printer_id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, copy_of)
        REFERENCES pos.print_jobs (tenant_id, store_id, id) ON DELETE RESTRICT
);
CREATE INDEX print_jobs__fk_0 ON pos.print_jobs (tenant_id, store_id, route_id, printer_id);
CREATE INDEX print_jobs__fk_1 ON pos.print_jobs (tenant_id, store_id, copy_of);

CREATE TABLE pos.print_attempts (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    id uuid NOT NULL,
    job_id uuid NOT NULL,
    device_id uuid NOT NULL,
    attempt_no integer NOT NULL CHECK (attempt_no >= 1),
    lease_generation bigint NOT NULL CHECK (lease_generation >= 1),
    outcome text NOT NULL,
    diagnostic text,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (tenant_id, store_id, job_id, attempt_no),
    PRIMARY KEY (tenant_id, store_id, id),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, job_id)
        REFERENCES pos.print_jobs (tenant_id, store_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, device_id)
        REFERENCES pos.devices (tenant_id, store_id, id) ON DELETE RESTRICT
);
CREATE INDEX print_attempts__fk_0 ON pos.print_attempts (tenant_id, store_id, device_id);

CREATE TABLE pos.store_stream_counters (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    last_cursor bigint NOT NULL DEFAULT 0 CHECK (last_cursor >= 0),
    PRIMARY KEY (tenant_id, store_id),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT
);

CREATE TABLE pos.store_event_stream (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    cursor bigint NOT NULL CHECK (cursor >= 1),
    event_id uuid NOT NULL,
    event_type text NOT NULL,
    aggregate_id uuid NOT NULL,
    aggregate_version bigint NOT NULL CHECK (aggregate_version >= 1),
    audience jsonb NOT NULL CHECK (jsonb_typeof(audience) = 'object'),
    payload jsonb NOT NULL CHECK (jsonb_typeof(payload) = 'object'),
    committed_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (tenant_id, store_id, event_id),
    PRIMARY KEY (tenant_id, store_id, cursor),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT
);

CREATE TABLE pos.outbox_events (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    id uuid NOT NULL,
    event_id uuid NOT NULL,
    consumer text NOT NULL,
    delivery_status text NOT NULL DEFAULT 'PENDING' CHECK (delivery_status IN ('PENDING', 'PUBLISHED', 'FAILED')),
    attempts integer NOT NULL DEFAULT 0 CHECK (attempts >= 0),
    next_attempt_at timestamptz NOT NULL DEFAULT now(),
    published_at timestamptz,
    UNIQUE (tenant_id, store_id, event_id, consumer),
    PRIMARY KEY (tenant_id, store_id, id),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, event_id)
        REFERENCES pos.store_event_stream (tenant_id, store_id, event_id) ON DELETE RESTRICT
);

CREATE TABLE pos.sync_cursors (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    device_id uuid NOT NULL,
    membership_id uuid NOT NULL,
    permission_epoch bigint NOT NULL CHECK (permission_epoch >= 1),
    last_cursor bigint NOT NULL DEFAULT 0 CHECK (last_cursor >= 0),
    PRIMARY KEY (tenant_id, store_id, device_id, membership_id),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, device_id, membership_id)
        REFERENCES pos.devices (tenant_id, store_id, id, membership_id) ON DELETE RESTRICT
);

CREATE TABLE pos.audit_events (
    tenant_id uuid NOT NULL,
    id uuid NOT NULL,
    store_id uuid,
    actor_id uuid,
    device_id uuid,
    action text NOT NULL,
    target_type text NOT NULL,
    target_id uuid,
    request_id uuid NOT NULL,
    before_redacted jsonb CHECK (jsonb_typeof(before_redacted) = 'object'),
    after_redacted jsonb CHECK (jsonb_typeof(after_redacted) = 'object'),
    reason text,
    created_at timestamptz NOT NULL DEFAULT now(),
    CHECK (device_id IS NULL OR store_id IS NOT NULL),
    PRIMARY KEY (tenant_id, id),
    FOREIGN KEY (tenant_id)
        REFERENCES pos.tenants (id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, actor_id)
        REFERENCES pos.memberships (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, device_id)
        REFERENCES pos.devices (tenant_id, store_id, id) ON DELETE RESTRICT
);
CREATE INDEX audit_events__fk_0 ON pos.audit_events (tenant_id, store_id);
CREATE INDEX audit_events__fk_1 ON pos.audit_events (tenant_id, actor_id);
CREATE INDEX audit_events__fk_2 ON pos.audit_events (tenant_id, store_id, device_id);

CREATE TABLE pos.approval_requests (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    id uuid NOT NULL,
    requester_id uuid NOT NULL,
    approver_id uuid,
    action text NOT NULL,
    target_id uuid NOT NULL,
    target_version bigint NOT NULL CHECK (target_version >= 1),
    payload_hash bytea NOT NULL,
    status text NOT NULL CHECK (status IN ('PENDING', 'APPROVED', 'DENIED', 'EXPIRED', 'CONSUMED')),
    reason text NOT NULL,
    expires_at timestamptz NOT NULL,
    consumed_at timestamptz,
    CHECK ((status = 'CONSUMED') = (consumed_at IS NOT NULL)),
    PRIMARY KEY (tenant_id, store_id, id),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, requester_id)
        REFERENCES pos.memberships (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, approver_id)
        REFERENCES pos.memberships (tenant_id, id) ON DELETE RESTRICT
);
CREATE INDEX approval_requests__fk_0 ON pos.approval_requests (tenant_id, requester_id);
CREATE INDEX approval_requests__fk_1 ON pos.approval_requests (tenant_id, approver_id);

CREATE TABLE pos.notification_preferences (
    tenant_id uuid NOT NULL,
    membership_id uuid NOT NULL,
    event_type text NOT NULL,
    enabled boolean NOT NULL,
    schedule jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(schedule) = 'object'),
    timezone text NOT NULL,
    PRIMARY KEY (tenant_id, membership_id, event_type),
    FOREIGN KEY (tenant_id)
        REFERENCES pos.tenants (id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, membership_id)
        REFERENCES pos.memberships (tenant_id, id) ON DELETE RESTRICT
);

CREATE TABLE pos.push_endpoints (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    device_id uuid NOT NULL,
    protected_push_token bytea NOT NULL,
    active boolean NOT NULL,
    updated_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, store_id, device_id),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, device_id)
        REFERENCES pos.devices (tenant_id, store_id, id) ON DELETE RESTRICT
);
