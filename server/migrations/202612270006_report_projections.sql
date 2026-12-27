-- CORE-01: report projections. See Master Blueprint section 11.

CREATE TABLE pos.report_projection_offsets (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    projection_key text NOT NULL,
    last_cursor bigint NOT NULL DEFAULT 0 CHECK (last_cursor >= 0),
    PRIMARY KEY (tenant_id, store_id, projection_key),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT
);

CREATE TABLE pos.daily_sales_summary (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    business_date date NOT NULL,
    gross bigint NOT NULL CHECK (gross >= 0),
    discount bigint NOT NULL CHECK (discount >= 0),
    tax bigint NOT NULL CHECK (tax >= 0),
    refund bigint NOT NULL CHECK (refund >= 0),
    net bigint NOT NULL,
    receipt_count bigint NOT NULL CHECK (receipt_count >= 0),
    watermark bigint NOT NULL CHECK (watermark >= 0),
    PRIMARY KEY (tenant_id, store_id, business_date),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT
);

CREATE TABLE pos.product_sales_summary (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    business_date date NOT NULL,
    product_id uuid NOT NULL,
    quantity bigint NOT NULL,
    net bigint NOT NULL,
    watermark bigint NOT NULL CHECK (watermark >= 0),
    PRIMARY KEY (tenant_id, store_id, business_date, product_id),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, product_id)
        REFERENCES pos.products (tenant_id, id) ON DELETE RESTRICT
);
CREATE INDEX product_sales_summary__fk_0 ON pos.product_sales_summary (tenant_id, product_id);

CREATE TABLE pos.employee_sales_summary (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    business_date date NOT NULL,
    membership_id uuid NOT NULL,
    role text NOT NULL CHECK (role IN ('OWNER', 'STAFF', 'KITCHEN')),
    net bigint NOT NULL,
    watermark bigint NOT NULL CHECK (watermark >= 0),
    PRIMARY KEY (tenant_id, store_id, business_date, membership_id, role),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, membership_id)
        REFERENCES pos.memberships (tenant_id, id) ON DELETE RESTRICT
);
CREATE INDEX employee_sales_summary__fk_0 ON pos.employee_sales_summary (tenant_id, membership_id);

CREATE TABLE pos.station_daily_metrics (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    business_date date NOT NULL,
    station_id uuid NOT NULL,
    completed bigint NOT NULL CHECK (completed >= 0),
    on_time bigint NOT NULL CHECK (on_time >= 0),
    duration_sum_seconds bigint NOT NULL CHECK (duration_sum_seconds >= 0),
    duration_count bigint NOT NULL CHECK (duration_count >= 0),
    watermark bigint NOT NULL CHECK (watermark >= 0),
    CHECK (on_time <= completed),
    PRIMARY KEY (tenant_id, store_id, business_date, station_id),
    FOREIGN KEY (tenant_id, store_id)
        REFERENCES pos.stores (tenant_id, id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id, store_id, station_id)
        REFERENCES pos.stations (tenant_id, store_id, id) ON DELETE RESTRICT
);
CREATE INDEX station_daily_metrics__fk_0 ON pos.station_daily_metrics (tenant_id, store_id, station_id);
