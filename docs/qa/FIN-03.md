# FIN-03 full refund and shift reconciliation

Base commit `22add1f9b07b4eebb847753c0a20dee4bac8a4d3` and tree `a6918cb9608a73f64763a8a840042a1e108f9219`. Applies to the backend subset of Blueprint §§5.1, 9.2, 11, 12.1 and 15.1, including FIN-07, FIN-08 and FIN-10. FIN-02 passed the independent backend gate on that exact source. [Dependency acceptance](https://github.com/tay1862/pos-platform/issues/13#issuecomment-8237813640)

## Refund workflow

- A recently reauthenticated Owner prepares a full return against the original immutable receipt and a current, open register shift. The server derives the exact tender split from the accepted FIN-01 money types and original applied amounts. The operator cannot choose a refund amount. The initial prepare establishes one durable hold before any physical action. Exact prepare replay, recovery by receipt, and recovery by refund ID all return `start_return_allowed=false`.
- An ambiguous return is explicitly moved to REVIEW. A recent Owner must supply reconciliation evidence before recording a confirmed full return or explicitly attest that no funds were returned before cancelling. Pending and review requests block shift close. A second refund or another active preparation against the same receipt is rejected.
- Commit checks the exact original cash and transfer portions, including one manually confirmed outbound reference per original transfer tender. One transaction appends immutable refund, tenders, refund receipt, applicable negative cash movement, audit, store event and print intent. The refund does not change the original sale or production jobs. Transfer-only and zero-total reversals create no cash movement.
- Migration 047 adds scoped operational return requests while retaining the existing immutable refund tables. New reversals are checked at database commit for the full original amount, exact original tender identities and amounts, the refund receipt, and cash reconciliation. It also protects finalized shift history. No existing rows are backfilled. The database lazily provisions a separate refund document series for each register. This is internal numbering and carries no legal compliance assertion.

## Shift workflow

- Owner or currently granted Staff can open, post signed cash movements and submit a count and close. Native Staff must use the bound device register. The cash-grant cap applies to the absolute movement, and separate adjustments require a recent Owner. Versions stale after ledger writes and are checked under the shift lock.
- Close locks the same shift as sale and refund writers. It refuses unresolved checkout and refund records, and then reconciles opening cash, applied cash sales, movements, cash refunds and adjustments against the submitted count. The close response exposes reconciliation after the count. Shift lists withhold expected/count/variance from users without `shift.expected_cash.read`. The current workflow uses a blind open-shift preview.
- FIN-02 and FIN-03 acquire the store business-time lock before register, shift, ticket or receipt calculations. The store profile writer uses the matching exclusive lock. Refund date and ledger timestamp use the same committed timestamp with the current store timezone, cutoff and version. The refund document keeps that snapshot.

## Validation

Native loopback PostgreSQL 17.12, SQLx CLI 0.9.1 and pinned Rust 1.101.0. Each database driver used a fresh disposable synthetic cluster.

| Command | Actual result |
| --- | --- |
| `python3 tests/integration/ops01_tickets_postgres.py` | Full Axum fixture passed 1/1. New checks include real delegated Staff cash caps and close, duplicate register open, exact replay, immutable original receipt and finalized shift, an ambiguous return and recovery without an invitation to repeat it, rejection of partial reversal by the database, deliberate rollback after the reversal writes, concurrent full refund commits, and a shift close racing a cash movement. |
| `python3 tests/integration/core04_catalog_postgres.py` | Passed 3/3 and retained historical price/tax and migration/readiness probes against the new migration set. |
| In `server/`, `cargo fmt --all -- --check` and `cargo clippy --workspace --locked --all-targets -- -D warnings` | Passed. |
| In `server/`, `cargo test --workspace --locked` | 46 passed, 0 failed, 15 service-dependent cases ignored in ordinary execution. PostgreSQL-dependent cases above ran separately. |
| Hash-pinned `python3 tests/integration/foundation.py contracts` | Passed. FIN-03 contract fixtures cover 6 valid and 7 invalid variants. Events cover 23 valid and 43 invalid variants. |
| `git diff --check` | Passed. |

The store-time regression observed a blocked transaction on the actual advisory key before a scratch database administrator changed the synthetic cutoff. The refund subsequently used the new version. The test does not exercise changing the store time through the Owner API while a shift is open, which that API prevents. The new refund and shift tests use real HTTP handlers and database transactions throughout. The exact candidate commit and tree are recorded in the draft PR and coordination issue.

FIN-03 remains **REVIEW** until independent review and hosted validation. Client-side durable uncertainty and physical confirmation flows remain part of FIN-04. Actual receipt layout, printers, bank integration, external funds, production deployment and Lao fiscal approval remain outside this checkpoint. The conservative recovery response never instructs an operator to send another external return.
