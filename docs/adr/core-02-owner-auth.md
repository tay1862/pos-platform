# CORE-02 Owner authentication

Blueprint §§5.2, 11, 12 and 16 delegate library selection and verification to CORE-02. [Master Blueprint](../blueprint/POS_Master_Blueprint_v1.0.md) · [Readiness checklist](https://github.com/tay1862/pos-platform/issues/7)

## Library selection

Use the Kanidm `webauthn-rs` 0.6.3 passkey API for browser ceremonies. The published crate points to source commit `39b46e4a632bccd29b45b12e3aaa28cecbd85c01` and requires Rust 1.89. The project pins Rust 1.101.0. The library verifies origin, RP ID, challenge, credential signature and user verification. Keep ceremony state on the server in PostgreSQL. Its opt-in serialization feature is used only for that storage. Use the matching software authenticator in integration tests. [Library documentation](https://docs.rs/webauthn-rs/0.6.3) · [Published source](https://github.com/kanidm/webauthn-rs/commit/39b46e4a632bccd29b45b12e3aaa28cecbd85c01)

`passkey-auth` 0.3.2 offers a pure Rust alternative and the same minimum Rust version. This implementation uses Kanidm's versioned ceremony interfaces and its matching test client. Continue to use RustCrypto Argon2id and Lettre STARTTLS for password verification and email proofs within the Rust modular monolith. The official staging origin and RP ID require owner-controlled DNS and HTTPS.

## Threat model

| Threat | Control |
|---|---|
| Account enumeration or password guessing | Common public errors, dummy Argon2id work for unknown accounts, persisted address and peer limits, bounded hash workers. |
| Repeated PIN verification | Persist separate budgets for the peer and the authenticated device. Share the five-failure employee lock across activation and all verified devices on the membership. |
| Client address forwarding | Use the TCP peer by default. Take one canonical client address from an exact configured edge only. The edge overwrites the header on the private connection. |
| Password disclosure before the first passkey | First enrollment also requires a short-lived proof sent to the previously verified email. Enrollment fails when an existing passkey is present. |
| Cross-origin requests and phishing | Explicit HTTPS origin and host-only RP ID, exact Origin on browser mutations, WebAuthn user verification and no permissive CORS. |
| Replay and competing enrollment | Random hashed flow handles, server-side expiring challenge state, atomic consumption and an account transaction lock. Claim challenge before verification and persist the updated credential before a session can be issued. |
| Credential database exposure | Separate scoped login, Argon2id verifiers, public passkey metadata, hashes for email proofs and session credentials. Redact proof, credential and session data from response diagnostics and telemetry. |
| Overprivileged auth service login | Startup rejects overlapping application-role membership and unauthorized grants on sensitive columns. The database provisioning roles establish the required grants before the API starts. |
| Loss of passkey or mailbox | Recovery pairs a pre-issued high-entropy offline secret with a fresh proof from the verified mailbox, then replaces both sign-in factors and revokes existing sessions in one audited transaction. |
| Web session misuse | HTTPS-only HttpOnly host cookies, strict same-site policy, exact Origin on cookie-backed mutations and server-side expiry and credential-version checks. Store authority is derived from current membership separately. |

The recovery transaction preserves the global user and existing business memberships. Separate Owner invitations and last-Owner membership controls remain downstream work. Live-origin and incident-drill evidence remain pending. [Recovery runbook](../runbooks/owner-recovery.md) · [CORE-02 evidence](../qa/CORE-02.md)
