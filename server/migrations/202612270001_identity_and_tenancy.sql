-- CORE-01: identity and tenancy. See Master Blueprint section 11.

CREATE TABLE pos.users (
    id uuid NOT NULL,
    normalized_email text UNIQUE,
    status text NOT NULL CHECK (status IN ('ACTIVE', 'DISABLED')),
    CHECK (normalized_email = lower(btrim(normalized_email)) AND normalized_email <> ''),
    PRIMARY KEY (id)
);

CREATE TABLE pos.owner_credentials (
    user_id uuid NOT NULL,
    password_verifier text,
    credential_version bigint NOT NULL DEFAULT 1 CHECK (credential_version >= 1),
    PRIMARY KEY (user_id),
    FOREIGN KEY (user_id)
        REFERENCES pos.users (id) ON DELETE RESTRICT
);

CREATE TABLE pos.tenants (
    id uuid NOT NULL,
    name text NOT NULL,
    status text NOT NULL CHECK (status IN ('ACTIVE', 'SUSPENDED')),
    default_locale text NOT NULL DEFAULT 'lo' CHECK (default_locale IN ('lo', 'en', 'th')),
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (id)
);

CREATE TABLE pos.stores (
    tenant_id uuid NOT NULL,
    id uuid NOT NULL,
    name text NOT NULL,
    currency char(3) NOT NULL DEFAULT 'LAK' CHECK (currency = 'LAK'),
    timezone text NOT NULL,
    day_cutoff time NOT NULL,
    status text NOT NULL CHECK (status IN ('ACTIVE', 'INACTIVE')),
    PRIMARY KEY (tenant_id, id),
    FOREIGN KEY (tenant_id)
        REFERENCES pos.tenants (id) ON DELETE RESTRICT
);

CREATE TABLE pos.tenant_modules (
    tenant_id uuid NOT NULL,
    module_key text NOT NULL,
    enabled boolean NOT NULL,
    limits jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(limits) = 'object'),
    PRIMARY KEY (tenant_id, module_key),
    FOREIGN KEY (tenant_id)
        REFERENCES pos.tenants (id) ON DELETE RESTRICT
);

CREATE TABLE pos.memberships (
    tenant_id uuid NOT NULL,
    id uuid NOT NULL,
    user_id uuid NOT NULL,
    role text NOT NULL CHECK (role IN ('OWNER', 'STAFF', 'KITCHEN')),
    display_name text NOT NULL,
    status text NOT NULL CHECK (status IN ('ACTIVE', 'INACTIVE', 'REVOKED')),
    auth_version bigint NOT NULL DEFAULT 1 CHECK (auth_version >= 1),
    UNIQUE (tenant_id, user_id),
    UNIQUE (tenant_id, id, role),
    PRIMARY KEY (tenant_id, id),
    FOREIGN KEY (tenant_id)
        REFERENCES pos.tenants (id) ON DELETE RESTRICT,
    FOREIGN KEY (user_id)
        REFERENCES pos.users (id) ON DELETE RESTRICT
);
CREATE INDEX memberships__fk_0 ON pos.memberships (user_id);

CREATE TABLE pos.employee_credentials (
    tenant_id uuid NOT NULL,
    membership_id uuid NOT NULL,
    pin_verifier text NOT NULL,
    credential_version bigint NOT NULL DEFAULT 1 CHECK (credential_version >= 1),
    failed_attempts integer NOT NULL DEFAULT 0 CHECK (failed_attempts >= 0),
    locked_until timestamptz,
    PRIMARY KEY (tenant_id, membership_id),
    FOREIGN KEY (tenant_id)
        REFERENCES pos.tenants (id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, membership_id)
        REFERENCES pos.memberships (tenant_id, id) ON DELETE RESTRICT
);

CREATE TABLE pos.store_settings (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    settings jsonb NOT NULL CHECK (jsonb_typeof(settings) = 'object'),
    version bigint NOT NULL DEFAULT 1 CHECK (version >= 1),
    PRIMARY KEY (tenant_id, store_id),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT
);

CREATE TABLE pos.store_memberships (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    membership_id uuid NOT NULL,
    PRIMARY KEY (tenant_id, store_id, membership_id),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, membership_id)
        REFERENCES pos.memberships (tenant_id, id) ON DELETE RESTRICT
);
CREATE INDEX store_memberships__fk_0 ON pos.store_memberships (tenant_id, membership_id);

CREATE TABLE pos.employee_permissions (
    tenant_id uuid NOT NULL,
    id uuid NOT NULL,
    membership_id uuid NOT NULL,
    store_id uuid,
    permission_key text NOT NULL,
    allowed boolean NOT NULL,
    amount_limit bigint CHECK (amount_limit >= 0),
    UNIQUE NULLS NOT DISTINCT (tenant_id, membership_id, store_id, permission_key),
    PRIMARY KEY (tenant_id, id),
    FOREIGN KEY (tenant_id)
        REFERENCES pos.tenants (id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, membership_id)
        REFERENCES pos.memberships (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, membership_id)
        REFERENCES pos.store_memberships (tenant_id, store_id, membership_id) ON DELETE RESTRICT
);
CREATE INDEX employee_permissions__fk_0 ON pos.employee_permissions (tenant_id, store_id);
CREATE INDEX employee_permissions__fk_1 ON pos.employee_permissions (tenant_id, store_id, membership_id);
