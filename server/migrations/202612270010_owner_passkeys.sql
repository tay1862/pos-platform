-- Global authentication state, before membership and store selection.
CREATE TABLE pos_private.owner_passkeys (
    user_id uuid PRIMARY KEY REFERENCES pos.owner_credentials(user_id) ON DELETE RESTRICT,
    credential_id bytea NOT NULL UNIQUE,
    credential jsonb NOT NULL CHECK (jsonb_typeof(credential) = 'object'),
    revision bigint NOT NULL DEFAULT 1 CHECK (revision > 0)
);

CREATE TABLE pos_private.owner_auth_attempts (
    token_hash bytea PRIMARY KEY CHECK (octet_length(token_hash) = 32),
    user_id uuid NOT NULL REFERENCES pos.owner_credentials(user_id) ON DELETE RESTRICT,
    credential_version bigint NOT NULL CHECK (credential_version > 0),
    purpose text NOT NULL CHECK (purpose IN ('SETUP', 'REGISTER', 'SIGN_IN')),
    email_code_hash bytea CHECK (octet_length(email_code_hash) = 32),
    ceremony jsonb,
    passkey_revision bigint CHECK (passkey_revision > 0),
    expires_at timestamptz NOT NULL,
    CHECK ((purpose = 'SETUP') = (email_code_hash IS NOT NULL)),
    CHECK ((purpose <> 'SETUP') = (ceremony IS NOT NULL)),
    CHECK ((purpose = 'SIGN_IN') = (passkey_revision IS NOT NULL))
);
CREATE INDEX owner_auth_attempts_expiry ON pos_private.owner_auth_attempts (expires_at);

CREATE TABLE pos_private.owner_auth_limits (
    kind text NOT NULL CHECK (kind IN ('login_peer', 'login_email', 'ceremony_peer')),
    subject_hash bytea NOT NULL CHECK (octet_length(subject_hash) = 32),
    attempts integer NOT NULL CHECK (attempts > 0),
    window_end timestamptz NOT NULL,
    PRIMARY KEY (kind, subject_hash)
);
CREATE INDEX owner_auth_limits_expiry ON pos_private.owner_auth_limits (window_end);

CREATE TABLE pos_private.owner_web_sessions (
    token_hash bytea PRIMARY KEY CHECK (octet_length(token_hash) = 32),
    user_id uuid NOT NULL REFERENCES pos.owner_credentials(user_id) ON DELETE RESTRICT,
    credential_version bigint NOT NULL CHECK (credential_version > 0),
    created_at timestamptz NOT NULL DEFAULT now(),
    expires_at timestamptz NOT NULL CHECK (expires_at > created_at),
    revoked_at timestamptz
);
CREATE INDEX owner_web_sessions_expiry ON pos_private.owner_web_sessions (expires_at);
CREATE INDEX owner_web_sessions_user ON pos_private.owner_web_sessions (user_id);

CREATE TABLE pos_private.owner_auth_events (
    request_id uuid PRIMARY KEY,
    user_id uuid NOT NULL REFERENCES pos.owner_credentials(user_id) ON DELETE RESTRICT,
    action text NOT NULL CHECK (action IN ('PASSKEY_ENROLLED', 'SIGNED_IN', 'SIGNED_OUT')),
    occurred_at timestamptz NOT NULL DEFAULT now()
);

REVOKE ALL ON pos_private.owner_passkeys, pos_private.owner_auth_attempts,
    pos_private.owner_auth_limits, pos_private.owner_web_sessions,
    pos_private.owner_auth_events FROM PUBLIC;
GRANT SELECT (id, normalized_email, status) ON pos.users TO pos_owner_auth;
GRANT SELECT (user_id, password_verifier, credential_version) ON pos.owner_credentials TO pos_owner_auth;
GRANT SELECT ON pos_private.verified_owner_emails TO pos_owner_auth;
GRANT SELECT, INSERT ON pos_private.owner_passkeys TO pos_owner_auth;
GRANT UPDATE (credential, revision) ON pos_private.owner_passkeys TO pos_owner_auth;
GRANT SELECT, INSERT, DELETE ON pos_private.owner_auth_attempts TO pos_owner_auth;
GRANT SELECT, INSERT, UPDATE, DELETE ON pos_private.owner_auth_limits TO pos_owner_auth;
GRANT SELECT, INSERT ON pos_private.owner_web_sessions TO pos_owner_auth;
GRANT UPDATE (revoked_at) ON pos_private.owner_web_sessions TO pos_owner_auth;
GRANT INSERT (request_id, user_id, action) ON pos_private.owner_auth_events TO pos_owner_auth;
