# MGT-01 Owner product list filters

This backend slice extends the existing Back Office `GET /v1/products` inspection route for Blueprint §10.1 and the existing CORE-04 catalog dependency. Its base is the integrated PR #59 commit `bdd8a75258d9d2e970f000cad5b83dec9f8212ef`, tree `f0467b46fad256b7cdf698da0e7a430c99a90371`. The Owner authorization and selected tenant/store remain those of the existing route.

| Optional query parameter | Meaning |
| --- | --- |
| `query` | Search from 0 to 100 Unicode characters. Surrounding whitespace is trimmed, blank text is ignored, and controls are rejected. Case-insensitive literal substring for the product name and normalized SKU. Case-preserving literal substring for the stored barcode. A percent sign or underscore in the text is a literal character. |
| `category_id` | Exact category UUID. A well-formed non-nil ID with no matching products yields an empty page. |
| `archived` | Match the product's own archive flag. This is independent of category archival and the selected branch's availability. |
| `available` | Match the selected branch's availability flag. A missing branch override means available. An archived product can still have an available branch flag; the flag alone does not make it sellable. |

Filters combine by intersection before paging. The response remains `data.items` with `data.next` and the existing product and branch fields. Pagination keeps ascending product UUIDs, the default page size of 25 and the limit of 100. Keep the same filters when following a cursor. Omitting filters includes all Owner-visible products, including archived products and products unavailable at the selected branch. Catalog sales views, mutations, and employee audit are outside this slice.

## Validation

- `python3 tests/integration/core04_catalog_postgres.py` passed all 3 tests on fresh native PostgreSQL 17.12 with SQLx CLI 0.9.1 and Rust 1.101.0. The expanded Owner inspection fixture covers Lao and Thai names, English case folding, SKU and barcode substrings, literal percent and underscore characters, bounds, default response, filtered UUID pagination, and selected-store availability. The existing locked staging API and worker executable smoke also passed.
- Hash-pinned `python3 tests/integration/foundation.py contracts` passed, including optional filter parameters and 4 invalid variants. Event fixtures remained 20 valid and 39 invalid.
- From `server/`, `cargo fmt --all -- --check` and `cargo clippy --locked -p pos-api -p pos-application -p pos-infrastructure --all-targets -- -D warnings` passed. `git diff --check` passed.

The first CORE-04 run passed the new filter assertions but the extra product-creation commands changed the surrounding test's audit/outbox counts. The final fixture seeds only synthetic product rows, so the original audit/outbox assertions retain their intended scope.

This slice is under review. The Back Office UI and end-to-end catalog sync remain separate.

## Independent Dot cross-test

The exact published PR63 head `19d55f1a50f15c6f7fd32c4a0985cc9aef246ac4` / tree `1b95ac1c522301b8796174fe5e3f17a4653ee333` was retested in a separate worktree after a clean workspace-package rebuild. Fresh PostgreSQL 17.12 CORE04 passed 3/3 including the configured API/worker smoke, locked Rust51 ordinary passed with 15 service-dependent ignored, pinned contracts and strict fmt/Clippy passed. Independent static functional review found no confirmed blocker. [Central evidence](https://github.com/tay1862/pos-platform/issues/13#issuecomment-8239040087). Exact hosted CI pending at the checkpoint; full MGT01 UI/sync and release acceptance remain outstanding.
