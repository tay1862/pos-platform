# Backend-First Execution, Multi-Frontend Compatibility, and Google Cloud Hosting

**Date:** 2026-12-29 · **Status:** Owner-approved direction (`tay1862`) · **Related:** [Master Blueprint §§2, 5.2, 12, 13, 14, 16](../blueprint/POS_Master_Blueprint_v1.0.md) · [CORE-02 Owner auth ADR](core-02-owner-auth.md) · [Coordination Issue #13](https://github.com/tay1862/pos-platform/issues/13)

## Context and Owner Decisions

On 2026-12-29, the Product Owner (`tay1862`) approved three binding execution and infrastructure decisions for the next development phase while preserving all Master Blueprint domain, role (`OWNER`, `STAFF`, `KITCHEN`), integer-LAK, RLS, audit, and idempotency invariants:

1. **Backend-First Execution Plan:** Pause new Flutter UI feature tasks temporarily while maintaining existing repository CI builds. Antigravity and Codex complete and independently cross-test 100% of the Rust/Axum + PostgreSQL backend, OpenAPI 3.1 contracts, and event schemas in GitHub first (`OPS-01` -> `FIN-01` || `OPS-03` -> `OPS-02` || `OPS-04` backend -> `FIN-02` -> `FIN-03` -> `OPS-07`/`FIN-05` backend -> `MGT-01..04` backend -> `QA-02`/`QA-04` hardening and deploy).
2. **Google Cloud Target (Option 2A):** Target managed Google Cloud Run (`pos-api` and `pos-worker`), Cloud SQL for PostgreSQL 17, Cloud Storage, and Secret Manager. Primary candidate region is `asia-southeast1` (Singapore); actual RTT and p95 latency from Lao ISP/mobile networks remain a staging measurement gate per Blueprint §13.1.
3. **One-Step Backend Deployment (Option 3B):** Complete and cross-test all backend modules in GitHub before deploying the backend stack to Google Cloud in one controlled pass. No Cloud Run or Cloud SQL resources are provisioned before that readiness check and explicit cost/API/IAM confirmation.

## Approved Technical Enhancements (4 Points)

### 1. Multi-Origin Web Allowlist & Owner Bearer/Device Sessions

- **Reconciles:** [CORE-02 Owner authentication](core-02-owner-auth.md) single-origin (`POS_OWNER_HTTPS_ORIGIN`) browser restriction and device-only Bearer auth for non-Owner roles.
- **Design:**
  - Add an explicit `POS_ALLOWED_WEB_ORIGINS` allowlist for CORS responses and exact-match CSRF `Origin` validation on cookie-backed mutations (never wildcard `*` with credentials).
  - Add Owner native/Bearer device session support alongside `__Host-pos-owner` / `__Host-pos-owner-refresh` browser cookies so Flutter mobile, desktop, and future web/native frontends can consume the same `/v1` API cleanly.
  - Preserve server-derived store/tenant scope, step-up MFA requirements for sensitive Owner operations, and the strict three-role model (`OWNER`, `STAFF`, `KITCHEN`).
- **Owning tasks:** `MGT-03` / `QA-02` auth hardening (with explicit ADR/contract update before implementation).

### 2. Cloud Run / Google Cloud Load Balancer Trusted Proxy Client IP

- **Reconciles:** Direct single-proxy `POS_AUTH_TRUSTED_PROXY_IP` (`x-pos-client-ip`) mode in `server/crates/api/src/auth_peer.rs` (`AuthClientIp`).
- **Design:**
  - Keep existing `POS_AUTH_TRUSTED_PROXY_IP` exact-peer mode intact for Caddy/VPS deployments.
  - Add an opt-in Cloud Run / GCLB mode that resolves the client address from the rightmost trusted hop of `X-Forwarded-For`, failing closed (`400 INVALID_REQUEST`) on missing, ambiguous, unspecified, or malformed headers so authentication and PIN rate limits remain isolated per real client.
- **Owning tasks:** `QA-04` / `QA-02` edge hardening.

### 3. Cloud SQL PostgreSQL 17 Role Bootstrap & Unix Socket Support

- **Reconciles:** `server/db/bootstrap-*.sql` local provisioning assumptions where PostgreSQL `postgres` superuser runs bootstrap.
- **Design:**
  - Update `server/db/bootstrap-core-01.sql` and auth bootstrap scripts so Cloud SQL PostgreSQL 17's `cloudsqlsuperuser` (non-`SUPERUSER`, `CREATEROLE`) can provision `pos_migrator`, `pos_runtime`, `pos_worker`, `pos_scope_reader`, and auth roles without failing `pg_auth_members` checks while strictly preserving `NOSUPERUSER`, `NOBYPASSRLS`, non-overlapping role separation, and `FORCE ROW LEVEL SECURITY`.
  - Ensure SQLx/PostgreSQL connection startup supports Cloud SQL Auth Proxy Unix sockets (`/cloudsql/<INSTANCE_CONNECTION_NAME>`) as well as TLS TCP DSNs, keeping database passwords and peppers exclusively in Secret Manager.
- **Owning tasks:** `QA-04` (verified first on disposable PostgreSQL 17.12 and then on staging Cloud SQL PostgreSQL 17).

### 4. Separate `pos-api` / `pos-worker` Containers & Cloud Storage Signed URLs

- **Reconciles:** Single-VPS Docker Compose sketch in Blueprint §13.1 for Cloud Run execution.
- **Design:**
  - Provide multi-stage minimal Rust container images under `deploy/docker/`. `pos-api` binds to `$PORT` (falling back to `POS_BIND_ADDR`, default `127.0.0.1:3001`) for Cloud Run HTTP/WSS serving.
  - Deploy `pos-worker` as a dedicated service/worker process for transactional outbox delivery, WSS notification fan-out, and rebuildable report projections (`OPS-04`, `MGT-04`), enforcing `pos_worker` RLS scope per transaction.
  - Use private Google Cloud Storage buckets with short-lived server-generated signed URLs for product thumbnails and CSV/XLSX import/export objects (`MGT-01`, `MGT-02`), never exposing raw bucket credentials or public object listings to frontends.
- **Owning tasks:** `OPS-04`, `MGT-01`, `MGT-02`, `MGT-04`, `QA-04`.

## Sequencing, Staging Verification, and Production Gates

- **Pre-Checkout Catalog/Finance Tax Alignment (`before FIN-02`):** Align catalog `TaxInput` authoring validation (`rate_bps` in `0..=10_000` and approved `rounding_policy` identifiers) and audit retained database tax snapshots before opening `FIN-02` checkout so catalog authoring and `pos-domain` financial calculations share identical rules (`OPS-01` + `FIN-01` + `OPS-03` -> `OPS-02` -> catalog tax alignment -> `FIN-02` -> `FIN-03`).
- **Google Cloud Staging Gate (Synthetic Data Only):** Once backend modules are complete and cross-tested in GitHub and the Owner explicitly confirms GCP project/cost/API/IAM provisioning, deploy the backend to Google Cloud staging first, connect frontends to `/v1`, and verify with synthetic data only (zero real money):
  1. Encrypted backup and isolated restore rehearsal (`REC-02`, measured RPO/RTO).
  2. Idempotent command retries and reconnect recovery with zero duplicate payments (`SYN-02`, `FIN-05`, `FIN-06`).
  3. Order API server latency **`p95 <= 200 ms`** under the Blueprint §13.2 workload, plus measured Lao ISP/mobile RTT.
- **Production Release Gate (`REL-01`):** Production deployment remains strictly gated on the three-day synthetic restaurant pilot (`QA-05`), verified Lao tax and legal receipt compliance, physical Android/iPhone and printer acceptance evidence (`Gate A`, `FND-03`, `FND-04`, `QA-03`), and explicit Owner sign-off.
- **Scope Boundary:** Existing Blueprint rules (`AGENTS.md`), API envelope shapes, integer-LAK bounds, three roles, and named tickets remain unchanged. Future public/customer QR ordering is **not** part of V1 and would require a separate ADR and isolated guest endpoint contract before any work begins.
