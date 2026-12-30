# OPS-02 — ticket mutations (partial implementation, IN_PROGRESS)

## Checkpoint 1: TKT-09 bill request

The reviewed OPS-03 QA head `dc840c65ab4195c18ab96017ae72cd183192c1e6` and independently reviewed FIN-01 `277f0a678f5a35d8baf8c620a1f0d30c5bae5cba` are combined in merge parent `37570dc89963a85ef73f30bed0e6d6fad1446f55`. The two documentation conflicts preserve both reviewed outcomes; Cargo.lock merged without a conflict. The Blueprint hash remains unchanged. This is an implementation checkpoint, not a task approval.

- `POST /v1/tickets/{id}/bill-request` is versioned, requires current `ticket.bill_request` capability and existing Owner Origin / native session rules. The command, audit, committed stream and outbox are recorded in the same PostgreSQL transaction. An exact retry returns its original receipt without another version or event. An append continues to clear the bill flag.
- The command does not charge money, modify order units or jobs, or claim physical printing. Optional dispatch belongs to OPS-07 and FIN-05. No changes to immutable financial history.
- OpenAPI and event schema describe the flag and a strict owner/staff-only `ticket.updated` variant. Previously supported round events remain valid and distinct.
- Real PostgreSQL regression is added to `ops01_tickets.rs`: cross-store and Kitchen denial, two competing requests on one version, one committed outbox, exact replay, mismatched same-command rejection, unchanged amount/unit count, append invalidation and replay after the append. It is ignored by normal Cargo tests and must run through the pinned PostgreSQL integration driver before acceptance.

### Local validation (Rust 1.101.0; synthetic-only; 2026-12-30)

- `cargo fmt --all -- --check`: PASS.
- `cargo test --workspace --locked`: PASS, 34 ordinary tests; 13 service-dependent cases ignored (not run). Includes FIN-01 property suite. No actual PostgreSQL test was executed on this fresh local checkout.
- `python3 tests/integration/foundation.py contracts` using locked Python requirements: PASS OpenAPI 3.1, three response examples, event envelope 9 valid and 20 invalid fixtures.
- `git diff --check`: PASS. Hosted strict format/Clippy/build/PostgreSQL/security jobs and independent review remain pending.

### Remaining OPS-02 acceptance work

Merge and split (stable unit IDs and transfer provenance, exact quote/discount/tax preservation, locked versions and checkout/payment denial), cancellation and Owner approval, full void, and all corresponding transaction/concurrency and audience tests. Use the reviewed FIN-01 allocation engine and retain exact per-unit amounts instead of re-rounding at transfer. Do not mark OPS-02 VERIFIED until the full acceptance suite and independent review pass. No release or deployment.

## Checkpoint 2: TKT-08 full void and TKT-09 fixture correction

Initial hosted run [52784711780](https://github.com/tay1862/pos-platform/actions/runs/52784711780) on `bb98b16f0848a845f42544c865687ffd311aa4ca` passed Rust format/lint/test/build, contracts and PostgreSQL smoke, CORE-01/02/03/04, and prior OPS-01/03 assertions. The new bill assertion failed at source line 1459: the prior OPS-03 test had revoked the Kitchen membership epoch, so the old token correctly returned 401 instead of the expected role-denial 403. Corrected the test to activate a fresh authorized Kitchen session after that revocation; retained expected 403 and did not relax the operation's permissions. The new bill case has not yet passed real PostgreSQL; rerun required.

- Added explicit confirmed Owner-only `POST /v1/tickets/{id}/void`, nonblank reason, recent MFA/current scope guard, exact version and idempotent replay. Refuse CHECKOUT, non-OPEN, and any existing committed payment or active/review/committed checkout. Lock production jobs by UUID, batch-cancel only WAITING/PREPARING/READY with immutable history and scoped `production.cancelled` events; SERVED remains operational history. Preserve all original lines and units; mark active units voided; no receipt/tender/ledger mutation. Clear bill flag; atomic ticket audit, stream, outbox and command receipt.
- Added test coverage for Owner vs Staff, Origin, explicit confirmation, version conflicts, stable order units, retained SERVED job, WAITING/PREPARING cancellation and replay; verify no payment rows. These cases require the actual PostgreSQL integration driver.
- Local checkpoint 2 validation: pinned Rust `cargo clippy --workspace --all-targets --locked -- -D warnings` (PASS), `cargo check --workspace --all-targets --locked` (includes test compilation), `cargo fmt --all -- --check`, `git diff --check` and contract validation PASS (OpenAPI three examples; 11 positive, 24 negative event fixtures). Local PostgreSQL is not installed; hosted strict integration/review still pending. No deployment. Merge/split and selected-unit cancellation/approval remain IN_PROGRESS.

## Checkpoint 3: TKT-07 selected cancellation, mixed production/counter approval

Checkpoint 2 backend CI [52785956174](https://github.com/tay1862/pos-platform/actions/runs/52785956174) subsequently passed the real PostgreSQL bill-request and full-void cases. Hosted server-and-contracts, Flutter Linux and security passed; iOS remained queued at the last check.

- Added `POST /v1/tickets/{id}/cancel-units`. Reject invalid/missing selections, stale versions, non-OPEN/checkout or paid tickets, served/cancelled jobs, mismatched scope, and insufficient current authority. Require exact approval for Staff started-unit cancellation. Counter-only selections explicitly carry null job ID/version; mixed approval binds every selected unit and reason. Existing all-routed approval v1 hash bytes remain unchanged; mixed input uses a separate v2 hash domain and presence markers. No approval is consumed unless the entire mutation commits. The ticket remains OPEN (not silently voided or settled), bill flag clears, originals remain immutable, job identity is preserved, cancellation events carry no finance fields to Kitchen.
- Lock ticket then production jobs in UUID order and order units in unit UUID order; recheck job/version/state and current role. Amount-bound permission checks account separately for waiting/counter-only and started units. Repeat exact command only with current authority.
- Contracts: selection schema explicitly requires both job fields, null pair or non-null pair. Ticket `units_cancelled` event has strict owner/staff audience; `production.cancelled` remains redacted. Legacy hash compatibility and missing-vs-null tests added; existing pinned `serde_json` is now a test-only dependency in the application crate (lock only adds that existing workspace dependency, not a new version).

### Actual local validation on isolated PostgreSQL 17.12 and Rust 1.101.0

- `cargo test --workspace --locked`: 35 passed, 13 service-dependent ignored in the ordinary run. Includes backward-compatible and mixed hash regression. The ignored operational and authorization tests were then actually run using the drivers below.
- `cargo fmt --all -- --check`, strict `cargo clippy --workspace --all-targets --locked -- -D warnings`, `git diff --check`: PASS. Contract validation: OpenAPI 3.1 and three response examples; 12 positive/27 negative event fixtures PASS.
- `python3 tests/integration/core03_authorization_postgres.py` on separate fresh loopback PG 17.12, SQLx CLI 0.9.1: all four PostgreSQL authorization/approval tests PASS, including job lock order and authority/version/expiry rechecks.
- `python3 tests/integration/ops01_tickets_postgres.py` on another fresh loopback PG 17.12 (final source): PASS, including original OPS-01/03, 44 distinct outbox hints, TKT-08/09, mixed waiting and started/counter selections with exact approval, replay, no silent close, forced stream failure rolls consumed approval and business changes back, and a concurrent Start versus cancel race commits exactly one transition. No actual money or external DB contacted.
- Hosted CI on this new head and independent review remain pending. Merge/split with stable transfer IDs and conserved exact tax/discount allocations remain IN_PROGRESS, and the full task is not VERIFIED. No deployment.

## Checkpoint 4 — TKT-04/05 complete implementation candidate; REVIEW

- Versioned staff/Owner merge and Owner-only recent-MFA split, same-store current authority, stable unit/job IDs and immutable round/line history, explicit named target, no all-unit split, no checkout/payment mutation; deterministic ticket/job locks. Exact idempotent replay and atomic transfer/provenance/audit/outbox/event rows. Both affected ticket versions and bill flags updated. Station allocation event is scoped and redacted.
- Migration 025 retains per-unit FIN-01 typed quote freezes using the existing immutable adjustment and unit-allocation tables, with unique scoped original freeze. Stored policy/line/discount consistency verified; unknown or inconsistent histories fail closed. New unfrozen units alone are quoted; reviewed FIN-01 pure split/merge functions preserve all prior rounding and amounts. No tax policy changes. FIN-02 must consume conserved allocations. See [ADR](../adr/ops-02-ticket-transfers.md).
- Fresh PostgreSQL 17.12 with SQLx 0.9.1, local locked Rust 1.101.0 integration: **PASS** original CORE/OPS coverage, selected cancellation including rollback, bill and Owner void, split/merge exact one-kip tax and prior fixed discount across later rounds on both source and split target, original round/job IDs and immutable quote rows, duplicate-freeze constraint, incompatible legacy discount rejection, owner-only split and wrong-store merge rejection, forced stream failure rolls back target/allocation/transfer, competing splits exactly one current version. Source/target totals conserve every kip. Final driver log SHA-256 f17c31ae6aa769022d00eb2ebebf4af8d8d2be9a0740207315a3a4ffef35efd2.
- Fresh separate PostgreSQL 17.12 CORE-01 driver: PASS clean/upgrade exactly 69 tables, repeat no-op, migration checksum/rollback, direct-login roles, tenant/store scope, immutable history and synthetic dump/restore (log SHA-256 15421b3b0fd250b0eaf24af714f70c4250a487154b7885147843c021f1255695). Prior checkpoint CORE-03 exact authorization suite passed 4/4; approval source unchanged in this checkpoint.
- Formatter, strict Clippy, git diff --check, OpenAPI 3.1/three example responses and event schema 16 valid /31 invalid fixtures passed. Locked Rust workspace 35 passed, 13 ignored in the ordinary run. The ordinary local Rust workspace tests are supplemented by actual separate PostgreSQL drivers, not substitutes. Hosted final exact-source CI and independent cross-test pending. No production deployment, actual money or physical printing. Gate A remains open; FIN-02 must wait for reviewed OPS-02 and catalog tax-policy alignment.

## Independent software checkpoint accepted — 2026-12-31

Exact source `1cbafa7a26d396830144d43ffb921a6d9416d7a6`: [independent CROSS_TEST_RESULT](https://github.com/tay1862/pos-platform/issues/13#issuecomment-8230213077) approved OPS-02; 35 locked Rust ordinary tests, native PostgreSQL operations 1/1 and 16 positive/31 negative event contracts passed. [Exact hosted CI 52790367227](https://github.com/tay1862/pos-platform/actions/runs/52790367227) 4/4 passed. No production or physical proof; the separate tax alignment gate remains pending independent retest.
