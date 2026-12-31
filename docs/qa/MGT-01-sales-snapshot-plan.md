# Full sales snapshot query plan — review candidate

PR68 synthetic full snapshot p95 was 475.31 ms at the 157-row category and 10,284.90 ms at 5,000 (raw JSON 60,507 and 1,895,163 bytes). Filtered product pages were already fast. This experiment specializes only the full snapshot SQL: read the same currently scoped active categories, selected-store overrides/routes, and active stations once; preaggregate modifier group links in their existing deterministic order. The existing single-product SQL for sale validation and thumbnail resolution is unchanged. Same current CatalogRead permission, transaction scope, row-level policies, catalog/store/permission revisions, route precedence and exact JSON payload. No response-size/compression/sync policy change.

The ordinary CORE04 integration compares existing and new full snapshot JSON in the same verified synthetic Owner runtime read transaction; the opt-in 157/5,000 benchmark additionally compares both queries and actual normal route responses before measurements. Actual requests are ordinary in-process Axum + PostgreSQL, same previous measurement method; field/phone/network and all release gates remain separate. If exact equivalence or native behavior fails, do not accept the optimization.

## Actual local synthetic results

| Products | Old p95 | New p50 | New p95 | Raw JSON bytes |
| ---: | ---: | ---: | ---: | ---: |
| 157 | 475.31 ms | 35.11 ms | 80.89 ms | 60,507 |
| 5,000 | 10,284.90 ms | 485.32 ms | 803.21 ms | 1,895,163 |

The old and new measurements are separate runs on the same local methodology, not a controlled SLA or phone benchmark. Exact JSON equality passed for the normal fixture, 157 and 5,000 synthetic products. Current filtered p95 was 11.29/9.20 ms at 157 and 23.74/18.85 ms at 5,000 (broad/selective). CORE04 PostgreSQL 3/3 passed together with full synthetic dump/restore (1.2 s), migration no-op, configured staging API and worker process smoke on original/restored databases. Workspace unit tests, strict Clippy and contract fixtures passed. No production or actual hardware test occurred.

The fresh OPS01/OPS03 PostgreSQL integration also passed 1/1, including the existing selective price/receipt behavior.
