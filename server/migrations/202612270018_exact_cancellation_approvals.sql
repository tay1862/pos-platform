ALTER TABLE pos.approval_requests
    ADD COLUMN cancellation jsonb,
    ADD COLUMN requester_epoch bigint,
    ADD CONSTRAINT approval_cancellation_binding CHECK (
        (cancellation IS NULL AND requester_epoch IS NULL)
        OR (cancellation IS NOT NULL AND jsonb_typeof(cancellation) = 'object'
            AND requester_epoch IS NOT NULL AND requester_epoch > 0
            AND action = 'ticket.cancel_started' AND octet_length(payload_hash) = 32)
    );

CREATE FUNCTION pos_private.approval_role() RETURNS text
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT m.role FROM pos.memberships m
    WHERE m.tenant_id::text = current_setting('app.tenant_id', true)
      AND m.id::text = current_setting('app.membership_id', true)
      AND m.status = 'ACTIVE';
$$;
REVOKE ALL ON FUNCTION pos_private.approval_role() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION pos_private.approval_role() TO pos_runtime;

GRANT CREATE ON SCHEMA pos_private TO pos_scope_reader;
CREATE FUNCTION pos_private.active_approval_member(
    tenant uuid, store uuid, member uuid, expected_role text, epoch bigint
) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
    SELECT pos_private.can_access(tenant, store, false) AND EXISTS (
        SELECT 1 FROM pos.memberships m
        JOIN pos.users u ON u.id = m.user_id AND u.status = 'ACTIVE'
        JOIN pos.store_memberships sm ON (sm.tenant_id, sm.membership_id) = (m.tenant_id, m.id)
        WHERE (m.tenant_id, m.id, sm.store_id) = (tenant, member, store)
          AND m.status = 'ACTIVE' AND m.role = expected_role
          AND (epoch IS NULL OR m.auth_version = epoch)
    );
$$;
REVOKE ALL ON FUNCTION pos_private.active_approval_member(uuid, uuid, uuid, text, bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION pos_private.active_approval_member(uuid, uuid, uuid, text, bigint) TO pos_runtime;
ALTER FUNCTION pos_private.active_approval_member(uuid, uuid, uuid, text, bigint) OWNER TO pos_scope_reader;
REVOKE CREATE ON SCHEMA pos_private FROM pos_scope_reader;

CREATE POLICY approval_audience ON pos.approval_requests AS RESTRICTIVE FOR SELECT TO pos_runtime USING (
    cancellation IS NOT NULL AND (
        pos_private.approval_role() = 'OWNER'
        OR (pos_private.approval_role() = 'STAFF' AND requester_id::text = current_setting('app.membership_id', true))
    )
);
CREATE POLICY approval_request_actor ON pos.approval_requests AS RESTRICTIVE FOR INSERT TO pos_runtime WITH CHECK (
    cancellation IS NOT NULL AND pos_private.approval_role() = 'STAFF'
    AND requester_id::text = current_setting('app.membership_id', true)
    AND status = 'PENDING' AND approver_id IS NULL AND consumed_at IS NULL
);
CREATE POLICY approval_transition_actor ON pos.approval_requests AS RESTRICTIVE FOR UPDATE TO pos_runtime USING (
    cancellation IS NOT NULL AND (
        (status = 'PENDING' AND pos_private.approval_role() = 'OWNER')
        OR (status = 'APPROVED' AND pos_private.approval_role() = 'STAFF'
            AND requester_id::text = current_setting('app.membership_id', true))
    )
) WITH CHECK (
    (status IN ('APPROVED', 'DENIED') AND pos_private.approval_role() = 'OWNER'
        AND approver_id::text = current_setting('app.membership_id', true))
    OR (status = 'CONSUMED' AND pos_private.approval_role() = 'STAFF'
        AND requester_id::text = current_setting('app.membership_id', true))
);

REVOKE UPDATE, DELETE ON pos.approval_requests FROM pos_runtime;
GRANT UPDATE (status, approver_id, consumed_at) ON pos.approval_requests TO pos_runtime;

CREATE FUNCTION pos_private.check_approval_transition() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF OLD.cancellation IS NOT NULL AND pg_has_role(current_user, 'pos_runtime', 'USAGE') AND (
        OLD.expires_at <= clock_timestamp()
        OR NOT (
            (OLD.status = 'PENDING' AND NEW.status IN ('APPROVED', 'DENIED') AND NEW.approver_id IS NOT NULL)
            OR (OLD.status = 'APPROVED' AND NEW.status = 'CONSUMED'
                AND NEW.approver_id IS NOT DISTINCT FROM OLD.approver_id)
        )
    ) THEN
        RAISE EXCEPTION 'The approval transition is unavailable'
            USING ERRCODE = '23514', CONSTRAINT = 'approval_transition_available';
    END IF;
    RETURN NEW;
END;
$$;
CREATE TRIGGER approval_transition BEFORE UPDATE OF status, approver_id, consumed_at ON pos.approval_requests
    FOR EACH ROW EXECUTE FUNCTION pos_private.check_approval_transition();
REVOKE ALL ON FUNCTION pos_private.check_approval_transition() FROM PUBLIC;
