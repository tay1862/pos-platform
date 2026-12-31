# Owner product settings list — stable sort and cursor paging

Blueprint PosDataTable and Back Office §10 require sorting and pagination in the settings table, independent of Staff sales order and the full catalog snapshot. This additive backend contract retains the existing selected Owner tenant/store, existing filters, item fields, default UUID ascending behavior, page size limits and UUID next cursor. No catalog mutation or price calculation changed.

| Query | Sort key |
| --- | --- |
| `sort=id` (default) | Product UUID |
| `sort=name` | Lowercased name, deterministic C byte order; not a Lao dictionary-specific collation |
| `sort=sku` | Normalized SKU, deterministic byte order |
| `sort=price` | Selected-store override when present, otherwise the shared base price (LAK) |
| `order=asc` (default), `order=desc` | Both the primary key and the UUID tie-break |

For non-UUID sorts, resolve the anchor product's current value in the same query and selected tenant/store. The stable tuple comparator and ordering always use the same direction. Existing filters intersect before the page limit. If the anchor is unavailable, the sorted page is empty; the client should restart pagination. Use the same selected branch, filters, sort and direction on each continuation. This is ordinary keyset paging over current records, not a cross-request frozen snapshot: after edits, invalidation or changing branch/filters/sort, restart from the first page. No new scope, grant, capability or write behavior.

The OpenAPI and contract validation include all sort/order combinations and unsupported values. The native fixture exercises selected branch overrides, equal-price ties and both directions with one product per page, existing UUID order compatibility, a missing anchor and invalid sort/order. The final fixture also verifies two equal lowercased names across page boundaries in both directions. Independent static business review found no confirmed issue; the recommended name-tie case was added and the native test passed.

## Local synthetic benchmark

```sh
POS_QA_PRODUCT_FILTER_BENCHMARK=1 python3 tests/integration/core04_catalog_postgres.py
```

| Category rows | Existing broad p95 | Existing selective p95 | Name ASC broad p95 | Effective price DESC broad p95 |
| ---: | ---: | ---: | ---: | ---: |
| 157 | 17.59 ms | 19.51 ms | 17.38 ms | 14.59 ms |
| 5,000 | 26.00 ms | 26.69 ms | 27.31 ms | 29.32 ms |

Each route used five warmups and 30 sequential in-process actual request/PG first-page samples. Second pages were correctness checks only. The sorted first and second pages each contain 25 distinct products with no overlap at both volumes. This is not a phone, network or production latency SLA. Ordinary Rust52 tests and strict fmt/Clippy, pinned contract fixtures and fresh native CORE04 3/3 passed. Full synthetic restore/migration no-op/aggregate reconciliation also passed. See full process verification below.

Configured API and Worker native processes passed against original and restored databases. All remaining fresh disposable PostgreSQL suites passed: CORE01 exact 69-table baseline/upgrade/rollback/restore, CORE02 5/5, CORE03 4/4, OPS01/03 1/1. Together with CORE04 3/3, full integrated native regression is PASS. No hosted or independent runtime result on the new exact candidate is claimed yet.
