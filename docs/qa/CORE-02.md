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

## Native device authentication checkpoint

- `POST /v1/auth/activate` binds a one-time code to its existing Staff or Kitchen membership and store, checks the individual's Argon2id PIN verifier, and issues a scoped native device session. Code, enabled scope, PIN failures and insertion of the device/session are checked on PostgreSQL. The request cannot choose a role or store. An already-provisioned membership, PIN verifier and activation code are required.
- `POST /v1/auth/pin/verify` verifies the current device's PIN and shares its persistent five-attempt lock with activation. Common PINs are rejected. A configured secret pepper protects PIN verifiers. The API caps expensive hash work and limits attempts by the observed peer.
- `POST /v1/auth/refresh` rotates opaque credentials under a per-device transaction lock. An old refresh replay revokes the family. Rotating invalidates the previous access token and preserves the original 30-day absolute expiry. Current access is at most 15 minutes. Tokens are stored as hashes.
- `GET /v1/me` returns only identity and scope, with the current permission epoch. `POST /v1/auth/logout` revokes the session family. Already-revoked devices are denied on their next online request. Activation, logout and refresh reuse are audited without PINs or tokens.
- The dedicated `pos_device_auth` role accesses identity and credential facts needed for this flow while remaining unable to read Owner credentials or POS tickets. These are native bearer routes. The server refuses requests carrying a browser Origin on these routes.

Apply `server/db/bootstrap-device-auth.sql` as the provisioning administrator before migration 009 and keep the login separate from other runtime identities. Set `POS_DEVICE_AUTH_DATABASE_URL` and `POS_DEVICE_PIN_PEPPER` to the scoped login and a 32-byte random pepper encoded with unpadded base64url. Provision the pepper out of band. Test fixtures seed a membership, a peppered verifier and expiring activation codes. The authenticated employee-management flow that will issue codes and remotely revoke devices is still pending.

## Actual validation

- `cargo fmt --manifest-path server/Cargo.toml --all -- --check`, locked workspace Clippy, tests and build passed. The unit suite tested mailbox validation, proof format and existing liveness behavior.
- `python3 tests/integration/core02_enrollment_postgres.py` passed the real PostgreSQL 17.12 route suite with SQLx CLI 0.9.1 and SCRAM host authentication. The combined suite separately ran the native activation/PIN/rotation/revocation tests using the dedicated database login. The suite ran from a clean schema and a retained FND-01 database. It checked concurrent proof use, expiry, duplicate-account protection, distinct privileges, actual Argon2id verification, address and peer rate limits, and absence of sessions. The mail was captured in-process for the test. Hosted CI is configured to run the same suite on a separate disposable database.
- The native tests covered expired and concurrent one-time activation, PIN lockout and unlock-time behavior, direct login grants, native PIN re-verification, store and role scope, old-access rejection, same-family expiry, replay-triggered revocation, logout, and rejection of a revoked device. CORE-01's seven-migration acceptance suite was rerun independently. [Console evidence](CORE-02-validation.txt)
- `python tests/integration/foundation.py contracts` and `actionlint` passed. The blueprint is unchanged.

## Acceptance remaining

The checkpoint covers part of Blueprint §§5.2 and 12.1 and SEC-03/06/07. Owner login, MFA/passkey enrollment and recovery, authenticated activation-code issuance and remote device revocation commands, store selection, browser cookies/CSRF, and integration with approved real email delivery remain required before CORE-02 can be VERIFIED. Native mobile secure storage and offline grant handling are tested under later tasks. CORE-03 still depends on that acceptance. No deployment or real account changes.
