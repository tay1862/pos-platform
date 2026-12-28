# CORE-03 authorization

**Status IN_PROGRESS.** Base `1abb6cccf0029b1d0f2cb410a9bd0f9342bf2e66` records [verified CORE-02](CORE-02.md). This checkpoint implements the Blueprint §5.1 capability matrix, the PostgreSQL scope and grant checks, and the last-Owner safeguard. [Authorization decision](../adr/core-03-authorization.md)

| Acceptance area | Evidence at this checkpoint |
|---|---|
| SEC-02 roles and station scope | The table-driven Rust tests exercise all 40 named capabilities for the three roles. Real PostgreSQL tests cover current native scope, store and tenant grant precedence, amount caps, a prohibited Staff action, a foreign station, Kitchen finance denial, and an active versus removed dispatch binding. |
| SEC-06 last Owner and permission changes | PostgreSQL rejects last-Owner disable, demotion and deletion, unsafe multi-row change, and disabling an Owner who is the last active Owner in another tenant. In concurrent removal tests, exactly one change committed under Read Committed and Repeatable Read. The native test verifies previous access denial and successful refresh with the new epoch and reduced authority. |
| SEC-04 exact approvals | The capability matrix requires Owner approval for Staff cancellation after start. The request, decision, exact expiry, rollback and one-use consumption path still requires implementation and tests. |

## Local commands

- `cargo fmt --manifest-path server/Cargo.toml --all -- --check`
- `cargo clippy --manifest-path server/Cargo.toml --workspace --all-targets --locked -- -D warnings`
- `cargo test --manifest-path server/Cargo.toml --workspace --locked` and `cargo build --manifest-path server/Cargo.toml --workspace --locked`
- `python3 tests/integration/core03_authorization_postgres.py` with a disposable PostgreSQL 17.12 cluster and SQLx CLI 0.9.1. Integration tests marked ignored in the ordinary unit command run explicitly here.
- `python3 tests/integration/core02_enrollment_postgres.py --browser` reran the existing PostgreSQL enrollment, activation, recovery, cookie, and Chromium/WebAuthn suites against the current migrations.
- `python tests/integration/foundation.py contracts` and `actionlint`

The initial integration test fixture failed to compile because SQLx rejected dynamically assembled SQL. The fixture now binds all UUIDs in prepared statements. The corrected run passed the Rust checks, the CORE-03 PostgreSQL suite, all six CORE-02 integration and browser tests, and contract and workflow validation. [Console evidence](CORE-03-validation.txt)

Migrations 016 and 017 preserve existing work and use the existing `pos_runtime` and internal `pos_scope_reader` roles. Changes are limited to the authorization layer, the epoch check on native refresh, versioned migrations, CI and engineering evidence. Later tasks still own client cache quarantine, WSS and the operational cancellation transaction.
