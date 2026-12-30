SELECT j.id, t.id, jsonb_build_object(
    'job_id', j.id,
    'order_unit_id', u.id,
    'station_id', j.station_id,
    'ticket_id', t.id,
    'ticket_name', t.name,
    'round_id', r.id,
    'round_no', r.round_no,
    'product_name', l.product_name,
    'quantity', 1,
    'modifiers', COALESCE((
        SELECT jsonb_agg(option->'option'->>'name' ORDER BY ordinality)
        FROM jsonb_array_elements(l.modifiers_snapshot) WITH ORDINALITY AS mods(option,ordinality)
        WHERE option->'option'->>'name' IS NOT NULL
    ), '[]'::jsonb),
    'note', l.note,
    'status', j.status,
    'version', j.version,
    'target_seconds', j.target_seconds,
    'queued_at', to_char(j.queued_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
    'started_at', to_char(j.started_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
    'ready_at', to_char(j.ready_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
    'served_at', to_char(j.served_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US"Z"')
)
FROM pos.production_jobs j
JOIN pos.order_units u ON (u.tenant_id,u.store_id,u.id) = (j.tenant_id,j.store_id,j.order_unit_id)
JOIN pos.order_lines l ON (l.tenant_id,l.store_id,l.id) = (u.tenant_id,u.store_id,u.order_line_id)
JOIN pos.order_rounds r ON (r.tenant_id,r.store_id,r.id) = (l.tenant_id,l.store_id,l.round_id)
JOIN pos.tickets t ON (t.tenant_id,t.store_id,t.id) = (u.tenant_id,u.store_id,u.current_ticket_id)
WHERE (j.tenant_id,j.store_id,j.station_id) = ($1,$2,$3)
  AND ($4 OR j.status IN ('WAITING','PREPARING','READY'))
  AND ($5::text IS NULL OR (j.queued_at,j.id) > ($5::timestamptz,$6::uuid))
ORDER BY j.queued_at,j.id
LIMIT $7
