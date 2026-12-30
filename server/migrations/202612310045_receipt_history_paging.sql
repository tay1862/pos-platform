-- Receipt history is sorted by the original immutable payment commit time.
CREATE INDEX payments_store_recent_idx
    ON pos.payments (tenant_id,store_id,committed_at DESC,id DESC);
