-- A pending credential receives its first verifier through a one-time activation.
-- Existing CORE-02 credentials and proofs were issued at version one.
ALTER TABLE pos.employee_credentials ALTER COLUMN pin_verifier DROP NOT NULL;
ALTER TABLE pos.activation_codes ADD COLUMN pin_version bigint NOT NULL DEFAULT 1 CHECK (pin_version > 0);
ALTER TABLE pos.device_sessions ADD COLUMN pin_version bigint NOT NULL DEFAULT 1 CHECK (pin_version > 0);

GRANT INSERT (tenant_id, membership_id) ON pos.employee_credentials TO pos_device_auth;
GRANT UPDATE (pin_verifier) ON pos.employee_credentials TO pos_device_auth;
CREATE POLICY device_auth_pin_initialization ON pos.employee_credentials AS RESTRICTIVE
    FOR INSERT TO pos_device_auth WITH CHECK (pin_verifier IS NULL AND credential_version = 1);

GRANT SELECT (credential_version) ON pos.employee_credentials TO pos_owner_auth;
GRANT UPDATE (pin_verifier, credential_version, failed_attempts, locked_until) ON pos.employee_credentials TO pos_owner_auth;
GRANT INSERT (pin_version) ON pos.activation_codes TO pos_owner_auth;

-- A PIN belongs to the tenant membership, so a reset must cover every active
-- store in which that credential currently grants access.
GRANT CREATE ON SCHEMA pos_private TO pos_scope_reader;
CREATE FUNCTION pos_private.owner_can_reset_employee_pin(
    row_tenant uuid, selected_store uuid, owner_membership uuid, employee_membership uuid
) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
    SELECT EXISTS (
        SELECT 1
        FROM pos.memberships employee
        JOIN pos.users account ON account.id = employee.user_id AND account.status = 'ACTIVE'
        JOIN pos.store_memberships selected ON selected.tenant_id = employee.tenant_id
            AND selected.membership_id = employee.id AND selected.store_id = selected_store
        WHERE employee.tenant_id = row_tenant AND employee.id = employee_membership
            AND employee.status = 'ACTIVE' AND employee.role IN ('STAFF', 'KITCHEN')
            AND NOT EXISTS (
                SELECT 1 FROM pos.store_memberships assignment
                JOIN pos.stores store ON store.tenant_id = assignment.tenant_id AND store.id = assignment.store_id
                WHERE assignment.tenant_id = row_tenant AND assignment.membership_id = employee_membership
                    AND store.status = 'ACTIVE'
                    AND NOT EXISTS (
                        SELECT 1 FROM pos.store_memberships owner_assignment
                        WHERE owner_assignment.tenant_id = row_tenant AND owner_assignment.store_id = assignment.store_id
                            AND owner_assignment.membership_id = owner_membership
                    )
            )
    );
$$;
REVOKE ALL ON FUNCTION pos_private.owner_can_reset_employee_pin(uuid, uuid, uuid, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION pos_private.owner_can_reset_employee_pin(uuid, uuid, uuid, uuid) TO pos_owner_auth;
ALTER FUNCTION pos_private.owner_can_reset_employee_pin(uuid, uuid, uuid, uuid) OWNER TO pos_scope_reader;
REVOKE CREATE ON SCHEMA pos_private FROM pos_scope_reader;

CREATE POLICY owner_employee_pin_reset ON pos.employee_credentials FOR UPDATE TO pos_owner_auth USING (
    EXISTS (SELECT 1 FROM pos_private.owner_device_request_scope() s
        WHERE s.tenant_id = employee_credentials.tenant_id AND s.recent_mfa
          AND pos_private.owner_can_reset_employee_pin(s.tenant_id, s.store_id, s.membership_id, employee_credentials.membership_id))
) WITH CHECK (pin_verifier IS NULL AND failed_attempts = 0 AND locked_until IS NULL AND EXISTS (
    SELECT 1 FROM pos_private.owner_device_request_scope() s
        WHERE s.tenant_id = employee_credentials.tenant_id AND s.recent_mfa
          AND pos_private.owner_can_reset_employee_pin(s.tenant_id, s.store_id, s.membership_id, employee_credentials.membership_id)
));

GRANT SELECT (tenant_id, store_id, actor_id, command_id, action, request_hash) ON pos.processed_commands TO pos_owner_auth;
GRANT INSERT (tenant_id, store_id, actor_id, command_id, action, request_hash, result) ON pos.processed_commands TO pos_owner_auth;
CREATE POLICY owner_pin_reset_read ON pos.processed_commands FOR SELECT TO pos_owner_auth USING (
    action = 'EMPLOYEE_PIN_RESET' AND EXISTS (SELECT 1 FROM pos_private.owner_device_request_scope() s
        WHERE s.tenant_id = processed_commands.tenant_id AND s.store_id = processed_commands.store_id
            AND s.membership_id = processed_commands.actor_id AND s.recent_mfa)
);
CREATE POLICY owner_pin_reset_write ON pos.processed_commands FOR INSERT TO pos_owner_auth WITH CHECK (
    action = 'EMPLOYEE_PIN_RESET' AND EXISTS (SELECT 1 FROM pos_private.owner_device_request_scope() s
        WHERE s.tenant_id = processed_commands.tenant_id AND s.store_id = processed_commands.store_id
            AND s.membership_id = processed_commands.actor_id AND s.recent_mfa)
);
ALTER POLICY owner_device_audit ON pos.audit_events WITH CHECK (
    EXISTS (SELECT 1 FROM pos_private.owner_device_request_scope() s WHERE s.tenant_id = audit_events.tenant_id
        AND s.store_id = audit_events.store_id AND s.membership_id = audit_events.actor_id AND s.recent_mfa)
    AND action IN ('DEVICE_ACTIVATION_ISSUED', 'DEVICE_REVOKED', 'EMPLOYEE_PIN_RESET')
);

CREATE FUNCTION pos_private.enforce_employee_pin_transition() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF pg_has_role(current_user, 'pos_device_auth', 'USAGE') AND (
        OLD.pin_verifier IS NOT NULL OR NEW.pin_verifier IS NULL OR NEW.credential_version <> OLD.credential_version
    ) THEN
        RAISE EXCEPTION 'Native device auth can only enroll a pending PIN' USING ERRCODE = '42501';
    END IF;
    IF pg_has_role(current_user, 'pos_owner_auth', 'USAGE') AND (
        NEW.pin_verifier IS NOT NULL OR NEW.credential_version <> OLD.credential_version + 1
    ) THEN
        RAISE EXCEPTION 'Owner PIN recovery must advance the credential version' USING ERRCODE = '42501';
    END IF;
    RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION pos_private.enforce_employee_pin_transition() FROM PUBLIC;
CREATE TRIGGER employee_pin_transition BEFORE UPDATE OF pin_verifier, credential_version ON pos.employee_credentials
    FOR EACH ROW EXECUTE FUNCTION pos_private.enforce_employee_pin_transition();
