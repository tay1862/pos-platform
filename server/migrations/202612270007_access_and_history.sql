-- Scope is supplied by authenticated server code inside each transaction.
-- This role can only read the membership facts needed by the policy predicate.
-- It has no login, no general table access and no BYPASSRLS capability.
GRANT SELECT ON pos.tenants, pos.stores, pos.memberships, pos.store_memberships TO pos_scope_reader;
GRANT SELECT (id, status) ON pos.users TO pos_scope_reader;
GRANT CREATE ON SCHEMA pos_private TO pos_scope_reader;

CREATE FUNCTION pos_private.scope_uuid(setting_name text) RETURNS uuid
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT CASE WHEN value ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
        THEN value::uuid END
    FROM (SELECT current_setting(setting_name, true) AS value) AS setting
$$;

REVOKE ALL ON FUNCTION pos_private.scope_uuid(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION pos_private.scope_uuid(text) TO pos_scope_reader;

CREATE FUNCTION pos_private.can_access(row_tenant uuid, row_store uuid, tenant_context_only boolean)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
    SELECT EXISTS (
        SELECT
        FROM pos.memberships AS member
        JOIN pos.tenants AS tenant ON tenant.id = member.tenant_id
        JOIN pos.users AS account ON account.id = member.user_id AND account.status = 'ACTIVE'
        CROSS JOIN (
            SELECT pos_private.scope_uuid('app.store_id') AS selected_store,
                   NULLIF(current_setting('app.store_id', true), '') AS store_setting
        ) AS context
        WHERE member.tenant_id = row_tenant
          AND row_tenant = pos_private.scope_uuid('app.tenant_id')
          AND member.id = pos_private.scope_uuid('app.membership_id')
          AND member.user_id = pos_private.scope_uuid('app.user_id')
          AND member.status = 'ACTIVE'
          AND tenant.status = 'ACTIVE'
          AND (
              (context.store_setting IS NULL AND member.role = 'OWNER' AND row_store IS NULL)
              OR (
                  NOT tenant_context_only
                  AND context.selected_store IS NOT NULL
                  AND (row_store IS NULL OR row_store = context.selected_store)
                  AND EXISTS (
                      SELECT
                      FROM pos.store_memberships AS assignment
                      JOIN pos.stores AS store
                        ON store.tenant_id = assignment.tenant_id AND store.id = assignment.store_id
                      WHERE assignment.tenant_id = row_tenant
                        AND assignment.store_id = context.selected_store
                        AND assignment.membership_id = member.id
                        AND store.status = 'ACTIVE'
                  )
              )
          )
    )
$$;

REVOKE ALL ON FUNCTION pos_private.can_access(uuid, uuid, boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION pos_private.can_access(uuid, uuid, boolean) TO pos_runtime, pos_worker;
ALTER FUNCTION pos_private.can_access(uuid, uuid, boolean) OWNER TO pos_scope_reader;
REVOKE CREATE ON SCHEMA pos_private FROM pos_scope_reader;

DO $policies$
DECLARE
    relation record;
BEGIN
    FOR relation IN SELECT * FROM (VALUES
        ('tenants', 'pos_private.can_access(id, NULL::uuid, false)'),
        ('stores', 'pos_private.can_access(tenant_id, NULL::uuid, false)'),
        ('tenant_modules', 'pos_private.can_access(tenant_id, NULL::uuid, false)'),
        ('memberships', 'pos_private.can_access(tenant_id, NULL::uuid, false)'),
        ('employee_credentials', 'pos_private.can_access(tenant_id, NULL::uuid, false)'),
        ('store_settings', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('store_memberships', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('employee_permissions', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('receipt_series', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('registers', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('devices', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('device_sessions', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('activation_codes', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('categories', 'pos_private.can_access(tenant_id, NULL::uuid, false)'),
        ('tax_profiles', 'pos_private.can_access(tenant_id, NULL::uuid, false)'),
        ('products', 'pos_private.can_access(tenant_id, NULL::uuid, false)'),
        ('store_products', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('modifier_groups', 'pos_private.can_access(tenant_id, NULL::uuid, false)'),
        ('modifier_options', 'pos_private.can_access(tenant_id, NULL::uuid, false)'),
        ('product_modifier_groups', 'pos_private.can_access(tenant_id, NULL::uuid, false)'),
        ('imports', 'pos_private.can_access(tenant_id, NULL::uuid, false)'),
        ('stations', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('station_members', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('category_station_routes', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('product_station_routes', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('processed_commands', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('tickets', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('ticket_name_presets', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('order_rounds', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('order_lines', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('order_units', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('ticket_adjustments', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('unit_adjustments', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('ticket_transfers', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('ticket_transfer_units', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('production_jobs', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('production_events', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('shifts', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('checkout_sessions', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('payment_attempts', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('payments', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('payment_tenders', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('receipts', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('receipt_lines', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('refunds', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('refund_tenders', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('refund_receipts', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('cash_movements', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('printers', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('printer_routes', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('printer_bindings', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('receipt_templates', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('print_jobs', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('print_attempts', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('store_stream_counters', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('store_event_stream', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('outbox_events', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('sync_cursors', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('audit_events', 'pos_private.can_access(tenant_id, store_id, store_id IS NULL)'),
        ('approval_requests', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('notification_preferences', 'pos_private.can_access(tenant_id, NULL::uuid, false)'),
        ('push_endpoints', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('report_projection_offsets', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('daily_sales_summary', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('product_sales_summary', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('employee_sales_summary', 'pos_private.can_access(tenant_id, store_id, false)'),
        ('station_daily_metrics', 'pos_private.can_access(tenant_id, store_id, false)')
    ) AS scope(table_name, predicate)
    LOOP
        EXECUTE format('ALTER TABLE pos.%I ENABLE ROW LEVEL SECURITY', relation.table_name);
        EXECUTE format('ALTER TABLE pos.%I FORCE ROW LEVEL SECURITY', relation.table_name);
        EXECUTE format(
            'CREATE POLICY scoped_access ON pos.%I TO pos_runtime, pos_worker USING (%s) WITH CHECK (%s)',
            relation.table_name, relation.predicate, relation.predicate
        );
    END LOOP;
END
$policies$;

CREATE POLICY read_tenant_fact ON pos.tenants FOR SELECT TO pos_scope_reader USING (true);
CREATE POLICY read_store_fact ON pos.stores FOR SELECT TO pos_scope_reader USING (true);
CREATE POLICY read_membership_fact ON pos.memberships FOR SELECT TO pos_scope_reader USING (true);
CREATE POLICY read_assignment_fact ON pos.store_memberships FOR SELECT TO pos_scope_reader USING (true);

GRANT SELECT ON TABLE
    pos.tenants,
    pos.stores,
    pos.tenant_modules,
    pos.memberships,
    pos.store_settings,
    pos.store_memberships,
    pos.employee_permissions,
    pos.receipt_series,
    pos.registers,
    pos.devices,
    pos.categories,
    pos.tax_profiles,
    pos.products,
    pos.store_products,
    pos.modifier_groups,
    pos.modifier_options,
    pos.product_modifier_groups,
    pos.imports,
    pos.stations,
    pos.station_members,
    pos.category_station_routes,
    pos.product_station_routes,
    pos.processed_commands,
    pos.tickets,
    pos.ticket_name_presets,
    pos.order_rounds,
    pos.order_lines,
    pos.order_units,
    pos.ticket_adjustments,
    pos.unit_adjustments,
    pos.ticket_transfers,
    pos.ticket_transfer_units,
    pos.production_jobs,
    pos.production_events,
    pos.shifts,
    pos.checkout_sessions,
    pos.payment_attempts,
    pos.payments,
    pos.payment_tenders,
    pos.receipts,
    pos.receipt_lines,
    pos.refunds,
    pos.refund_tenders,
    pos.refund_receipts,
    pos.cash_movements,
    pos.printers,
    pos.printer_routes,
    pos.printer_bindings,
    pos.receipt_templates,
    pos.print_jobs,
    pos.print_attempts,
    pos.store_stream_counters,
    pos.store_event_stream,
    pos.outbox_events,
    pos.sync_cursors,
    pos.audit_events,
    pos.approval_requests,
    pos.notification_preferences,
    pos.report_projection_offsets,
    pos.daily_sales_summary,
    pos.product_sales_summary,
    pos.employee_sales_summary,
    pos.station_daily_metrics
TO pos_runtime;

GRANT INSERT, UPDATE, DELETE ON TABLE
    pos.receipt_series,
    pos.registers,
    pos.categories,
    pos.tax_profiles,
    pos.products,
    pos.store_products,
    pos.modifier_groups,
    pos.modifier_options,
    pos.product_modifier_groups,
    pos.imports,
    pos.stations,
    pos.station_members,
    pos.category_station_routes,
    pos.product_station_routes,
    pos.tickets,
    pos.ticket_name_presets,
    pos.order_units,
    pos.production_jobs,
    pos.shifts,
    pos.checkout_sessions,
    pos.payment_attempts,
    pos.printers,
    pos.printer_routes,
    pos.printer_bindings,
    pos.receipt_templates,
    pos.store_stream_counters,
    pos.outbox_events,
    pos.sync_cursors,
    pos.approval_requests,
    pos.notification_preferences,
    pos.report_projection_offsets,
    pos.daily_sales_summary,
    pos.product_sales_summary,
    pos.employee_sales_summary,
    pos.station_daily_metrics
TO pos_runtime;

-- Retain the logical print intent and deduplication key even before an attempt.
GRANT INSERT, UPDATE ON pos.print_jobs TO pos_runtime;

GRANT INSERT ON TABLE
    pos.processed_commands,
    pos.order_rounds,
    pos.order_lines,
    pos.ticket_adjustments,
    pos.unit_adjustments,
    pos.ticket_transfers,
    pos.ticket_transfer_units,
    pos.production_events,
    pos.payments,
    pos.payment_tenders,
    pos.receipts,
    pos.receipt_lines,
    pos.refunds,
    pos.refund_tenders,
    pos.refund_receipts,
    pos.cash_movements,
    pos.print_attempts,
    pos.store_event_stream,
    pos.audit_events
TO pos_runtime;

-- Worker logins operate one authenticated member/store scope at a time.
GRANT SELECT ON pos.store_event_stream, pos.outbox_events, pos.print_jobs, pos.print_attempts,
    pos.report_projection_offsets, pos.daily_sales_summary, pos.product_sales_summary,
    pos.employee_sales_summary, pos.station_daily_metrics TO pos_worker;
GRANT UPDATE ON pos.outbox_events, pos.print_jobs TO pos_worker;
GRANT INSERT ON pos.print_attempts TO pos_worker;
GRANT INSERT, UPDATE, DELETE ON pos.report_projection_offsets, pos.daily_sales_summary,
    pos.product_sales_summary, pos.employee_sales_summary, pos.station_daily_metrics TO pos_worker;

CREATE FUNCTION pos_private.reject_history_mutation() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    RAISE EXCEPTION 'Committed history is append-only: %', TG_TABLE_NAME
        USING ERRCODE = '55000';
END
$$;
REVOKE ALL ON FUNCTION pos_private.reject_history_mutation() FROM PUBLIC;

DO $history$
DECLARE
    relation text;
BEGIN
    FOREACH relation IN ARRAY ARRAY['processed_commands', 'order_rounds', 'order_lines', 'ticket_adjustments', 'unit_adjustments', 'ticket_transfers', 'ticket_transfer_units', 'production_events', 'payments', 'payment_tenders', 'receipts', 'receipt_lines', 'refunds', 'refund_tenders', 'refund_receipts', 'cash_movements', 'print_attempts', 'store_event_stream', 'audit_events']
    LOOP
        EXECUTE format(
            'CREATE TRIGGER immutable_history BEFORE UPDATE OR DELETE ON pos.%I
             FOR EACH ROW EXECUTE FUNCTION pos_private.reject_history_mutation()',
            relation
        );
    END LOOP;
END
$history$;

CREATE FUNCTION pos_private.keep_print_payload() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF ROW(NEW.tenant_id, NEW.store_id, NEW.id, NEW.route_id, NEW.printer_id,
           NEW.document_key, NEW.revision, NEW.payload, NEW.copy_of, NEW.created_at)
        IS DISTINCT FROM
       ROW(OLD.tenant_id, OLD.store_id, OLD.id, OLD.route_id, OLD.printer_id,
           OLD.document_key, OLD.revision, OLD.payload, OLD.copy_of, OLD.created_at)
    THEN
        RAISE EXCEPTION 'Print job document identity and payload are immutable'
            USING ERRCODE = '55000';
    END IF;
    IF NEW.lease_generation < OLD.lease_generation THEN
        RAISE EXCEPTION 'Print lease generation cannot decrease'
            USING ERRCODE = '55000';
    END IF;
    RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION pos_private.keep_print_payload() FROM PUBLIC;
CREATE TRIGGER immutable_print_document BEFORE UPDATE ON pos.print_jobs
    FOR EACH ROW EXECUTE FUNCTION pos_private.keep_print_payload();
CREATE TRIGGER immutable_print_intent BEFORE DELETE ON pos.print_jobs
    FOR EACH ROW EXECUTE FUNCTION pos_private.reject_history_mutation();

CREATE UNIQUE INDEX one_open_shift_per_register ON pos.shifts (tenant_id, store_id, register_id)
    WHERE closed_at IS NULL;
CREATE UNIQUE INDEX one_active_checkout_per_ticket ON pos.checkout_sessions (tenant_id, store_id, ticket_id)
    WHERE status IN ('ACTIVE', 'REVIEW');
CREATE INDEX open_ticket_list ON pos.tickets (tenant_id, store_id, opened_at DESC)
    WHERE status IN ('OPEN', 'CHECKOUT');
CREATE INDEX station_inbox ON pos.production_jobs (tenant_id, store_id, station_id, status, queued_at);
CREATE INDEX receipts_by_business_date ON pos.receipts (tenant_id, store_id, business_date);
CREATE INDEX refund_receipts_by_business_date ON pos.refund_receipts (tenant_id, store_id, business_date);
CREATE INDEX shift_ledger_by_time ON pos.cash_movements (tenant_id, store_id, shift_id, created_at);
CREATE INDEX printer_queue ON pos.print_jobs (tenant_id, store_id, printer_id, status, created_at);
CREATE INDEX print_lease_expiry ON pos.print_jobs (tenant_id, store_id, lease_expires_at)
    WHERE status = 'SENDING';
CREATE INDEX outbox_due ON pos.outbox_events (tenant_id, store_id, next_attempt_at)
    WHERE delivery_status IN ('PENDING', 'FAILED');
CREATE INDEX audit_by_time ON pos.audit_events (tenant_id, store_id, created_at);
CREATE INDEX audit_by_target ON pos.audit_events (tenant_id, store_id, target_type, target_id);
