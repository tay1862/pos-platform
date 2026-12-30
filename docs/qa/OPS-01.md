# OPS-01 named tickets, atomic rounds, immutable lines/units, and presets

**Status REVIEW (corrections awaiting independent cross-test).** OPS-01 is stacked on verified CORE-04 at `e2b728cdae43ecbdb0b5a48906a88d3898e2fafd` (`core/core-04`). The Master Blueprint and `AGENTS.md` are unchanged. [Blueprint](../blueprint/POS_Master_Blueprint_v1.0.md) · [OPS-01 ADR](../adr/ops-01-tickets.md) · [Coordination Issue #13](https://github.com/tay1862/pos-platform/issues/13)

## Independent review and corrections

The original handoff `5291c16d4ca6c0eb1e219969fdca2aa2238b7c49` passed its checked-in suite. A new PostgreSQL test coordinated a detail read with an append from a second request. The response mixed version 1 with two rounds, two units and 20,000 LAK after version 2 committed. This violates the ticket read consistency needed for `TKT-02` and `SYN-01`. [PR #15 cross-test](https://github.com/tay1862/pos-platform/pull/15#issuecomment-8208196790)

- The correction commit `a9d0202c9b59c2bea2a1dce59fc70cc759aa2a7e` uses a scoped read-only repeatable-read transaction for ticket detail. The ticket header, active totals, job summary and rounds come from one snapshot. The concurrent append still commits independently. [`authorization.rs`](../../server/crates/infrastructure/src/authorization.rs) · [`tickets.rs`](../../server/crates/api/src/tickets.rs)
- The ticket list now includes `last_changed_at`. It reads the latest retained ticket event and can fall back to the audit or the ticket's opening and closing timestamps. Duplicate active names require distinct short IDs. A conflicting create or rename returns the existing duplicate-name response. [`openapi.yaml`](../../contracts/openapi.yaml) · [`ops01_tickets.rs`](../../server/crates/api/tests/ops01_tickets.rs)

### Correction validation

- On the reviewed correction commit, `cargo fmt --all -- --check`, `cargo clippy --workspace --all-targets --locked -- -D warnings`, `cargo test --workspace --locked` and `cargo build --workspace --locked` passed using `server/Cargo.toml`. The workspace ran 16 unit tests. The five disposable PostgreSQL 17.12 suites ran all 12 database and Chromium tests, including the new ticket regression. The paused reader now returns version 1, one round, one unit and 10,000 LAK while the concurrent append commits version 2.
- The new ticket list timestamp and active short-ID collision checks passed. OpenAPI and event fixtures, Actionlint, active Chrono exclusion, Gitleaks and OSV passed. The Blueprint, migrations, event schema and lockfile retained their prior contents.
- A temporary local integration commit `ed114ec27987772727d7452fb3798b4d57962e88` combines the OPS-01 correction with the exact FIN-01 head `277f0a678f5a35d8baf8c620a1f0d30c5bae5cba`. Contracts, the locked build, all 34 workspace tests including 7,000 property trials, and the PostgreSQL ticket suite passed on the combined source. The integration commit is a QA fixture. The remote FIN-01 branch retains its review head. [Raw validation log](OPS-01-review-validation.txt)

The OPS-03 dependency remains open until an independent reviewer accepts the corrected source. FIN-01 has its own review on PR #16. [Coordination Issue #13](https://github.com/tay1862/pos-platform/issues/13)

## Requirements and test IDs

- Requirements: `R-03`, `R-05`, `R-10`, `R-14`
- Test IDs verified on disposable PostgreSQL 17.12: `TKT-01`, `TKT-02`, `TKT-03`, `SYN-01`, `SYN-02`, `SYN-05`, `ADM-02`, `SEC-01`, `SEC-02`, `REC-01`
- Not in scope / deferred to downstream tasks: `FIN-01` (tax calculation/rounding and discount allocations), `OPS-02` (merge, split, cancel-units, bill-request, full void, approval consumption), `OPS-03` (`pos.production_jobs`, KDS transitions, outbox worker), `OPS-04` (snapshot/replay sync endpoints, WSS notifications, client Drift sync).

## Delivered and demonstrated

| Blueprint behavior | Observed result |
|---|---|
| `TKT-01` atomic create + round 1 | `POST /v1/tickets` returned `201` with `ticket_id`, `#01AB` `short_id`, Lao display name `"ສາລາ 05"` trimmed, round 1, immutable line snapshots, 3 whole units, station routing (`wings` -> Station A, `counter` -> `null`), `audit_events`, `store_event_stream`, `outbox_events` (`store_notifications`), and `processed_commands`. Failed creates (`PRICE_CHANGED`, `ROUTE_CHANGED`, `PRODUCT_UNAVAILABLE`, missing required modifier `BUSINESS_RULE_VIOLATION`) committed zero tickets. |
| Duplicate active name guard | Duplicate active `normalized_name` returned `409 DUPLICATE_TICKET_NAME` with `existing_ticket_id` and `existing_short_id`. Concurrent duplicate-name creates produced exactly one `201` and one `409`. Explicit `allow_duplicate_name: true` succeeded; closed ticket names can be reused freely. |
| `TKT-02` / `SYN-01` concurrent append | Two staff devices appending concurrently from `expected_version: 1` both committed independent rounds (`round_no` 2 and 3), conserved total (`114000` LAK, 6 units), and reset `bill_requested` from `true` to `false`. Stale appends after intervening `ticket.renamed` or `ticket_adjustments` failed (`409 VERSION_CONFLICT`), in `CHECKOUT` failed (`409 TICKET_LOCKED`), and in `CLOSED` failed (`409 VERSION_CONFLICT`). |
| `TKT-03` rename | `POST /v1/tickets/{id}/rename` required exact `expected_version`, preserved `ticket_id` and existing rounds/units, incremented `version`, and emitted `ticket.renamed`. |
| `SYN-02` idempotency and rollback | Exact retries on create, append, rename, and preset create/update replayed identical receipts with zero extra rows or events. Mismatched `Idempotency-Key` returned `400 INVALID_REQUEST`. Reusing `command_id` with changed payload or across stores returned `409 IDEMPOTENCY_CONFLICT` and rolled back the second store cleanly (0 tickets). |
| `ADM-02` / `SYN-05` historical snapshots | Owner updated branch price (`wings` -> `40000`) and tax profile (`700` -> `1000` bps). Subsequent stale round returned `409 PRICE_CHANGED`, while round 1 retained `unit_price_lak = 37000`, `rate_bps = 700`, and `gross_total_lak = 114000`. |
| `SEC-01` / `SEC-02` authorization & audience | `KITCHEN` received `403 PERMISSION_DENIED` on every ticket and preset endpoint. Staff narrowed with `ticket.create = false` received `403`. Cross-store ticket lookup returned `404`. All emitted ticket events carry strictly `{"roles":["OWNER","STAFF"],"capability":"ticket.read_all"}` (zero Kitchen audience). |
| Ticket name presets | Owner-only `POST`/`PATCH` (requires exact `Origin`; duplicate name returns `409 DUPLICATE_TICKET_NAME`), Staff reads active-only (`include_inactive=true` returns `403`), Kitchen denied. |
| Pagination and search | `GET /v1/tickets` supports Lao name substring and `#01AB` hex short-ID suffix search, status filters, and cursor pagination (`after` + `limit=1..100`). |
| `REC-01` migration `202612290024` | Unsafe retained `order_lines.unit_price` (`9007199254740992`) stopped migration `202612290024` without recording the version; clean upgrade from `022` succeeded and defaulted `ticket_name_presets.version = 1`. |

## Changed files and contracts

- Migration: `server/migrations/202612290024_ticket_operations.sql` (version `202612290024` avoids collision with `202612270023` on `core/core-05`)
- Rust backend: `server/crates/application/src/tickets.rs`, `server/crates/application/src/lib.rs`, `server/crates/infrastructure/src/authorization/catalog.rs`, `server/crates/infrastructure/src/authorization/tickets.rs`, `server/crates/infrastructure/src/authorization.rs`, `server/crates/api/src/tickets.rs`, `server/crates/api/src/lib.rs`, `server/crates/api/src/main.rs`
- Contracts & docs: `contracts/openapi.yaml`, `contracts/events/envelope.v1.schema.json`, `contracts/README.md`, `docs/adr/ops-01-tickets.md`, `docs/adr/README.md`, `docs/backlog.md`, `docs/qa/OPS-01.md`, `docs/qa/OPS-01-validation.txt`
- Tests & CI: `server/crates/api/tests/ops01_tickets.rs`, `tests/integration/ops01_tickets_postgres.py`, `tests/integration/foundation.py`, `.github/workflows/foundation.yml`

## Original implementation validation

Full raw stdout/stderr transcript is in [OPS-01-validation.txt](OPS-01-validation.txt).

- `cargo fmt --manifest-path server/Cargo.toml --all -- --check` — PASS
- `cargo clippy --manifest-path server/Cargo.toml --workspace --all-targets --locked -- -D warnings` — PASS
- `cargo test --manifest-path server/Cargo.toml --workspace --locked` — PASS (16/16 unit tests: 4 `pos-api`, 12 `pos-application`; 11 ignored PG/Chromium integration tests executed via runners below)
- `cargo build --manifest-path server/Cargo.toml --workspace --locked` — PASS
- `/tmp/pos-venv/bin/python tests/integration/foundation.py contracts` — PASS (OpenAPI 3.1 + 3 examples; event envelope schema + 5 valid / 12 invalid fixtures)
- `/tmp/pos-venv/bin/python tests/integration/foundation.py postgres` — PASS (PostgreSQL 17.12 live/ready/503/recovery)
- `/tmp/pos-venv/bin/python tests/integration/ops01_tickets_postgres.py` (PostgreSQL 17.12) — PASS (migration 024 bounds + upgrade + `named_tickets_atomic_rounds_concurrency_rename_replay_and_scope` ok in 13.72s)
- `/tmp/pos-venv/bin/python tests/integration/core01_postgres.py` — PASS
- `/tmp/pos-venv/bin/python tests/integration/core02_enrollment_postgres.py --browser` (`POS_TEST_CHROMIUM=/usr/bin/google-chrome`) — PASS (6/6 PG + Chromium tests)
- `/tmp/pos-venv/bin/python tests/integration/core03_authorization_postgres.py` — PASS (last Owner + 3/3 PG tests)
- `/tmp/pos-venv/bin/python tests/integration/core04_catalog_postgres.py` — PASS (migration 022 bounds + 2/2 PG tests)
- `chrono` absence check (`cargo tree ... --locked --all-features --target all`) — PASS
- `/tmp/pos-sec/gitleaks git --redact --no-banner --log-opts=--all .` — PASS (191 commits scanned, no leaks)
- `/tmp/pos-sec/osv-scanner` (`server/Cargo.lock`, 5 Flutter `pubspec.lock`, `tests/integration/requirements.txt`) — PASS (No issues found; `RUSTSEC-2026-0543` filtered per `server/osv-scanner.toml`)
- `git diff --check` — PASS

## Limitations and next eligible tasks

- Implementation commit SHA: `04421c83b96289fb5bbc42342611d0c1b897ec2c` (`ops/ops-01`).
- No Flutter UI changes were made (per Owner's 2026-12-29 Backend-First directive); UI screenshots and physical device/printer tests are not applicable to this Rust-only task and remain tracked under `Gate A` / `OPS-05`.
- Skipped/not-run here: `flutter analyze`/`flutter test`/iOS build (covered by hosted CI on PR).
- Note for integration test runs: `ops01_tickets` queries live `catalog_version`/`routing_version` from `GET /v1/catalog/snapshot` because migration 020's trigger increments revisions during fixture seeding.
- Next eligible parallel Backend-First tasks once Codex cross-tests OPS-01: `FIN-01` and `OPS-03`.
