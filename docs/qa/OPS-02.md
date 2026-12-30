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
