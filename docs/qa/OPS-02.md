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
