# CORE-04 catalog and sale snapshots

**Status VERIFIED.** CORE-04 is stacked on verified CORE-03 at `8d157468ecad366fbec317c880f844f569a171d7` and uses CORE-01's PostgreSQL isolation and catalog tables. The Blueprint is unchanged. [Blueprint](../blueprint/POS_Master_Blueprint_v1.0.md) · [PR #11](https://github.com/tay1862/pos-platform/pull/11)

## Delivered and demonstrated

| Blueprint behavior | Observed result |
|---|---|
| Catalog and branch variants | Staff received branch-specific prices, availability, routing, and active options. Anonymous and Kitchen sessions failed. The sale projection excluded archived and foreign products. |
| Owner configuration and permission scope | A synthetic enrolled Owner created and read categories, products, modifiers and tax profiles. Archive, price overrides, base-price restore, required modifiers and branch station route settings were exercised through Axum. A Staff grant enabled availability in one branch. Cross-branch station selections, foreign product reads and a missing browser Origin were rejected. |
| Conflict handling and atomic effects | A matching retry returned the original receipt and only one audit entry was appended. A different payload with the same command ID conflicted. Concurrent archive requests at the same version returned one success and one version conflict. Changing the Owner's branch during a lock wait rejected the previous request and preserved its price and cursor. A station archive during a route write left no route, command receipt or cursor advance. |
| Historical sale facts | A current branch price edit changed a future resolved line. The existing order retained its recorded price, modifier, tax and station facts. A subsequent tax profile edit also preserved its historical tax snapshot. |
| Retained migration and event scope | Migration from 019 retained existing branch configuration, no-production routing and the order line. Valid commands wrote twelve contiguous events for the first branch and seven for its sibling, with one pending outbox record per event. The foreign tenant received zero events. Unsafe retained LAK stopped migration 022 and preserved the existing value. The applied constraints rejected out-of-range writes to all three catalog money columns. |

The concurrent edit test first uncovered a PostgreSQL deadlock on the branch revision lock. Changing it to a row lock compatible with the branch foreign-key references let the same concurrent test pass.

## Validation evidence

Local source `fc6ca76b8524e51ff20e8cec82b654ff28501879` was tested with a clean working tree. The [raw validation transcript](CORE-04-validation.txt) records stdout and stderr from the local runs.

- `cargo fmt --manifest-path server/Cargo.toml --all --check`, `cargo clippy --manifest-path server/Cargo.toml --workspace --all-targets --locked -- -D warnings`, `cargo test --manifest-path server/Cargo.toml --workspace --locked` and `cargo build --manifest-path server/Cargo.toml --workspace --locked` passed. Eleven Rust unit tests passed. The integrations marked to require local services in the workspace run were executed by the runners below.
- `python3 tests/integration/core04_catalog_postgres.py` ran two PostgreSQL 17.12 tests and verified the retained migration and safe integer bounds using SQLx CLI 0.9.1.
- The CORE-01 migration and restore suite, three CORE-03 authorization tests, and six CORE-02 PostgreSQL and Chromium tests passed. A loopback Caddy 2.11.9 smoke reached the real server entry point and verified health and unauthenticated catalog responses.
- `python3 tests/integration/foundation.py contracts`, `actionlint`, `git diff --check` and the staged Gitleaks scan passed.

## Independent review and hosted CI

Independent review requested corrections on `aa5e4ab501f33c39ef65c3fe85f5454c4bc1d589` for concurrent station deactivation and retained JSON-safe money bounds. The reviewer approved `fc6ca76b8524e51ff20e8cec82b654ff28501879` after the fixes and independently checked the amount boundaries and retained rows. GitHub canceled the original iOS simulator job and its retry because a hosted macOS runner did not acquire the job. [Corrected candidate's first two attempts](https://github.com/tay1862/pos-platform/actions/runs/52306610170)

All four hosted jobs passed on `1b58f29fbc3e0ec55598105a4d37b2932c2cac0a`, including the iOS simulator. That commit changes only four engineering and QA documents. Git shows no differences outside `docs/` from the independently approved implementation. The hosted test merge tree matches the evidence commit. [Passing Foundation CI](https://github.com/tay1862/pos-platform/actions/runs/52309646876)

## Implementation and remaining gates

Changes span the Rust API, application and PostgreSQL adapters, migrations 020–022, the contracts and validation. The [catalog ADR](../adr/core-04-catalog.md) records the 100 whole units per line limit and base-price and availability defaults for new branches.

Apply migrations through 022 before enabling the scoped runtime catalog API. Migration 022 stops when an existing amount exceeds the JSON safe range, with the existing row intact.

OPS-01 owns concurrent order creation and writing immutable order lines from these resolved facts. OPS-03 and OPS-04 own publication, filtered replay and cache reconciliation. MGT-01 owns station management, the Back Office UI and bulk editing. FIN-01 and release approval own tax calculation, rounding and Laos compliance. Actual device performance, printer output and end-to-end operational flows remain in their Blueprint gates.
