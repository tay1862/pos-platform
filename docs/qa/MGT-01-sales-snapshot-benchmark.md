# Local full sales catalog snapshot benchmark

Separate opt-in ordinary QA extension of the current product filter benchmark. At each existing synthetic category size (157/5,000, plus unrelated fixture rows), request the **full** existing selected Owner sales catalog snapshot. Validate tenant/store and exact synthetic category product count. Measure 3 warmups, 20 sequential monotonic samples including actual in-process Axum/PostgreSQL and JSON decoding; record nearest-rank p50/p95 and maximum raw JSON response bytes. The larger body reader is local test-only. No production code or route changed.

The snapshot is initial/cache-refresh data, not a per-tap search request. Raw JSON bytes include unrelated fixture rows, not a compression/network measurement. Actual Staff devices, offline cache, WSS/delta sync, field network, concurrent load and production performance are separate. No real menu or credentials, no external requests.

On a fresh disposable loopback PostgreSQL fixture with the pinned runtime:

```sh
POS_QA_PRODUCT_FILTER_BENCHMARK=1 POS_QA_SNAPSHOT_BENCHMARK=1 python3 tests/integration/core04_catalog_postgres.py
```

The ordinary hosted CORE04 leaves the flags unset. ## Actual local measurements on PR67

| Synthetic category rows | Snapshot p50 ms | Snapshot p95 ms | Maximum raw JSON bytes |
|---:|---:|---:|---:|
| 157 | 316.35 | 475.31 | 60,507 |
| 5,000 | 4,481.25 | 10,284.90 | 1,895,163 |

In the same run the filtered page p95 was 157 broad36.13 / selective10.46 ms, 5k broad22.85 / selective17.53 ms. Thus existing fast paged inspection does not imply fast full initial catalog transfer. Full snapshot large-catalog query performance requires investigation. No change of snapshot contract, sync policy, product availability or actual network throughput estimate is implied.

Fresh native PostgreSQL17.12 CORE04 3/3 passed including actual full snapshot scope/count and configured source/restored API/worker smoke. Full current synthetic restore, ordinary Rust52/15 ignored, strict fmt/Clippy and diff PASS. Static benchmark review no confirmed issue. Opt-in test fixture completed in 156.83s (not response latency). Exact hosted CI pending; no field/production acceptance.
