# MGT-01 local product filter benchmark

Opt-in synthetic benchmark of the current Owner product-list filter endpoint using the real PostgreSQL and ordinary in-process Axum route from the CORE04 fixture. No production, real menu, external network, new provider or device test. Append a separate synthetic category at the end of the normal Owner fixture (after other exact counter assertions) and seed 157, then 5,000 synthetic products. The unrelated normal fixture remains; the measured filter explicitly selects the benchmark category. Rows are fixture-only and removed with the disposable database.

Verify exact category counts, broad query returning 25 rows, disjoint next page and selective SKU query returning one exact item. For each dataset size and broad/selected query, warm up five times, then collect 30 sequential monotonic times including ordinary Axum request/PG lookup/response decoding. Report nearest-rank p50/p95 milliseconds. Do not add a production threshold or imply mobile, actual restaurant Wi-Fi, concurrent load, full text ranking, cold-cache latency or release readiness. The physical catalog benchmark remains separate.

Run on a fresh disposable loopback PostgreSQL 17.12 cluster with the existing integration role setup and pinned Rust:

```sh
POS_QA_PRODUCT_FILTER_BENCHMARK=1 python3 tests/integration/core04_catalog_postgres.py
```

The fixture seed inserts use batches of at most 100 rows with all normal catalog triggers enabled. Seed time is outside request timing. The optional Cargo test subprocess has a 180-second fixture deadline; on a cold checkout precompile the test first, and treat any timeout as invalid/no timing evidence. The ordinary hosted fixture leaves the performance flag unset; compile/test of the helper is retained but timing evidence is explicitly local/opt-in. ## Actual local result on the PR64 integrated implementation

Pinned Rust 1.101.0, SQLx CLI 0.9.1 and fresh native PostgreSQL 17.12; 5 warmups and 30 sequential samples per combination. Each request uses normal authenticated in-process Axum and PostgreSQL, including response decoding; no external network.

| Synthetic category rows | Query | p50 ms | p95 ms |
|---:|---|---:|---:|
| 157 | broad (25 rows) | 70.37 | 80.08 |
| 157 | selective (one SKU) | 66.98 | 92.59 |
| 5,000 | broad (25 rows) | 1815.34 | 2004.87 |
| 5,000 | selective (one SKU) | 1625.70 | 1776.33 |

All request correctness assertions, fresh native CORE04 3/3, full synthetic restore and original/restored configured API/worker passed. Ordinary Rust52/15 ignored, strict fmt/all-target Clippy, Python compile and diff checks passed. Initial functional run passed but the Rust harness captured output (fixture 139s); final flag-specific successful output above (full fixture 150s; this is not request latency). Separate static review found no confirmed harness issue. Exact hosted CI pending.

**Performance finding:** local 5,000-row filtered route is substantially slower than the 157-row fixture and needs investigation/optimization before claiming good large-catalog performance. Do not claim device/network or production latency, or waive existing scope/authorization checks to speed it up. Retain this exact baseline for a comparable retest.
