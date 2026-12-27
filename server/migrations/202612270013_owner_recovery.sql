CREATE TABLE pos_private.owner_recovery_codes (
    user_id uuid PRIMARY KEY REFERENCES pos.owner_credentials(user_id) ON DELETE RESTRICT,
    credential_version bigint NOT NULL CHECK (credential_version > 0),
    code_hash bytea NOT NULL UNIQUE CHECK (octet_length(code_hash) = 32)
);

CREATE TABLE pos_private.owner_recovery_attempts (
    handle_hash bytea PRIMARY KEY CHECK (octet_length(handle_hash) = 32),
    user_id uuid NOT NULL REFERENCES pos.owner_credentials(user_id) ON DELETE RESTRICT,
    credential_version bigint NOT NULL CHECK (credential_version > 0),
    recovery_hash bytea NOT NULL CHECK (octet_length(recovery_hash) = 32),
    mail_hash bytea CHECK (octet_length(mail_hash) = 32),
    ceremony jsonb,
    expires_at timestamptz NOT NULL,
    CHECK ((mail_hash IS NULL) <> (ceremony IS NULL))
);
CREATE INDEX owner_recovery_attempts_expiry ON pos_private.owner_recovery_attempts (expires_at);
CREATE INDEX owner_recovery_attempts_user ON pos_private.owner_recovery_attempts (user_id);

ALTER TABLE pos_private.owner_auth_limits DROP CONSTRAINT owner_auth_limits_kind_check;
ALTER TABLE pos_private.owner_auth_limits ADD CONSTRAINT owner_auth_limits_kind_check
    CHECK (kind IN ('login_peer', 'login_email', 'ceremony_peer', 'recovery_peer', 'recovery_email'));
ALTER TABLE pos_private.owner_auth_events DROP CONSTRAINT owner_auth_events_action_check;
ALTER TABLE pos_private.owner_auth_events ADD CONSTRAINT owner_auth_events_action_check
    CHECK (action IN ('PASSKEY_ENROLLED', 'SIGNED_IN', 'SIGNED_OUT', 'SESSION_ROTATED', 'REFRESH_REUSED',
                      'STORE_SELECTED', 'RECOVERY_CODE_CREATED', 'RECOVERY_COMPLETED'));

REVOKE ALL ON pos_private.owner_recovery_codes, pos_private.owner_recovery_attempts FROM PUBLIC;
GRANT SELECT, INSERT, UPDATE (credential_version, code_hash) ON pos_private.owner_recovery_codes TO pos_owner_auth;
GRANT SELECT, INSERT, DELETE ON pos_private.owner_recovery_attempts TO pos_owner_auth;

-- The API verifies the new WebAuthn credential and password policy. The database
-- gates credential replacement on the current one-shot recovery state.
CREATE FUNCTION pos_private.complete_owner_recovery(
    attempt_hash bytea, verifier text, key_id bytea, key_data jsonb, next_code_hash bytea, request uuid
) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    owner_id uuid;
    version_before bigint;
    previous_code_hash bytea;
BEGIN
    SELECT a.user_id INTO owner_id FROM pos_private.owner_recovery_attempts a
    WHERE a.handle_hash = attempt_hash AND a.ceremony IS NOT NULL AND a.expires_at > clock_timestamp();
    IF NOT FOUND THEN
        RETURN false;
    END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended(owner_id::text, 20261227));
    DELETE FROM pos_private.owner_recovery_attempts a
    WHERE a.handle_hash = attempt_hash AND a.ceremony IS NOT NULL AND a.expires_at > clock_timestamp()
    RETURNING a.credential_version, a.recovery_hash INTO version_before, previous_code_hash;
    IF NOT FOUND THEN
        RETURN false;
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM pos.owner_credentials c
        JOIN pos.users u ON u.id = c.user_id AND u.status = 'ACTIVE'
        JOIN pos_private.owner_recovery_codes r ON r.user_id = c.user_id
        WHERE c.user_id = owner_id AND c.credential_version = version_before
          AND r.credential_version = version_before AND r.code_hash = previous_code_hash
    ) THEN
        RETURN false;
    END IF;
    UPDATE pos_private.owner_passkeys
    SET credential_id = key_id, credential = key_data, revision = revision + 1
    WHERE user_id = owner_id AND credential_id <> key_id;
    IF NOT FOUND THEN
        RETURN false;
    END IF;
    UPDATE pos.owner_credentials SET password_verifier = verifier, credential_version = version_before + 1
    WHERE user_id = owner_id;
    UPDATE pos_private.owner_recovery_codes SET code_hash = next_code_hash, credential_version = version_before + 1
    WHERE user_id = owner_id;
    UPDATE pos_private.owner_web_families SET revoked_at = now() WHERE user_id = owner_id AND revoked_at IS NULL;
    UPDATE pos_private.owner_web_sessions SET revoked_at = now()
    WHERE user_id = owner_id AND family_id IS NULL AND revoked_at IS NULL;
    DELETE FROM pos_private.owner_recovery_attempts WHERE user_id = owner_id;
    INSERT INTO pos_private.owner_auth_events (request_id, user_id, action) VALUES (request, owner_id, 'RECOVERY_COMPLETED');
    RETURN true;
END;
$$;
REVOKE ALL ON FUNCTION pos_private.complete_owner_recovery(bytea, text, bytea, jsonb, bytea, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION pos_private.complete_owner_recovery(bytea, text, bytea, jsonb, bytea, uuid) TO pos_owner_auth;
