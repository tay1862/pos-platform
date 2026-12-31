# Development backlog

The [Master Blueprint §§14–15](blueprint/POS_Master_Blueprint_v1.0.md#14-development-roadmap-and-ai-task-backlog--ແຜນພັດທະນາ) defines the task IDs, dependency graph and acceptance criteria below. Use [AGENTS.md](../AGENTS.md) and the [ADR register](adr/README.md) for every task.

[Project progress](progress.md) compares GitHub `main`, active draft branches and verified evidence. FND-03 and FND-04 stay in REVIEW while physical evidence is pending. The [owner’s sequencing decision](https://github.com/tay1862/pos-platform/issues/5#issuecomment-8120108241) allows dependency-eligible software work while Gate A stays open.

| Status | Meaning |
|---|---|
| TODO | Scheduled under the blueprint and work has yet to start. |
| IN_PROGRESS | Implementation or evidence collection is underway. |
| REVIEW | Implementation and available evidence are submitted for review. |
| VERIFIED | A reviewer accepted the required evidence. |
| BLOCKED | A named dependency or prerequisite prevents required work or verification. |

Check each listed dependency and the relevant gate before implementation. Record the exact commit, changed files, commands, pass/fail/skip results, relevant requirement and test IDs, and any UI or physical evidence in `docs/qa/<TASK>.md`. A planned result remains pending until the test runs. Keep failed and skipped checks visible. The canonical test matrix and release severity thresholds are in Blueprint §15.

| Task | Work stream / depends on | Objective and acceptance evidence | Status |
|---|---|---|---|
| [FND-01](qa/FND-01.md) | DevOps / none | Inspect environment; initialize monorepo, lock toolchains, local DB/Docker, CI, contracts/docs. Clean checkout builds and commands recorded. | VERIFIED |
| [FND-02](qa/FND-02.md) | Flutter / FND-01 | Shared Flutter design system and interactive gallery. See the QA record for the rendered gallery and verified hosted test/build evidence; physical QA remains separate. | VERIFIED |
| [FND-03](qa/FND-03.md) | Flutter+QA / FND-02 | Local catalog 157 fixture, cached search/cart/Drift, release profiling; p95 local targets and kill/restart draft recovery. | REVIEW |
| [FND-04](qa/FND-04.md) | Flutter+QA / FND-01 | Identify M804 protocol; physical Android/iOS supported transport, Lao raster slip; document unsupported paths and fallback. | REVIEW |
| [CORE-01](qa/CORE-01.md) | Rust / FND-01 | Complete versioned PostgreSQL migrations, composite keys, RLS/runtime roles. Clean/upgrade and isolation tests. | VERIFIED |
| [CORE-02](qa/CORE-02.md) | Rust / CORE-01 | Owner auth/recovery, employee activation/PIN/session/revoke; verify one-time code, rate limits, secure rotation. | VERIFIED |
| [CORE-03](qa/CORE-03.md) | Rust / CORE-02 | Three roles, individual grants, station scope, exact approval, last owner; table-driven permission tests. | VERIFIED |
| [CORE-04](qa/CORE-04.md) | Rust / CORE-01, CORE-03 | Catalog/price/options/tax/station routes/version and availability; snapshot historical-price tests. | VERIFIED |
| CORE-05 | Flutter / FND-02, CORE-02, CORE-03 | Login, secure storage, one-app workspace, bounded offline grant; role/device tests. | REVIEW in its own branch |
| [OPS-01](qa/OPS-01.md) | Rust / CORE-03, CORE-04 | Named ticket, atomic first round, immutable lines/units, append/rename; no floor dependency. | VERIFIED on the reviewed source |
| [FIN-01](qa/FIN-01.md) | Rust / OPS-01 | Checked integer money and deterministic allocations, tax fixtures; property tests conserve every kip. | VERIFIED on the reviewed source |
| [OPS-02](qa/OPS-02.md) | Rust / OPS-01, FIN-01, OPS-03 | Merge/split/cancel/bill/void and approval; stable jobs and amounts, concurrency tests. | VERIFIED on the reviewed backend source |
| [OPS-03](qa/OPS-03.md) | Rust / OPS-01, CORE-04 | Station jobs, state transitions, transactional cursor/outbox; no duplicate jobs, correct audience. | VERIFIED on the reviewed backend source |
| OPS-04 | Flutter+Rust / OPS-01, OPS-03, CORE-05 | Persistent command queue, snapshots, filtered replay, WSS, conflict handling; fault injection and cache purge. | TODO |
| OPS-05 | Flutter / FND-02, FND-03, CORE-05, OPS-02, OPS-04 | Real Sales/Tickets UI against staging; complete staff flow on both OS. | TODO |
| OPS-06 | Flutter / OPS-03, OPS-04 | Assigned KDS, timers, ready/serve notifications; routing and reconnect latency. | TODO |
| OPS-07 | Flutter+Rust / FND-04, OPS-03, OPS-04 | Printer setup/routing/queue/fencing/review; real slips and failure recovery. | TODO |
| [FIN-02](qa/FIN-02.md) | Rust / FIN-01, CORE-03, OPS-02 | Checkout lock, atomic tenders/receipt/ledger, review of uncertain money; double-pay tests. | VERIFIED on independently cross-tested backend PR50 |
| FIN-03 | Rust / FIN-02 | Full refund, shift ledger/reconciliation; immutable history and cap tests. | REVIEW (separate draft [PR55](https://github.com/tay1862/pos-platform/pull/55); native tests pass, independent corrections outstanding; not integrated) |
| FIN-04 | Flutter / FIN-02, FIN-03, OPS-05 | Checkout and receipt UI, change/recovery/shift; insufficient funds and unknown outcome handling. | TODO |
| FIN-05 | Flutter+Rust / OPS-07, FIN-02, FIN-03 | Bill/receipt/refund/COPY templates; printing never rolls back payment. | TODO |
| [MGT-01](qa/MGT-01-bulk-products.md) ([private media checkpoint](qa/MGT-01-media.md), [storage adapter](qa/MGT-01-media-storage.md), [media API](qa/MGT-01-media-api.md), [database media readiness](qa/MGT-01-media-readiness-audit.md), [media receipt history](qa/MGT-01-media-history-audit.md), [product list filters](qa/MGT-01-product-list-filters.md), [stable sorted list](qa/MGT-01-product-list-sort.md), [snapshot baseline](qa/MGT-01-sales-snapshot-benchmark.md), [optimized full snapshot](qa/MGT-01-sales-snapshot-plan.md), [concurrent refresh QA](qa/MGT-01-sales-snapshot-burst.md), [local filter benchmark](qa/MGT-01-product-filter-benchmark.md), [filter query plan](qa/MGT-01-product-filter-plan.md), [product scope plan](qa/MGT-01-product-scope-plan.md)) | Flutter+Rust / CORE-04, FND-02 | Back Office catalog, routes, bulk editing; changes sync to POS. | IN_PROGRESS (shared/branch bulk, bounded media preparation and authorized attachment backend slices; disposable S3 and backend filter/sort/snapshot tests recorded; independent review, UI and sync pending) |
| MGT-02 | Flutter+Rust / MGT-01 | CSV/XLSX mapping/validation/atomic import/export; malformed and replay tests. | TODO |
| [MGT-03](qa/MGT-03-registers.md) ([employees and permissions](qa/MGT-03-employees.md), [Owner invitation](qa/MGT-03-owner-invitations.md), [store assignments](qa/MGT-03-store-assignments.md), [business discovery](qa/MGT-03-business-discovery.md), [initial business](qa/MGT-03-business-provisioning.md), [additional branch](qa/MGT-03-branch-provisioning.md), [store profile](qa/MGT-03-store-profile.md), [typed settings](qa/MGT-03-store-settings.md), [read-only module metadata](qa/MGT-03-module-metadata.md), [V1 module defaults](qa/MGT-03-v1-module-defaults.md), [first CATALOG guard](qa/MGT-03-catalog-entitlement.md), [catalog configuration guard](qa/MGT-03-catalog-configuration-entitlement.md), [catalog policy projection](qa/MGT-03-catalog-policy.md), [audit metadata](qa/MGT-03-audit-metadata.md), [typed audit detail](qa/MGT-03-audit-typed-detail.md), [employee audit state](qa/MGT-03-audit-employee-state.md), [employee station set](qa/MGT-03-employee-stations.md)) | Flutter+Rust / CORE-02, CORE-03 | Employee/permissions/station/device/register management and onboarding; self-service evidence. | IN_PROGRESS (register, device, employee, permission, Owner invitation, employee station set, business/branch provisioning, typed settings/audit and narrow catalog policy backend slices; independent review and UI pending) |
| MGT-04 | Rust / FIN-03, OPS-03 | Rebuildable report projections, business days/branches; exact ledger reconciliation. | TODO |
| MGT-05 | Flutter / MGT-04, MGT-03, OPS-04 | Owner dashboard, alerts, approvals, preferences, stale state; branch scope verified. | TODO |
| QA-01 | QA / OPS-05, OPS-06, OPS-07, FIN-04, FIN-05, MGT-02, MGT-05 | Complete staging E2E, no mocks substituted for integrations. | TODO |
| QA-02 | QA / QA-01 | Security, concurrency and fault tests; no unresolved critical/high defects. | TODO |
| QA-03 | QA / QA-01, FND-04 | Physical iOS/Android, printer, latency/load/soak; recorded benchmarks and hardware evidence. | TODO |
| QA-04 | DevOps / QA-02, QA-03 | Staging deploy, backup/restore, migration and monitoring rehearsal; measured RPO/RTO. | TODO |
| QA-05 | Owner+QA / QA-04 | Three-day suggested synthetic pilot, staff feedback and owner acceptance; no critical defects. | TODO |
| REL-01 | DevOps+Owner / QA-05 | Confirm tax/compliance/production budget, signed release, monitoring and owner approval; no real-money test sale. | TODO |

Independent review accepted OPS-01 at `9e4c0c57908348881a3388db43a1d577b14af26e`, FIN-01 at `277f0a678f5a35d8baf8c620a1f0d30c5bae5cba` and OPS-03 at `3c988f189cf5543289b7f8d337c5ca4cbcfcd5a3`. OPS-02 exact backend source `1cbafa7a26d396830144d43ffb921a6d9416d7a6` is independently approved with native PostgreSQL and hosted CI 4/4; [cross-test](https://github.com/tay1862/pos-platform/issues/13#issuecomment-8230213077). Its three task dependencies are satisfied on their reviewed sources. The [pre-FIN-02 tax compatibility gate](qa/pre-fin02-tax-alignment.md) passed independent retest at c6b03fce53a9b65f9b1b868b6640c6903d1081ec and integrated source 47aceb424f4613d93c970b7529b104c35d29099b, with exact CI 4/4 and 5/5 respectively ([evidence](https://github.com/tay1862/pos-platform/issues/13#issuecomment-8230746660)). FIN-02 backend accepted on exact Codex PR50 `22add1f9b07b4eebb847753c0a20dee4bac8a4d3` after independent Dot native OPS/contract/strict checks and exact hosted CI 5/5 ([cross-test](https://github.com/tay1862/pos-platform/issues/13#issuecomment-8237813640)). FIN-03 may start on that reviewed dependency; FIN-04 unknown-outcome local uncertainty remains a separate integration gate. [OPS-01 and FIN-01 reviews](https://github.com/tay1862/pos-platform/issues/13#issuecomment-8212025811) · [OPS-03 review evidence](qa/OPS-03.md)

## Sequence and gates

Proceed through foundation and feasibility, core identity and catalog, operations, finance, management, staging QA, the synthetic pilot, and approved release. FIN-01 can run during operations after OPS-01 because OPS-02 split allocation depends on it.

| Gate | Evidence required by Blueprint §15.3 |
|---|---|
| A Foundation | Actual builds, gallery and Lao UI, local speed profile, physical printer compatibility or an approved fallback |
| B Core and operations | Role and tenant isolation, tickets and station routing, concurrent append, sync recovery, printer queue, and zero critical defects |
| C Finance | Synthetic tender, refund and shift flows, immutable receipt, uncertain outcome recovery, exact ledger reconciliation |
| D Management and staging | Owner self-service, reports, imports, E2E/security/load/device evidence, migration and restore drill |
| E Field and production | Staff UAT, compliance, supported hardware, server budget, monitoring, recovery/rollback, training and explicit owner sign-off |

FND-01 and FND-02 (interactive gallery scope) are VERIFIED (see their acceptance records). FND-03 and FND-04 are eligible foundation tasks. Gate A remains open until local performance/draft durability and physical printer feasibility or approved alternative are verified. CORE-01 lists FND-01 as its task dependency and belongs to the subsequent core phase. Review gates govern phase progression. The test-only pilot uses synthetic data and keeps real sales in the existing system.

**Owner-authorized development sequencing exception (2026-12-27, 19:16 Asia/Vientiane):** [decision recorded in issue #5](https://github.com/tay1862/pos-platform/issues/5#issuecomment-8120108241). Prepare and review software in dependency order now; consolidate real-device and printer tests later, then fix and retest any failures. This does not close Gate A, waive acceptance tests, mark FND-03/FND-04 VERIFIED, approve an unsupported transport, alter architecture, or authorize release. FND-03/FND-04 software evidence is under REVIEW; physical performance, real-device draft kill/reopen, actual printer output/compatibility and any necessary validated owner-approved fallback remain NOT_RUN. The current integration candidate remains a development-only foundation, not an operational POS.
