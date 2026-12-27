-- An email proof can create one credential record. Only a protected hash survives delivery.
CREATE TABLE pos_private.owner_email_proofs (
    proof_hash bytea PRIMARY KEY CHECK (octet_length(proof_hash) = 32),
    normalized_email text NOT NULL CHECK (
        char_length(normalized_email) BETWEEN 3 AND 254
        AND normalized_email = lower(btrim(normalized_email))
    ),
    delivery_email text NOT NULL CHECK (normalized_email = lower(delivery_email)),
    expires_at timestamptz NOT NULL,
    consumed_at timestamptz
);

CREATE TABLE pos_private.verified_owner_emails (
    user_id uuid PRIMARY KEY REFERENCES pos.users(id) ON DELETE RESTRICT,
    delivery_email text NOT NULL CHECK (char_length(delivery_email) BETWEEN 3 AND 254),
    verified_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX owner_email_proofs_expiry ON pos_private.owner_email_proofs (expires_at);

CREATE TABLE pos_private.owner_enrollment_limits (
    kind text NOT NULL CHECK (kind IN ('register_peer', 'register_email', 'verify_peer')),
    subject_hash bytea NOT NULL CHECK (octet_length(subject_hash) = 32),
    attempts integer NOT NULL CHECK (attempts > 0),
    window_end timestamptz NOT NULL,
    PRIMARY KEY (kind, subject_hash)
);

CREATE INDEX owner_enrollment_limits_expiry ON pos_private.owner_enrollment_limits (window_end);

REVOKE ALL ON TABLE pos_private.owner_email_proofs, pos_private.owner_enrollment_limits FROM PUBLIC;
REVOKE ALL ON TABLE pos_private.verified_owner_emails FROM PUBLIC;
GRANT INSERT (user_id, delivery_email) ON pos_private.verified_owner_emails TO pos_owner_enrollment;
GRANT SELECT, INSERT, DELETE ON pos_private.owner_email_proofs TO pos_owner_enrollment;
GRANT UPDATE (consumed_at) ON pos_private.owner_email_proofs TO pos_owner_enrollment;
GRANT SELECT, INSERT, UPDATE, DELETE ON pos_private.owner_enrollment_limits TO pos_owner_enrollment;

GRANT INSERT (id, normalized_email, status) ON pos.users TO pos_owner_enrollment;
GRANT INSERT (user_id, password_verifier) ON pos.owner_credentials TO pos_owner_enrollment;
