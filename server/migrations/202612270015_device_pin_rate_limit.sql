CREATE TABLE pos_private.device_pin_limits (
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    device_id uuid NOT NULL,
    attempts integer NOT NULL CHECK (attempts > 0),
    window_end timestamptz NOT NULL,
    PRIMARY KEY (tenant_id, store_id, device_id),
    FOREIGN KEY (tenant_id, store_id, device_id)
        REFERENCES pos.devices (tenant_id, store_id, id) ON DELETE CASCADE
);
CREATE INDEX device_pin_limits_expiry ON pos_private.device_pin_limits (window_end);

REVOKE ALL ON pos_private.device_pin_limits FROM PUBLIC;
GRANT SELECT, INSERT ON pos_private.device_pin_limits TO pos_device_auth;
GRANT UPDATE (attempts, window_end) ON pos_private.device_pin_limits TO pos_device_auth;
