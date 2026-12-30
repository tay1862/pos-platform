-- OPS-01: named ticket operations, versioned presets, safe order-line bounds and lookup indexes.

ALTER TABLE pos.ticket_name_presets
    ADD COLUMN version bigint NOT NULL DEFAULT 1 CHECK (version >= 1);

ALTER TABLE pos.order_lines
    ADD CONSTRAINT order_lines_unit_price_safe CHECK (unit_price <= 9007199254740991);

ALTER TABLE pos.order_lines
    ADD CONSTRAINT order_lines_quantity_bounded CHECK (quantity <= 100);

CREATE INDEX active_tickets_by_normalized_name
    ON pos.tickets (tenant_id, store_id, normalized_name)
    WHERE status IN ('OPEN', 'CHECKOUT');

CREATE INDEX store_event_stream_by_aggregate
    ON pos.store_event_stream (tenant_id, store_id, aggregate_id, aggregate_version);
