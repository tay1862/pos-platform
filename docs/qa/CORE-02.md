# CORE-02 identity and device sessions

**Status IN_PROGRESS.** Branch `core/core-02` is based on [verified CORE-01](CORE-01.md) at `9bdc2c9533f67a49531242e3365da09584495445`. Software work follows the [owner’s sequencing decision](https://github.com/tay1862/pos-platform/issues/5#issuecomment-8120108241). Gate A stays open for physical testing.

## Owner email enrollment checkpoint

- `POST /v1/auth/register` accepts a single normalized account email and sends a 15-minute one-time proof using the configured authenticated STARTTLS relay. The response is the same for an existing address. The original mailbox spelling is preserved for delivery and stored with the verified record for later recovery.
- `POST /v1/auth/verify-email` consumes the proof and creates the owner identity and Argon2id password verifier in one PostgreSQL transaction. It cannot overwrite an existing credential. Rate limits are stored per trusted network peer and address. No session is issued at this stage.
- The migration uses a dedicated least-privilege enrollment role with insert-only access to global user and password-verifier records. The role cannot read credentials or product records. Random proofs are delivered to the email adapter and stored only as SHA-256 digests. The API errors and response bodies contain request IDs and no proof or password.
- The implementation uses RustCrypto Argon2 0.6.0 with distinct random salts and standard defaults, OS-backed randomness, and Lettre with Rustls for SMTP. No external identity service is added. A small worker bound limits concurrent password hashing.

### Development setup

Run `server/db/bootstrap-core-01.sql` followed by `server/db/bootstrap-owner-enrollment.sql` as the database administrator before running the latest SQLx migrations. Provision a dedicated login inheriting `pos_owner_enrollment`. Leave its credentials out of Git and separate from the probe, migration, runtime and worker logins.

The two routes are enabled when `POS_OWNER_ENROLLMENT_DATABASE_URL` and the authenticated `POS_ENROLLMENT_SMTP_RELAY`, `POS_ENROLLMENT_SMTP_FROM`, `POS_ENROLLMENT_SMTP_USERNAME` and `POS_ENROLLMENT_SMTP_PASSWORD` settings are supplied. Without the enrollment DB setting the API continues to serve its Foundation probes. Rate limiting uses the TCP peer and does not trust an arbitrary forwarded address. Before enabling enrollment behind Caddy, configure the edge limiter and trusted client-address boundary. Use a verified sender and test delivery before staging. Establish expiry cleanup before live traffic.

## Actual validation

- `cargo fmt --manifest-path server/Cargo.toml --all -- --check`, locked workspace Clippy, tests and build passed. The unit suite tested mailbox validation, proof format and existing liveness behavior.
- `python3 tests/integration/core02_enrollment_postgres.py` passed the real PostgreSQL 17.12 route suite with SQLx CLI 0.9.1 and SCRAM host authentication. The suite ran from a clean schema and a retained FND-01 database. It checked concurrent proof use, expiry, duplicate-account protection, distinct privileges, actual Argon2id verification, address and peer rate limits, and absence of sessions. The mail was captured in-process for the test. Hosted CI is configured to run the same suite on a separate disposable database.
- `python tests/integration/foundation.py contracts` and `actionlint` passed. The blueprint is unchanged.

## Acceptance remaining

This checkpoint covers email proof and initial password enrollment in Blueprint §§5.2 and 12.1. No live SMTP relay or real mailbox was exercised. Owner login, MFA/passkey enrollment and recovery, employee activation/PIN and revocation, refresh rotation, scoped access sessions, and web cookie/CSRF acceptance remain to be finished before CORE-02 can be VERIFIED under SEC-03/06/07. CORE-03 still depends on that acceptance. No deployment or real account changes.
