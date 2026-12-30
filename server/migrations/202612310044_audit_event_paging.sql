-- Support selected-store recent-first audit metadata without creating a new table.
CREATE INDEX audit_events_store_recent_idx
    ON pos.audit_events (tenant_id,store_id,created_at DESC,id DESC)
    WHERE store_id IS NOT NULL;
