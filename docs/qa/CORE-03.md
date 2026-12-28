# CORE-03 authorization

**Status REVIEW.** Base `1abb6cccf0029b1d0f2cb410a9bd0f9342bf2e66` records [verified CORE-02](CORE-02.md). This task implements the Blueprint §5.1 capability matrix, scoped PostgreSQL grants, the last-Owner safeguard, and exact cancellation approvals. [Authorization decision](../adr/core-03-authorization.md)

| Acceptance area | Evidence at this checkpoint |
|---|---|
| SEC-02 roles and station scope | The table-driven Rust tests exercise all 40 named capabilities for the three roles. Real PostgreSQL tests cover current native scope, store and tenant grant precedence, amount caps, a prohibited Staff action, a foreign station, Kitchen finance denial, and an active versus removed dispatch binding. |
| SEC-06 last Owner and permission changes | PostgreSQL rejects last-Owner disable, demotion and deletion, unsafe multi-row change, and disabling an Owner who is the last active Owner in another tenant. In concurrent removal tests, exactly one change committed under Read Committed and Repeatable Read. The native test verifies previous access denial and successful refresh with the new epoch and reduced authority. |
| SEC-04 exact approvals | Real PostgreSQL and the Axum routes exercised request and decision replay, Owner passkey step-up, wrong origin and store, changed payload and target version, denied and expired outcomes, withdrawn Staff scope, and concurrent one-use consumption. The successful test transaction committed a ticket version change with the approval. An interrupted transaction rolled back the approval and its audit entry. |

## Local commands

- `cargo fmt --manifest-path server/Cargo.toml --all -- --check`
- `cargo clippy --manifest-path server/Cargo.toml --workspace --all-targets --locked -- -D warnings`
- `cargo test --manifest-path server/Cargo.toml --workspace --locked` and `cargo build --manifest-path server/Cargo.toml --workspace --locked`
- `python3 tests/integration/core03_authorization_postgres.py` with a disposable PostgreSQL 17.12 cluster and SQLx CLI 0.9.1. Integration tests marked ignored in the ordinary unit command run explicitly here.
- `python3 tests/integration/core02_enrollment_postgres.py --browser` reran the existing PostgreSQL enrollment, activation, recovery, cookie, and Chromium/WebAuthn suites against the current migrations.
- `python tests/integration/foundation.py contracts` and `actionlint`

The initial integration fixture failed to compile because SQLx rejected dynamically assembled SQL. The fixture now binds all UUIDs. The final local run passed 11 Rust unit tests, both CORE-03 PostgreSQL suites and the last-Owner checks, all six CORE-02 PostgreSQL and Chromium regression tests, and the contract and workflow checks. A loopback Caddy 2.11.9 smoke test started the actual API with the scoped runtime login and confirmed registration of the approval routes. [Console evidence](CORE-03-validation.txt)

Migrations 016–018 build on the existing tables and use the `pos_runtime` and internal `pos_scope_reader` roles. The OpenAPI records the approval list, request and decision routes. The exact payload uses up to 50 selected units per command. The acceptance reviewer must assess this revision before CORE-04 begins. OPS-02 integrates consumption with actual unit cancellation, OPS-03 and OPS-04 provide approval notification, replay and cache quarantine, and MGT-03 provides Owner self-service membership workflows.
