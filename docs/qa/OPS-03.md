# OPS-03 production stations, job transitions and outbox

**VERIFIED on the reviewed backend source** · An independent reviewer approved correction `3c988f189cf5543289b7f8d337c5ca4cbcfcd5a3` on `ops/ops-03` after rerunning both PostgreSQL suites. Initial implementation `ddb8efdaa07fa9f8584c6c985eb5652d2b9a71ef` and the correction had clean checkouts at validation start. The branch is stacked on verified `ops/ops-01` at `9e4c0c57908348881a3388db43a1d577b14af26e` and its CORE-04 baseline. [OPS-01 independent approval](https://github.com/tay1862/pos-platform/pull/15#issuecomment-8212025594) · [Production ADR](../adr/ops-03-production.md)

## Review corrections

- CORE-03 approval and KDS commands now lock shared production rows in job UUID order. Approval details keep their existing canonical unit order. The PostgreSQL lock-order test confirmed that an approval waiting for the first job leaves later job rows available. All four CORE-03 database tests passed.
- Authorized Staff can read the current production job ID and version in ticket detail and use those values to serve a Ready job. The PostgreSQL operations test confirmed this workflow and null job fields for a counter-only unit. The station scope, 44 worker hints and ticket regressions passed again.
- Locked Rust format, Clippy, build and all 16 workspace tests passed on the correction, along with OpenAPI, event contracts, Actionlint, Gitleaks, OSV, and `git diff --check`. The independent reviewer reran the CORE-03 and OPS-01/03 suites on separate disposable PostgreSQL 17.12 clusters. [Correction and independent transcripts](OPS-03-review-validation.txt)
- The corrected local FIN-01 compatibility fixture `0b666bca5e613c5eee96ad239e0ff48a00a486a2` passed all 34 workspace tests and both real PostgreSQL suites. [Correction transcript](OPS-03-review-validation.txt)
- GitHub ran the full server, Flutter Linux and security jobs successfully on initial QA head `57f1d188368987f1b4143b091940cc08b771dfe6`. The first iOS simulator job was cancelled with no runner or steps. [Initial CI](https://github.com/tay1862/pos-platform/actions/runs/52704478071)

## Acceptance evidence

| Blueprint case | Result on disposable PostgreSQL 17.12 |
| --- | --- |
| KDS-01 and TKT-01 | A first round with five units created four station jobs across Kitchen, Bar and Cafe, including two units of the same product. The counter-only unit created zero jobs. An append created one additional job for round two. Exact create and append retries returned their original receipts with five total jobs. |
| KDS-02 and SYN-02 | Two concurrent Start commands for the same selection yielded one commit and one `409 VERSION_CONFLICT`. Reversing selection order on an exact retry replayed the committed result. One stale version rejected the entire Ready batch. The valid batch committed both Ready transitions. |
| KDS-03 server evidence | Authorized Staff served a Ready job. Kitchen serve and other-store Staff writes failed. The worker published 44 distinct scoped PostgreSQL hints from durable committed events while two calls competed. Each outbox row was marked PUBLISHED with one attempt. Device notification and reconnect/replay remain OPS-04 and OPS-06 evidence. |
| KDS-04 and TKT-10 server evidence | Rename changed the label at all three affected stations while retaining job and original round IDs. Jobs stayed visible after the fixture ticket was marked CLOSED. Merge and split belong to OPS-02. End-to-end checkout belongs to FIN-02. |
| KDS-05 and SEC-01/02 | Owner versioned station administration enforced Origin and rejected invalid membership. Kitchen listed only its assigned station and could neither read another station nor touch it in a mixed batch. Membership changes invalidated old sessions and previous command replay required current station authority. The inbox and production events exposed no price, tax, discounts or payment fields. |
| KDS-06 server evidence | Recall required a reason and retained the trimmed Lao reason in immutable production history. Recall, Ready again, and serving kept valid timestamp order. Archive failed with outstanding jobs and succeeded after the station’s final job was served. Approval cancellation, timer display and production analytics remain in OPS-02, OPS-06 and MGT-04. |
| ADR-13 and SYN-02 | A deliberately failed production event write rolled back the ticket, job rows, history, audit, stream and outbox. The same command succeeded after removing the failure. Committed cursors were contiguous, every scoped stream entry had an outbox row, and a worker identity without that store received zero rows. |

## Validation

- Rust `cargo fmt`, locked Clippy with `-D warnings`, locked workspaces tests (16/16), locked build, Actionlint and `git diff --check` passed.
- OpenAPI 3.1 and three health response examples passed. The envelope validator accepted eight positive fixtures and rejected 17 negative fixtures.
- The PostgreSQL 17.12 runners for CORE-01 through CORE-04 and OPS-01/03 passed, including all 12 executable database and Chromium integration tests. These covered migration, restore, scope, current permissions, WebAuthn, catalog, ticket and station behavior.
- The PostgreSQL ticket and production runner executed the OPS-01/03 suite and migration 024 checks. `foundation.py postgres` could not unpack the Docker image because the workspace ran out of Docker storage. A direct loopback PostgreSQL 17.12 run of the built API passed health, database outage and recovery checks with the same `foundation.py` HTTP validator.
- A local compatibility fixture at `b49a6c4914aea83804783475a75c9549950a0590` combined the source with independently approved FIN-01 `277f0a678f5a35d8baf8c620a1f0d30c5bae5cba`. Only the ADR index needed a conflict resolution. All 34 Rust workspace tests (including 7,000 property trials) and the PostgreSQL 17.12 ticket and production suite passed on the combined source. The fixture is local.
- Gitleaks reported zero leaks across the 142 source-ancestry commits. OSV reported no issues in the Rust, Flutter and Python locks with the existing informational Chrono exception. The separate resolved Cargo graph check confirmed there is no active Chrono dependency.

[Raw command output](OPS-03-validation.txt)

## Changed files

- Rust application and API in `server/crates/application/src/tickets*` and `server/crates/api/src/tickets*`. PostgreSQL commands and inbox query in `server/crates/infrastructure/src/authorization/tickets*`. Worker binary and library in `server/crates/worker/`. `server/Cargo.lock` updates workspace dependencies only.
- `contracts/openapi.yaml` and `contracts/events/envelope.v1.schema.json` describe the station APIs, ticket job count, permitted event audience and payload.
- `server/crates/api/tests/ops01_tickets.rs`, `server/crates/api/tests/ops03/production.rs`, `tests/integration/ops01_tickets_postgres.py`, `tests/integration/foundation.py` and `.github/workflows/foundation.yml` exercise the contracts and database operations.
- `docs/adr/ops-03-production.md`, `docs/adr/README.md`, `docs/runbooks/local-development.md`, `docs/backlog.md`, `docs/progress.md` and this QA record capture decisions, tests and progress.

The Blueprint, `AGENTS.md`, migrations and Flutter source match the base commit. The worker is configured per store with an active scoped identity. Existing pre-OPS-03 orders are retained. Any historical job recovery needs a separate operational decision. Device reconnect, production-scale latency, physical hardware and staging remain open. OPS-02 may start with the reviewed OPS-01, FIN-01 and OPS-03 sources. No deployment occurred.
