-- CORE-01: devices and catalog. See Master Blueprint section 11.

CREATE TABLE pos.receipt_series (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    id uuid NOT NULL,
    document_type text NOT NULL,
    next_no bigint NOT NULL DEFAULT 1 CHECK (next_no >= 1),
    version bigint NOT NULL DEFAULT 1 CHECK (version >= 1),
    PRIMARY KEY (tenant_id, store_id, id),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT
);

CREATE TABLE pos.registers (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    id uuid NOT NULL,
    name text NOT NULL,
    receipt_series_id uuid NOT NULL,
    active boolean NOT NULL DEFAULT true,
    version bigint NOT NULL DEFAULT 1 CHECK (version >= 1),
    PRIMARY KEY (tenant_id, store_id, id),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, receipt_series_id)
        REFERENCES pos.receipt_series (tenant_id, store_id, id) ON DELETE RESTRICT
);
CREATE INDEX registers__fk_0 ON pos.registers (tenant_id, store_id, receipt_series_id);

CREATE TABLE pos.devices (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    id uuid NOT NULL,
    membership_id uuid NOT NULL,
    register_id uuid,
    name text NOT NULL,
    platform text NOT NULL,
    status text NOT NULL CHECK (status IN ('ACTIVE', 'REVOKED')),
    last_seen_at timestamptz,
    revoked_at timestamptz,
    UNIQUE (tenant_id, store_id, id, membership_id),
    PRIMARY KEY (tenant_id, store_id, id),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, membership_id)
        REFERENCES pos.store_memberships (tenant_id, store_id, membership_id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, register_id)
        REFERENCES pos.registers (tenant_id, store_id, id) ON DELETE RESTRICT
);
CREATE INDEX devices__fk_0 ON pos.devices (tenant_id, store_id, membership_id);
CREATE INDEX devices__fk_1 ON pos.devices (tenant_id, store_id, register_id);

CREATE TABLE pos.device_sessions (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    id uuid NOT NULL,
    device_id uuid NOT NULL,
    membership_id uuid NOT NULL,
    refresh_token_hash bytea NOT NULL UNIQUE,
    family_id uuid NOT NULL,
    expires_at timestamptz NOT NULL,
    revoked_at timestamptz,
    PRIMARY KEY (tenant_id, store_id, id),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, device_id, membership_id)
        REFERENCES pos.devices (tenant_id, store_id, id, membership_id) ON DELETE RESTRICT
);
CREATE INDEX device_sessions__fk_0 ON pos.device_sessions (tenant_id, store_id, device_id, membership_id);

CREATE TABLE pos.activation_codes (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    id uuid NOT NULL,
    membership_id uuid NOT NULL,
    token_hash bytea NOT NULL UNIQUE,
    expires_at timestamptz NOT NULL,
    used_at timestamptz,
    PRIMARY KEY (tenant_id, store_id, id),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, membership_id)
        REFERENCES pos.store_memberships (tenant_id, store_id, membership_id) ON DELETE RESTRICT
);
CREATE INDEX activation_codes__fk_0 ON pos.activation_codes (tenant_id, store_id, membership_id);

CREATE TABLE pos.categories (
    tenant_id uuid NOT NULL,
    id uuid NOT NULL,
    name text NOT NULL,
    sort_order integer NOT NULL DEFAULT 0,
    archived_at timestamptz,
    version bigint NOT NULL DEFAULT 1 CHECK (version >= 1),
    PRIMARY KEY (tenant_id, id),
    FOREIGN KEY (tenant_id)
        REFERENCES pos.tenants (id) ON DELETE RESTRICT
);

CREATE TABLE pos.tax_profiles (
    tenant_id uuid NOT NULL,
    id uuid NOT NULL,
    name text NOT NULL,
    rate_bps integer NOT NULL CHECK (rate_bps >= 0),
    inclusive boolean NOT NULL,
    rounding_policy text NOT NULL,
    version bigint NOT NULL DEFAULT 1 CHECK (version >= 1),
    PRIMARY KEY (tenant_id, id),
    FOREIGN KEY (tenant_id)
        REFERENCES pos.tenants (id) ON DELETE RESTRICT
);

CREATE TABLE pos.products (
    tenant_id uuid NOT NULL,
    id uuid NOT NULL,
    category_id uuid NOT NULL,
    name text NOT NULL,
    normalized_sku text NOT NULL,
    barcode text,
    base_price bigint NOT NULL CHECK (base_price >= 0),
    tax_profile_id uuid,
    image_key text,
    archived_at timestamptz,
    version bigint NOT NULL DEFAULT 1 CHECK (version >= 1),
    UNIQUE (tenant_id, normalized_sku),
    CHECK (normalized_sku = lower(btrim(normalized_sku)) AND normalized_sku <> ''),
    PRIMARY KEY (tenant_id, id),
    FOREIGN KEY (tenant_id)
        REFERENCES pos.tenants (id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, category_id)
        REFERENCES pos.categories (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, tax_profile_id)
        REFERENCES pos.tax_profiles (tenant_id, id) ON DELETE RESTRICT
);
CREATE INDEX products__fk_0 ON pos.products (tenant_id, category_id);
CREATE INDEX products__fk_1 ON pos.products (tenant_id, tax_profile_id);

CREATE TABLE pos.store_products (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    product_id uuid NOT NULL,
    price_override bigint CHECK (price_override >= 0),
    availability boolean NOT NULL,
    version bigint NOT NULL DEFAULT 1 CHECK (version >= 1),
    PRIMARY KEY (tenant_id, store_id, product_id),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, product_id)
        REFERENCES pos.products (tenant_id, id) ON DELETE RESTRICT
);
CREATE INDEX store_products__fk_0 ON pos.store_products (tenant_id, product_id);

CREATE TABLE pos.modifier_groups (
    tenant_id uuid NOT NULL,
    id uuid NOT NULL,
    name text NOT NULL,
    min_select integer NOT NULL CHECK (min_select >= 0),
    max_select integer NOT NULL CHECK (max_select >= 0),
    version bigint NOT NULL DEFAULT 1 CHECK (version >= 1),
    CHECK (min_select <= max_select),
    PRIMARY KEY (tenant_id, id),
    FOREIGN KEY (tenant_id)
        REFERENCES pos.tenants (id) ON DELETE RESTRICT
);

CREATE TABLE pos.modifier_options (
    tenant_id uuid NOT NULL,
    id uuid NOT NULL,
    group_id uuid NOT NULL,
    name text NOT NULL,
    price_delta bigint NOT NULL,
    active boolean NOT NULL,
    sort_order integer NOT NULL DEFAULT 0,
    PRIMARY KEY (tenant_id, id),
    FOREIGN KEY (tenant_id)
        REFERENCES pos.tenants (id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, group_id)
        REFERENCES pos.modifier_groups (tenant_id, id) ON DELETE RESTRICT
);
CREATE INDEX modifier_options__fk_0 ON pos.modifier_options (tenant_id, group_id);

CREATE TABLE pos.product_modifier_groups (
    tenant_id uuid NOT NULL,
    product_id uuid NOT NULL,
    group_id uuid NOT NULL,
    sort_order integer NOT NULL DEFAULT 0,
    PRIMARY KEY (tenant_id, product_id, group_id),
    FOREIGN KEY (tenant_id)
        REFERENCES pos.tenants (id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, product_id)
        REFERENCES pos.products (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, group_id)
        REFERENCES pos.modifier_groups (tenant_id, id) ON DELETE RESTRICT
);
CREATE INDEX product_modifier_groups__fk_0 ON pos.product_modifier_groups (tenant_id, group_id);

CREATE TABLE pos.imports (
    tenant_id uuid NOT NULL,
    id uuid NOT NULL,
    file_key text NOT NULL,
    file_hash bytea NOT NULL,
    mode text NOT NULL,
    status text NOT NULL,
    preview jsonb NOT NULL CHECK (jsonb_typeof(preview) = 'object'),
    actor_id uuid NOT NULL,
    version bigint NOT NULL DEFAULT 1 CHECK (version >= 1),
    PRIMARY KEY (tenant_id, id),
    FOREIGN KEY (tenant_id)
        REFERENCES pos.tenants (id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, actor_id)
        REFERENCES pos.memberships (tenant_id, id) ON DELETE RESTRICT
);
CREATE INDEX imports__fk_0 ON pos.imports (tenant_id, actor_id);
