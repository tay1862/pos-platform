-- Preserve older catalog rows and abort the migration if an existing amount
-- cannot be represented exactly by the approved JSON number format.
ALTER TABLE pos.products
    ADD CONSTRAINT products_catalog_price_safe CHECK (base_price <= 9007199254740991);
ALTER TABLE pos.store_products
    ADD CONSTRAINT store_products_catalog_price_safe CHECK (price_override <= 9007199254740991);
ALTER TABLE pos.modifier_options
    ADD CONSTRAINT modifier_options_catalog_price_safe
        CHECK (price_delta BETWEEN -9007199254740991 AND 9007199254740991);
