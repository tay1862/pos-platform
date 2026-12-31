# Product filter query plan optimization — review candidate

Baseline reproducible local PR65 benchmark found 5,000-row category search p95 2004.87 ms for broad 25-row page and 1776.33 ms for selective SKU. Retain literal substring search semantics, response projection, selected branch archive/availability flags, current Owner capability and existing PostgreSQL row-level policies. This experiment adds a category + UUID cursor index and builds only fixed query predicate fragments for the actual optional filters using bound values. It does not change roles, RLS, privileges, authorization checks, commercial entitlements or the database stack.

Rerun identical opt-in synthetic 157/5,000 input and 30-sample warm-cache in-process Axum/PostgreSQL timings, functional native fixture and strict checks. Any improvement is local fixture evidence only; if large-catalog latency remains high, document the residual rather than claim resolution. No phone/network/concurrent load or production forecast.

## Actual comparable results

Same warmed local native PostgreSQL 17.12 and pinned Rust 1.101.0, same synthetic category sizes, request shapes, sample counts and quantiles as PR65.

| Rows/query | Baseline p50/p95 ms | Index + fixed predicates p50/p95 ms |
|---|---:|---:|
| 157 broad | 70.37 / 80.08 | 14.93 / 17.04 |
| 157 selective | 66.98 / 92.59 | 54.70 / 65.07 |
| 5,000 broad | 1815.34 / 2004.87 | 20.58 / 30.34 |
| 5,000 selective | 1625.70 / 1776.33 | 1672.30 / 2002.19 |

Broad category/paged query improved materially (5k p95 approx 66× faster); selective substring still needs work. The experimental before/after is sequential synthetic local evidence, not a statistical production SLA. Do not represent selective latency as solved. Review per-row work and possible query plans without weakening the existing scope/authorization rules.

Actual locked Rust52 ordinary/15 ignored, strict fmt/all-target Clippy, pinned contracts, fresh PostgreSQL CORE04 3/3, full updated-schema logical restore/migration no-op, configured API/worker on source/restored PASS. Separate static reviewer found no correctness issue with bound predicates/index. Production index build scheduling and exact hosted/external review remain separate.
