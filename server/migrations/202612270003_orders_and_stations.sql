-- CORE-01: orders and stations. See Master Blueprint section 11.

CREATE TABLE pos.stations (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    id uuid NOT NULL,
    name text NOT NULL,
    icon_key text NOT NULL,
    target_seconds integer NOT NULL CHECK (target_seconds >= 1),
    kds_enabled boolean NOT NULL,
    active boolean NOT NULL,
    version bigint NOT NULL DEFAULT 1 CHECK (version >= 1),
    PRIMARY KEY (tenant_id, store_id, id),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT
);

CREATE TABLE pos.station_members (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    station_id uuid NOT NULL,
    membership_id uuid NOT NULL,
    member_role text GENERATED ALWAYS AS ('KITCHEN'::text) STORED,
    PRIMARY KEY (tenant_id, store_id, station_id, membership_id),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, station_id)
        REFERENCES pos.stations (tenant_id, store_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, membership_id)
        REFERENCES pos.store_memberships (tenant_id, store_id, membership_id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, membership_id, member_role)
        REFERENCES pos.memberships (tenant_id, id, role) ON DELETE RESTRICT
);
CREATE INDEX station_members__fk_0 ON pos.station_members (tenant_id, store_id, membership_id);
CREATE INDEX station_members__fk_1 ON pos.station_members (tenant_id, membership_id, member_role);

CREATE TABLE pos.category_station_routes (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    category_id uuid NOT NULL,
    station_id uuid,
    production_required boolean NOT NULL,
    version bigint NOT NULL DEFAULT 1 CHECK (version >= 1),
    CHECK (production_required = (station_id IS NOT NULL)),
    PRIMARY KEY (tenant_id, store_id, category_id),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, category_id)
        REFERENCES pos.categories (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, station_id)
        REFERENCES pos.stations (tenant_id, store_id, id) ON DELETE RESTRICT
);
CREATE INDEX category_station_routes__fk_0 ON pos.category_station_routes (tenant_id, category_id);
CREATE INDEX category_station_routes__fk_1 ON pos.category_station_routes (tenant_id, store_id, station_id);

CREATE TABLE pos.product_station_routes (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    product_id uuid NOT NULL,
    station_id uuid,
    production_required boolean NOT NULL,
    version bigint NOT NULL DEFAULT 1 CHECK (version >= 1),
    CHECK (production_required = (station_id IS NOT NULL)),
    PRIMARY KEY (tenant_id, store_id, product_id),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, product_id)
        REFERENCES pos.products (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, station_id)
        REFERENCES pos.stations (tenant_id, store_id, id) ON DELETE RESTRICT
);
CREATE INDEX product_station_routes__fk_0 ON pos.product_station_routes (tenant_id, product_id);
CREATE INDEX product_station_routes__fk_1 ON pos.product_station_routes (tenant_id, store_id, station_id);

CREATE TABLE pos.processed_commands (
    tenant_id uuid NOT NULL,
    command_id uuid NOT NULL,
    store_id uuid NOT NULL,
    actor_id uuid NOT NULL,
    action text NOT NULL,
    request_hash bytea NOT NULL,
    result jsonb NOT NULL CHECK (jsonb_typeof(result) = 'object'),
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (tenant_id, store_id, command_id),
    PRIMARY KEY (tenant_id, command_id),
    FOREIGN KEY (tenant_id)
        REFERENCES pos.tenants (id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, actor_id)
        REFERENCES pos.memberships (tenant_id, id) ON DELETE RESTRICT
);
CREATE INDEX processed_commands__fk_0 ON pos.processed_commands (tenant_id, actor_id);

CREATE TABLE pos.tickets (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    id uuid NOT NULL,
    name text NOT NULL,
    normalized_name text NOT NULL,
    status text NOT NULL DEFAULT 'OPEN' CHECK (status IN ('OPEN', 'CHECKOUT', 'CLOSED', 'VOIDED', 'MERGED')),
    bill_requested boolean NOT NULL DEFAULT false,
    version bigint NOT NULL DEFAULT 1 CHECK (version >= 1),
    opened_by uuid NOT NULL,
    opened_at timestamptz NOT NULL DEFAULT now(),
    closed_at timestamptz,
    merged_into_id uuid,
    CHECK (length(btrim(name)) > 0 AND normalized_name = lower(btrim(name))),
    CHECK ((status = 'MERGED') = (merged_into_id IS NOT NULL)),
    CHECK (merged_into_id <> id),
    CHECK ((status IN ('CLOSED', 'VOIDED', 'MERGED')) = (closed_at IS NOT NULL)),
    PRIMARY KEY (tenant_id, store_id, id),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, opened_by)
        REFERENCES pos.memberships (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, merged_into_id)
        REFERENCES pos.tickets (tenant_id, store_id, id) ON DELETE RESTRICT
);
CREATE INDEX tickets__fk_0 ON pos.tickets (tenant_id, opened_by);
CREATE INDEX tickets__fk_1 ON pos.tickets (tenant_id, store_id, merged_into_id);

CREATE TABLE pos.ticket_name_presets (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    id uuid NOT NULL,
    name text NOT NULL,
    normalized_name text GENERATED ALWAYS AS (lower(btrim(name))) STORED,
    sort_order integer NOT NULL DEFAULT 0,
    active boolean NOT NULL,
    CHECK (length(btrim(name)) > 0),
    UNIQUE (tenant_id, store_id, normalized_name),
    PRIMARY KEY (tenant_id, store_id, id),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT
);

CREATE TABLE pos.order_rounds (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    id uuid NOT NULL,
    origin_ticket_id uuid NOT NULL,
    round_no integer NOT NULL CHECK (round_no >= 1),
    actor_id uuid NOT NULL,
    command_id uuid NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (tenant_id, store_id, origin_ticket_id, round_no),
    PRIMARY KEY (tenant_id, store_id, id),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, origin_ticket_id)
        REFERENCES pos.tickets (tenant_id, store_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, actor_id)
        REFERENCES pos.memberships (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, command_id)
        REFERENCES pos.processed_commands (tenant_id, store_id, command_id) DEFERRABLE INITIALLY DEFERRED
);
CREATE INDEX order_rounds__fk_0 ON pos.order_rounds (tenant_id, actor_id);
CREATE INDEX order_rounds__fk_1 ON pos.order_rounds (tenant_id, store_id, command_id);

CREATE TABLE pos.order_lines (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    id uuid NOT NULL,
    round_id uuid NOT NULL,
    product_id uuid NOT NULL,
    product_name text NOT NULL,
    sku_snapshot text NOT NULL,
    quantity integer NOT NULL CHECK (quantity >= 1),
    unit_price bigint NOT NULL CHECK (unit_price >= 0),
    station_id uuid,
    tax_snapshot jsonb NOT NULL CHECK (jsonb_typeof(tax_snapshot) = 'object'),
    modifiers_snapshot jsonb NOT NULL CHECK (jsonb_typeof(modifiers_snapshot) = 'array'),
    note text,
    PRIMARY KEY (tenant_id, store_id, id),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, round_id)
        REFERENCES pos.order_rounds (tenant_id, store_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, product_id)
        REFERENCES pos.products (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, station_id)
        REFERENCES pos.stations (tenant_id, store_id, id) ON DELETE RESTRICT
);
CREATE INDEX order_lines__fk_0 ON pos.order_lines (tenant_id, store_id, round_id);
CREATE INDEX order_lines__fk_1 ON pos.order_lines (tenant_id, product_id);
CREATE INDEX order_lines__fk_2 ON pos.order_lines (tenant_id, store_id, station_id);

CREATE TABLE pos.order_units (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    id uuid NOT NULL,
    order_line_id uuid NOT NULL,
    unit_no integer NOT NULL CHECK (unit_no >= 1),
    current_ticket_id uuid NOT NULL,
    voided_at timestamptz,
    void_reason text,
    UNIQUE (tenant_id, store_id, order_line_id, unit_no),
    CHECK ((voided_at IS NULL) = (void_reason IS NULL)),
    PRIMARY KEY (tenant_id, store_id, id),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, order_line_id)
        REFERENCES pos.order_lines (tenant_id, store_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, current_ticket_id)
        REFERENCES pos.tickets (tenant_id, store_id, id) ON DELETE RESTRICT
);
CREATE INDEX order_units__fk_0 ON pos.order_units (tenant_id, store_id, current_ticket_id);

CREATE TABLE pos.ticket_adjustments (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    id uuid NOT NULL,
    origin_ticket_id uuid NOT NULL,
    kind text NOT NULL,
    amount bigint NOT NULL CHECK (amount >= 0),
    policy_snapshot jsonb NOT NULL CHECK (jsonb_typeof(policy_snapshot) = 'object'),
    actor_id uuid NOT NULL,
    supersedes_id uuid,
    CHECK (supersedes_id <> id),
    PRIMARY KEY (tenant_id, store_id, id),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, origin_ticket_id)
        REFERENCES pos.tickets (tenant_id, store_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, actor_id)
        REFERENCES pos.memberships (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, supersedes_id)
        REFERENCES pos.ticket_adjustments (tenant_id, store_id, id) ON DELETE RESTRICT
);
CREATE INDEX ticket_adjustments__fk_0 ON pos.ticket_adjustments (tenant_id, store_id, origin_ticket_id);
CREATE INDEX ticket_adjustments__fk_1 ON pos.ticket_adjustments (tenant_id, actor_id);
CREATE INDEX ticket_adjustments__fk_2 ON pos.ticket_adjustments (tenant_id, store_id, supersedes_id);

CREATE TABLE pos.unit_adjustments (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    adjustment_id uuid NOT NULL,
    order_unit_id uuid NOT NULL,
    allocated_amount bigint NOT NULL CHECK (allocated_amount >= 0),
    PRIMARY KEY (tenant_id, store_id, adjustment_id, order_unit_id),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, adjustment_id)
        REFERENCES pos.ticket_adjustments (tenant_id, store_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, order_unit_id)
        REFERENCES pos.order_units (tenant_id, store_id, id) ON DELETE RESTRICT
);
CREATE INDEX unit_adjustments__fk_0 ON pos.unit_adjustments (tenant_id, store_id, order_unit_id);

CREATE TABLE pos.ticket_transfers (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    id uuid NOT NULL,
    from_ticket_id uuid NOT NULL,
    to_ticket_id uuid NOT NULL,
    type text NOT NULL CHECK (type IN ('MERGE', 'SPLIT')),
    actor_id uuid NOT NULL,
    command_id uuid NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    CHECK (from_ticket_id <> to_ticket_id),
    PRIMARY KEY (tenant_id, store_id, id),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, from_ticket_id)
        REFERENCES pos.tickets (tenant_id, store_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, to_ticket_id)
        REFERENCES pos.tickets (tenant_id, store_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, actor_id)
        REFERENCES pos.memberships (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, command_id)
        REFERENCES pos.processed_commands (tenant_id, store_id, command_id) DEFERRABLE INITIALLY DEFERRED
);
CREATE INDEX ticket_transfers__fk_0 ON pos.ticket_transfers (tenant_id, store_id, from_ticket_id);
CREATE INDEX ticket_transfers__fk_1 ON pos.ticket_transfers (tenant_id, store_id, to_ticket_id);
CREATE INDEX ticket_transfers__fk_2 ON pos.ticket_transfers (tenant_id, actor_id);
CREATE INDEX ticket_transfers__fk_3 ON pos.ticket_transfers (tenant_id, store_id, command_id);

CREATE TABLE pos.ticket_transfer_units (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    transfer_id uuid NOT NULL,
    order_unit_id uuid NOT NULL,
    PRIMARY KEY (tenant_id, store_id, transfer_id, order_unit_id),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, transfer_id)
        REFERENCES pos.ticket_transfers (tenant_id, store_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, order_unit_id)
        REFERENCES pos.order_units (tenant_id, store_id, id) ON DELETE RESTRICT
);
CREATE INDEX ticket_transfer_units__fk_0 ON pos.ticket_transfer_units (tenant_id, store_id, order_unit_id);
