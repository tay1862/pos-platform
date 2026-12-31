-- Support the Owner's category-filtered ascending UUID page.
-- Additive index only; no table data, role, policy or entitlement change.
CREATE INDEX products_category_cursor_idx ON pos.products (tenant_id, category_id, id);
