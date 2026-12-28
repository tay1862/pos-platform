# CORE-02 identity and device sessions

**Status VERIFIED for the CORE-02 development gate.** The owner-authorized independent reviewer approved source `ce4756dc3413d707df3e8cf50333a8ebb5f6c544`. It builds on [verified CORE-01](CORE-01.md) at `9bdc2c9533f67a49531242e3365da09584495445`. Gate A stays open for physical testing under the [owner’s sequencing decision](https://github.com/tay1862/pos-platform/issues/5#issuecomment-8120108241).

## Owner email enrollment checkpoint

- `POST /v1/auth/register` accepts a single normalized account email and sends a 15-minute one-time proof using the configured authenticated STARTTLS relay. The response is the same for an existing address. The original mailbox spelling is preserved for delivery and stored with the verified record for later recovery.
- `POST /v1/auth/verify-email` consumes the proof and creates the owner identity and Argon2id password verifier in one PostgreSQL transaction. It cannot overwrite an existing credential. Rate limits are stored per trusted network peer and address. No session is issued at this stage.
- The migration uses a dedicated least-privilege enrollment role with insert-only access to global user and password-verifier records. The role cannot read credentials or product records. Random proofs are delivered to the email adapter and stored only as SHA-256 digests. The API errors and response bodies contain request IDs and no proof or password.
- The implementation uses RustCrypto Argon2 0.6.0 with distinct random salts and standard defaults, OS-backed randomness, and Lettre with Rustls for SMTP. No external identity service is added. A small worker bound limits concurrent password hashing.

### Development setup

Run `server/db/bootstrap-core-01.sql` followed by `server/db/bootstrap-owner-enrollment.sql` as the database administrator before running the latest SQLx migrations. Provision a dedicated login inheriting `pos_owner_enrollment`. Leave its credentials out of Git and separate from the probe, migration, runtime and worker logins.

The two routes are enabled when `POS_OWNER_ENROLLMENT_DATABASE_URL` and the authenticated `POS_ENROLLMENT_SMTP_RELAY`, `POS_ENROLLMENT_SMTP_FROM`, `POS_ENROLLMENT_SMTP_USERNAME` and `POS_ENROLLMENT_SMTP_PASSWORD` settings are supplied. Without the enrollment DB setting the API continues to serve its Foundation probes. Direct connections use the TCP peer for the network limit. Configure the proxy boundary below if Caddy forwards inbound traffic. Use a verified sender and test delivery before staging. Establish expiry cleanup before live traffic.

## Native device authentication checkpoint

- `POST /v1/auth/activate` binds a one-time code to its existing Staff or Kitchen membership and store, enrolls or verifies the individual's Argon2id PIN, and issues a scoped native device session. Code, enabled scope, PIN failures and insertion of the device/session are checked on PostgreSQL. The request cannot choose a role or store. Activation requires an existing membership, store assignment and Owner-issued code.
- `POST /v1/auth/pin/verify` verifies the current device's PIN and shares its persistent five-failure lock with activation. It also permits up to 20 verification attempts per authenticated device in five minutes and applies the native peer budget of 60 auth requests in 15 minutes. The device budget survives access-token rotation and IP changes. Before a device is activated, the server applies the peer budget and the membership lock. Common PINs are rejected. A configured secret pepper protects PIN verifiers. The API caps expensive hash work.
- `POST /v1/auth/refresh` rotates opaque credentials under a per-device transaction lock. An old refresh replay revokes the family. Rotating invalidates the previous access token and preserves the original 30-day absolute expiry. Current access is at most 15 minutes. Tokens are stored as hashes.
- `GET /v1/me` returns only identity and scope, with the current permission epoch. `POST /v1/auth/logout` revokes the session family. Already-revoked devices are denied on their next online request. Activation, logout and refresh reuse are audited without PINs or tokens.
- The dedicated `pos_device_auth` role accesses identity and credential facts needed for this flow while remaining unable to read Owner credentials or POS tickets. These are native bearer routes. The server refuses requests carrying a browser Origin on these routes.

Apply `server/db/bootstrap-device-auth.sql` as the provisioning administrator before migration 009 and apply all current migrations through 015 before running the auth service. Set `POS_DEVICE_AUTH_DATABASE_URL` and `POS_DEVICE_PIN_PEPPER` to the scoped login and a 32-byte random pepper encoded with unpadded base64url. Provision the pepper out of band. The employee chooses the PIN through the native activation route. Employee membership provisioning remains in MGT-03.

## Owner passkey and browser session checkpoint

- `POST /v1/auth/login` verifies the password for a verified email, applies persistent email and peer limits, and returns a short-lived ceremony handle. First-passkey registration requires a code sent to the verified mailbox. Password verification and passkey registration alone issue no session.
- `POST /v1/auth/mfa/enroll/start` consumes the setup code. `/v1/auth/mfa/enroll/complete` verifies WebAuthn registration with user verification and records the first passkey. Registration is restricted to accounts that have no passkey.
- `POST /v1/auth/mfa/verify` verifies an assertion for the pinned HTTPS origin and RP ID. One-shot handle consumption and account locking prevent repeated session issuance. The browser receives `Secure`, `HttpOnly`, `SameSite=Strict` host cookies for a 15-minute access credential and an absolute 30-day session family. Tokens are stored as digests and omitted from response JSON. The browser starts without store scope. `/v1/auth/refresh` rotates both cookies, rejects the previous access token and revokes the family on refresh reuse. `/v1/auth/logout` revokes the family and clears both cookies. Browser mutations require the exact Origin. Native bearer behavior is preserved.
- `POST /v1/auth/select-store` accepts the requested tenant and store only when the current user has an active Owner membership assigned to that active store. `GET /v1/me` rechecks scope and reports the current permission epoch. Removing access to a selected store returns the session to unscoped identity.
- Provision `server/db/bootstrap-owner-auth.sql` before CORE-02 migrations 010–014. Configure `POS_OWNER_AUTH_DATABASE_URL` with its dedicated login, `POS_OWNER_HTTPS_ORIGIN` with the exact HTTPS origin, and the authenticated SMTP settings above. This role can read Owner password verifiers required for sign-in. This login has no direct password-update grant, ticket access, or update grant on Owner audit events. Credential replacement uses the recovery function gated on a current attempt. Configure expiry cleanup and the trusted edge before enabling live traffic. [Authentication decision](../adr/core-02-owner-auth.md)

## Owner device management checkpoint

- `POST /v1/activation-codes` creates an expiring proof for an active Staff or Kitchen membership with a verified assignment in the selected store. `GET /v1/devices` returns that store's devices in bounded pages. `POST /v1/devices/{id}/revoke` marks the device and its sessions revoked in one PostgreSQL transaction. The device's next online access and refresh fail.
- Issuance and revocation require same-origin cookie auth and a passkey-verified sign-in in the last five minutes. Browser refresh preserves the last strong-auth time. Migration 012 checks the owner session and active membership in transaction-local RLS policies for device management. The Owner auth role can read the employee credential version. PIN verifiers stay in the native auth role.
- Real PostgreSQL tests used an Owner-issued proof to activate a native synthetic device. They verified cross-store denial, browser origin checks, scope-limited listing, code reuse denial, stale MFA denial before and after refresh, repeat device revocation, audit append and native access and refresh denial on revocation. [Console evidence](CORE-02-validation.txt)

## Owner recovery checkpoint

- An Owner with a fresh passkey-authenticated browser session can generate or rotate a high-entropy offline recovery code. `/v1/auth/recovery/start` requires it before sending the separate verification code to the already-verified mailbox. The response has the same shape for an unknown account or invalid code.
- The email proof opens a five-minute challenge for a different passkey. A PostgreSQL transaction checks the live recovery attempt, rotates password, passkey and recovery code, and revokes existing web sessions. The existing user, Owner memberships and business history remain intact. The replacement credential needs a new sign-in.
- The real PostgreSQL test verified both separate proofs, the same public acknowledgment on ineligible requests, expired mailbox and registration attempts, rate limits, replay and concurrency rejection, cookie clearing, old password and refresh rejection, new passkey login, preserved memberships and one recovery audit record. The mailbox and authenticator used synthetic test adapters. [Recovery runbook](../runbooks/owner-recovery.md) · [Console evidence](CORE-02-validation.txt)

## Employee PIN enrollment and recovery

- `POST /v1/auth/activate` enrolls the employee's first PIN in the transaction that consumes the Owner-issued activation code. Subsequent activations verify the existing PIN. Staff and Kitchen can activate with an assigned membership and without a manually provisioned verifier.
- `POST /v1/auth/pin/reset` requires a recent Owner passkey sign-in and current authority in every active store assigned to the employee. Reset advances the PIN credential version, clears the lockout, and invalidates older activation codes and device sessions. The next activation with a fresh code lets the employee choose the replacement PIN. A matching replay returns the original result after checking current authority over the employee. A command ID reused for a different authorized employee is rejected.
- Migration 014 preserves existing version-one verifiers and grants. The upgrade test seeds rows before applying migration 014 and confirms the verifier, unused activation code and active session survive. RLS and the credential transition trigger preserve actor scope and prevent native overwrite of an enrolled verifier or Owner rollback of the credential version. [Runbook](../runbooks/owner-recovery.md)
- The final route tests used real PostgreSQL for Staff and Kitchen enrollment, attempt lockout, cross-store denial, idempotent Owner reset, stale activation and session rejection, re-enrollment and device revocation. An earlier upgrade rehearsal populated the database used for email-enrollment assertions that require zero users at the start. The upgrade fixture now runs in its own database. [Console evidence](CORE-02-validation.txt)

## Single-hop Caddy boundary

The API trusts `X-POS-Client-IP` only when the TCP peer exactly matches `POS_AUTH_TRUSTED_PROXY_IP`. Without that setting, all auth network limits use the TCP peer. For a known edge, rate-limited auth routes reject missing, malformed or repeated client-address headers and keep the response in the API error envelope.

Set `POS_AUTH_TRUSTED_PROXY_IP` to Caddy's address as seen from the API. Keep the API listener private to that edge. When Caddy terminates the client connection directly, overwrite the inbound header using the socket address.

```caddyfile
reverse_proxy 127.0.0.1:3001 {
    header_up X-POS-Client-IP {http.request.remote.host}
}
```

The loopback backend is an example for services on one host. Verify the actual private address, client-address forwarding and edge limits in staging. The API does not use client-supplied `X-Forwarded-For` to determine the limiter key. [Authentication decision](../adr/core-02-owner-auth.md)

## Actual validation

- `cargo fmt --manifest-path server/Cargo.toml --all -- --check`, locked workspace Clippy, tests and build passed. The unit suite tested mailbox validation, proof format and existing liveness behavior.
- `python3 tests/integration/core02_enrollment_postgres.py` passed the real PostgreSQL 17.12 route suite with SQLx CLI 0.9.1 and SCRAM host authentication. The combined suite separately ran the native activation/PIN/rotation/revocation tests using the dedicated database login. The suite ran from a clean schema and a retained FND-01 database. It checked concurrent proof use, expiry, duplicate-account protection, distinct privileges, actual Argon2id verification, address and peer rate limits, and absence of sessions. The mail was captured in-process for the test. Hosted CI is configured to run the same suite on a separate disposable database.
- The native tests covered expired and concurrent one-time activation, PIN lockout and unlock-time behavior, direct login grants, native PIN re-verification, store and role scope, old-access rejection, same-family expiry, replay-triggered revocation, logout, and rejection of a revoked device. CORE-01's seven-migration acceptance suite was rerun independently. [Console evidence](CORE-02-validation.txt)
- The WebAuthn test used Kanidm’s software authenticator and a synthetic HTTPS origin. It verified missing and mismatched Origin, an assertion signed for a sibling origin, first-passkey enrollment, concurrent use of enrollment and sign-in handles, expiration, authenticated cookie flags, owner identity before scope selection, cross-origin logout rejection, revocation and an append-only audit stream. The test ran against the scoped PostgreSQL login. [Console evidence](CORE-02-validation.txt)
- Web session tests also passed for cross-tenant and Staff scope denial, current permission epoch, inactive-store downscoping, cookie CSRF, refresh after access expiry, preserved absolute expiry, concurrent refresh reuse and family revocation. [Console evidence](CORE-02-validation.txt)
- `python3 tests/integration/core02_enrollment_postgres.py --browser` passed on Chromium 156.0.8078.79 and Node 24.22.3 with real PostgreSQL. It used a loopback HTTPS proxy, an isolated virtual platform authenticator and captured synthetic mail. Chromium enrolled a passkey, signed an assertion, accepted and rotated Secure HttpOnly Strict cookies, rejected logout from a sibling HTTPS origin, and cleared its cookies on same-origin logout. PostgreSQL recorded separate peer buckets for two client addresses behind one trusted proxy. The browser path can be rerun with `chromium`, Node 24 and OpenSSL available. `POS_TEST_CHROMIUM` selects a different Chromium executable. [Console evidence](CORE-02-validation.txt)
- OpenAPI 3.1, event validation and `actionlint` passed. The unmodified Blueprint hash is recorded in the progress report. [Progress](../progress.md)
- OSV reports one informational maintenance advisory for the optional Chrono lockfile entry. The resolved graph over all workspace targets and features includes no Chrono build or test dependency. The temporary advisory triage applies only to that advisory through January 31, 2027. CI rejects any activated Chrono dependency and continues testing the remaining lockfiles. [RustSec advisory](https://rustsec.org/advisories/RUSTSEC-2026-0543.html)

## Independent review and corrections

The independent reviewer requested changes on `e9055b38846c6f3607bdf5dd28c100960fc22e66` under the CORE-02 checklist. The baseline had no independent device PIN budget, startup checks missed mixed enrollment roles and certain column grants, and PIN reset replays returned the stored result before rechecking employee scope. [Review criteria](https://github.com/tay1862/pos-platform/issues/7)

- Migration 015 adds a persistent PIN budget keyed to the server-verified device. PostgreSQL tests checked two devices on the same membership, a rotated token, a change of peer, each retry limit, and expiry of the device budget. The upgrade retained the previous device, session, PIN verifier and activation proof.
- All three auth adapters check separation at startup. A real PostgreSQL test verified that a mixed-role login and login roles with direct grants on sensitive columns can connect to PostgreSQL and are rejected by the auth adapters. Standard provisioned logins still passed their route suites.
- The reset endpoint checks current employee scope before handling a command. PostgreSQL tests verified authorized replay, command-ID conflict for a different authorized employee, and denial of the original replay after the Owner lost access to one of the employee's active stores. The same test verified exactly one audit record and that the replacement device session remained valid.
- Rust formatting, locked Clippy, tests and build, PostgreSQL 17.12 with SQLx 0.9.1, Chromium/WebAuthn, OpenAPI, events and action lint passed on the corrective source. [Console evidence](CORE-02-validation.txt)
- The follow-up independent review approved `ce4756dc3413d707df3e8cf50333a8ebb5f6c544` after inspecting the migration, scope checks, code and actual local evidence. The reviewer independently reran contract, event and workflow validation and verified the Blueprint hash.
- Foundation CI passed all four jobs on the reviewed revision. The GitHub test merge tree was identical to the reviewed source tree. Local checks on that commit also passed the real Caddy 2.11.9 startup and proxy smoke and the CORE-01 migration, isolation, rollback and restore regressions. [Foundation CI](https://github.com/tay1862/pos-platform/actions/runs/52210881555) · [Reviewed changes](https://github.com/tay1862/pos-platform/commit/ce4756dc3413d707df3e8cf50333a8ebb5f6c544) · [Console evidence](CORE-02-validation.txt)

## Staging and downstream evidence

- Mail in the route suite was captured in-process. Real relay delivery, actual HTTPS edge configuration, platform authenticator checks on the approved origin, and the live credential-incident drill remain pending for staging and field acceptance. [Recovery runbook](../runbooks/owner-recovery.md)
- Exact operation-bound approvals, last-owner membership protection, WSS disconnection, cache quarantine and native secure storage have their own downstream acceptance tests. No production deploy or real account changes occurred.
