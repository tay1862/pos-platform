# Local full sales snapshot burst measurement

A bounded, opt-in extension of the existing sequential synthetic CORE04 benchmark. Same ordinary authorized Owner session and actual in-process Axum router/PostgreSQL database. For each synthetic category of 157 and 5,000 products, run ten concurrent full snapshot requests in one warm wave and three measured waves (30 samples). Measure monotonic elapsed time including query and response decoding. Each response must have the same scope, exact full previous/new verified JSON projection, and same raw byte count as the sequential fixture. No external traffic, real employee sessions, money, mutations, printer, network latency or device rendering. One current-thread test runtime with existing bounded DB pools; not parallel CPU or separate-device production capacity evidence.

```sh
POS_QA_PRODUCT_FILTER_BENCHMARK=1 POS_QA_SNAPSHOT_BENCHMARK=1 POS_QA_SNAPSHOT_BURST=1 python3 tests/integration/core04_catalog_postgres.py
```

## Actual local results

| Synthetic products | Sequential p95 ms | Ten-concurrent p50 ms | Ten-concurrent p95 ms | Maximum wave ms | Raw JSON bytes |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 157 | 43.31 | 107.13 | 302.12 | 355.85 | 60,507 |
| 5,000 | 883.34 | 2,335.30 | 5,134.51 | 5,395.27 | 1,895,163 |

All 80 warm/timed burst responses matched the complete verified snapshot projection and byte count. This confirms functional parity under the bounded simultaneous refresh workload. The large 5,000-product snapshot still has a noticeable concurrent refresh cost; repeated refreshes should not substitute for planned local cache/delta sync. No claim of phone/network p95, full Blueprint workload, or production SLA. Do not change pool sizes or sync protocol on this single measurement alone.

Fresh native PostgreSQL 17.12 CORE04 3/3 passed (74.01 s test suite), including original/restored actual configured API/worker and full synthetic restore, migration no-op and counts (1.6 s small fixture). Strict Rust formatting/Clippy and Git diff passed. Independent static measurement review found no confirmed accounting or scope discrepancy. No application code changed; no release gate or physical acceptance.
