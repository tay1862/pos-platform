# CORE-01 PostgreSQL foundation

**Status VERIFIED (database foundation).** See the acceptance record below. Base `950fd0b528f6699bacf250fd42e870c3f83dc883`. Review branch target `core/core-01`. The patch manifest binds the proposed files to the base and records their hashes. [Issue #5](https://github.com/tay1862/pos-platform/issues/5) records the authorized development sequence. Gate A remains open and FND-03/FND-04 physical evidence remains NOT_RUN.

## Change scope

- `server/db/bootstrap-core-01.sql` provisions the database-local schemas and least-privilege access groups. FND-01's `pos_health` login retains its original grants and stays separate from migration and product traffic.
- `server/migrations/202612270001_*.sql` through `202612270007_*.sql` implement the 69 Blueprint §11 tables, composite references, queue and history constraints, and row-level policies. Versions 001–006 are ordered by data dependency. Version 007 establishes RLS, table privileges, history protections and workload indexes. No product process should use the migration identity during this rollout.
- `tests/integration/core01_postgres.py` exercises the SQLx migration entry point and real PostgreSQL logins. `.github/workflows/foundation.yml` adds the same test suite to the existing server job using the image digest in the existing Compose file. `docs/backlog.md` records REVIEW.

## SQLx and role setup

Run the SQL entry points on a disposable test cluster. The SQLx CLI is pinned separately from the application's locked Rust workspace; both use SQLx 0.9.1. Store login secrets outside Git.

```sh
cargo install sqlx-cli --version 0.9.1 --locked --no-default-features --features postgres,rustls
psql "$CORE01_ADMIN_DSN" -X --set=ON_ERROR_STOP=1 --single-transaction -f server/db/bootstrap-core-01.sql
DATABASE_URL="$CORE01_MIGRATION_DSN" sqlx migrate run --source server/migrations
```

Provision the migration login's credential separately as the database administrator. It owns the schemas, table definitions and SQLx ledger, and is excluded from product connection pools. Grant `pos_runtime` or `pos_worker` to dedicated server login identities with privilege inheritance and without a SET ROLE grant. The no-login `pos_scope_reader` owns one fixed-search-path predicate and has read access only to tenant, store, membership and assignment facts. Application and worker logins cannot assume that role. Credential and token tables have no ordinary runtime grants.

Within each authenticated server transaction, set `app.tenant_id`, `app.user_id`, `app.membership_id` and, where applicable, `app.store_id` using bound values to `pg_catalog.set_config(key, value, true)`. Use the empty string for a tenant-wide owner transaction. The corrected policy checks an active global user and active membership and matching user identity, tenant and store, and requires an active store assignment for store-scoped operations even for owners. A store-scoped transaction cannot read tenant-only audit rows. Workers use one authenticated member/store at a time. The runtime database login is a trusted server credential. RLS cannot authenticate an end user who obtains that credential and can issue arbitrary SQL or change its session settings. CORE-02 and CORE-03 own authentication and action/station authorization. This patch introduces no public scope setter or product endpoint.

The database enforces scoped identities, row constraints and append-only history. Cross-row business rules such as settlement, tender/refund sums, conservation, last-owner protection, version advancement, and printer lease claim/commit semantics need the later locking transactions. Snapshot checks validate the JSON shape. The relevant subsequent tasks validate domain-level content, redaction and any external secret references. Passkey/MFA/recovery child records depend on CORE-02's approved authentication library.

## Migration and recovery

Apply forward in order. SQLx rejects modified applied migrations and aborts a failed migration transaction. Preserve the existing development volume. Keep a verified dump before upgrades; recover into a separate database and validate the ledger, scoped reads and totals before deciding how to reconnect a test client. A restored database needs the bootstrap reapplied to establish database-specific connection settings, including the migration search path. This process does not drop the original database. Avoid rerunning the development entrypoint's initialization scripts on an existing volume.

## Test evidence

- PASS on PostgreSQL 17.12 and SQLx CLI 0.9.1: clean install, FND-01 retained-data upgrade, DDL parity, repeat no-op, checksum rejection, failed-DDL rollback, direct-login isolation and synthetic dump/restore.
- PASS on Rust 1.101.0: format check, locked workspace Clippy, tests and build. The existing liveness unit test passed. The Rust source and lockfile are unchanged.
- PASS on the existing FND-01 contract validator: OpenAPI, three response examples, and the event envelope's one valid and four invalid fixtures. The built API passed live/ready HTTP checks against the migrated FND-01 database, served liveness during a real database stop, and regained readiness after restart.
- NOT RUN: hosted workflow and Docker Compose variant on this machine. The local API smoke test reused the FND-01 response validator with a native PostgreSQL process. The local disposable cluster used loopback trust for connection authentication. Direct PostgreSQL logins exercised database privileges and RLS.
- Preliminary runs caught a migration function delimiter issue and a restore database missing the migration search path. Both were fixed and the complete suite passed in a fresh cluster.

See the private handoff manifest and logs for the exact tested patch and raw local results. PostgreSQL 17.12 on Linux, SQLx CLI 0.9.1 and Python 3.12.16 were used with synthetic records. The local run used the official PostgreSQL 17.12 Debian package; the release pipeline uses the digest-pinned Alpine image already specified by FND-01.

```sh
# After starting a new disposable test cluster on loopback with an administrator login.
PGHOST=127.0.0.1 PGPORT=55435 PGUSER="$(id -un)" python3 tests/integration/core01_postgres.py
cd server
cargo fmt --all -- --check
cargo clippy --workspace --all-targets --locked -- -D warnings
cargo test --workspace --locked
cargo build --workspace --locked
```

The PostgreSQL suite verifies clean and FND-01 upgrade DDL parity, 69 table names, FORCE RLS, SQLx checksums and rollback, real application and worker role isolation and denied writes, authenticated member/user mismatch, transaction-local reset on the same physical connection, composite foreign keys, uniqueness, immutable history, and synthetic dump/restore. This covers the database portion of SEC-01 and SEC-08 and a synthetic server restore case. Hosted full Foundation, API authorization, production-like load and physical evidence remain separate.

## Independent Dot review and corrected development candidate (2026-12-27)

The Codex patch/archive were checked against both remote modified baseline blobs and all 12 source SHA-256 values plus all four log SHA-256 values. Original patch SHA-256 `0d82782d48cf7b8798c5d0f8753032b54c0c1c4561638e5210592c53f6d844bf`; review archive SHA-256 `d831d0d6d553032943606d4644b8fe5a506a47871583fc9e94c63ee0bce6c2df`. Independent reviewer mapped 69 logical names, 67 FORCE-RLS relations, tenant/store composite references, grants, and audit/history protections. Tenant-shared store metadata is T-scoped as specified; role-specific listing and action checks are CORE-02/03, not claimed here.

The lead and independent reviewer reproduced two findings in separate disposable PostgreSQL 17.12 clusters with the original migration and actual direct application logins:

- A globally DISABLED user with ACTIVE membership unexpectedly retained one visible ticket (expected zero). Fix: the security-definer scope check joins active users, with only `SELECT(id,status)` for the no-login reader, never credential/email access or runtime user-table grants.
- An unattempted PENDING print job could be deleted by runtime, dropping the logical deduplication identity/payload. Fix: retain runtime INSERT/UPDATE but revoke DELETE; add a delete-rejecting immutable intent trigger, even for privileged SQL. Worker claim/update remains supported. Durable lifecycle and fencing remain OPS-07 responsibilities.

The original suite independently passed in a clean PostgreSQL 17.12 cluster; targeted probes actually reproduced both defects. The corrected full suite independently passed after adding positive/negative runtime and worker disabled/re-enabled scope checks, narrow reader grants, runtime/admin print deletion prevention and worker lease update. Both clean install and FND-01 retained-volume upgrade, repeated/no-op migrations, checksum and transaction rollback, scope reset, constraints and dump/restore passed again. No source production migration had been applied, so the unapplied migration 007 is corrected before first accepted migration rather than changing applied checksums.

- Corrected migration 007 SHA-256 `b01ea248e6198a7e25d76938d025494fee310ea025cb1e667f8273b46ebee21c`.
- Corrected regression suite SHA-256 `5a941b77a6c6ea913450063d6231c42cb2fe04086f1882aea764fbeed7120a79`.
- Original and corrected four-group suite stdout SHA-256 `15421b3b0fd250b0eaf24af714f70c4250a487154b7885147843c021f1255695`; original targeted failing probes SHA-256 `dcd07c99eb8ddd7a2b06bf1c2527d73750c3b5cb89851c4b2f0b2cffadc91692`.

The combined development candidate builds on exact FND-03/04 software integration `88f552cb65dd48c9474059239b7066ee2f88bb2a` (PR #6); only the overlapping foundation workflow and backlog were combined, retaining both local/printing lock scans and all original strict jobs. The raster job uses existing path filters without a branch-name restriction. This candidate's hosted CI is still NOT_RUN at the time of this record; require actual final exact commit CI before CORE-01 is VERIFIED. FND-03/04 remain REVIEW, Gate A OPEN, physical NOT_RUN. No deployment or release approval.

Carry forward these specifically documented later-task transaction invariants: CORE-02/03 owner recovery/session revocation, scoped auth/role and station checks; OPS-01 stable unit identity and no committed ticket hard-delete; OPS-03 outbox identity/committed cursor and OPS-07 lease transitions; FIN-02/03 receipt-series type/cross-row numbering and exact ledger invariants. None is claimed tested by CORE-01.

## Acceptance on the combined development branch

Reviewed source commit `b0b9ec0c64e5b91ee79cefe0f3d6fe9c2eb07749` in the GitHub draft [PR #8](https://github.com/tay1862/pos-platform/pull/8). The PR merge ref and the source head both resolve to tree `e0952f9d4cc6955ed0fa17b0c90e4d795681fe18`. The earlier independent source review, the corrected regressions, and the completed hosted results below satisfy CORE-01's database acceptance evidence.

| Check | Observed result |
|---|---|
| Foundation CI on the exact source | Four successful jobs. Rust format, Clippy, unit test and build, contract checks, PostgreSQL smoke test, Android and web builds, Xcode 26.3 unsigned iOS simulator build, and security scans. [Run 52110509031](https://github.com/tay1862/pos-platform/actions/runs/52110509031) |
| CORE-01 migrations and isolation in the server job | PostgreSQL 17.12 with SQLx CLI 0.9.1. The actual command was `python tests/integration/core01_postgres.py`. All four groups passed: 69-table clean and FND-01 retained-data upgrade with repeat no-op and health recovery, modified checksum rejection and failed migration rollback, direct-login role/transaction scope and composite/history constraints, synthetic dump/restore and SQLx ledger. [Job log](https://github.com/tay1862/pos-platform/actions/runs/52110509031/job/161132179573) |
| Foundation software on the same commit | SQLite and native Drift tests and generated-output check passed. Five offline raster tests passed. The branch-specific device artifact job was skipped. [Local store](https://github.com/tay1862/pos-platform/actions/runs/52110508970) · [Raster](https://github.com/tay1862/pos-platform/actions/runs/52110508943) · [Skipped device job](https://github.com/tay1862/pos-platform/actions/runs/52110508944) |
| Local audit of reviewed source | `git diff --check origin/foundation/integration-review..HEAD`, `actionlint`, `python tests/integration/foundation.py contracts`, and `python3 tests/integration/fnd03_sqlite_schema.py` passed. The last command passed 10/10 cases. |
| Local clean PostgreSQL rerun | Fresh PostgreSQL 17.12 with SCRAM host logins and SQLx 0.9.1. All four migration and isolation groups passed again. The API returned HTTP 200 on both probes against the migrated FND-01 database. Rust format, locked lint, tests and build also passed. [Console evidence](CORE-01-validation.txt) |

CORE-01 is VERIFIED in the development branch for schema, persistence and database isolation. The acceptance does not cover API identity and authorization, physical device or printer gates, production data or deployment. FND-03 and FND-04 stay in REVIEW and actual physical checks remain pending. CORE-02 has a verified CORE-01 dependency under the [owner’s existing development-sequencing decision](https://github.com/tay1862/pos-platform/issues/5#issuecomment-8120108241).
