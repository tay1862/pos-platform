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
| CORE-05 | Flutter / FND-02, CORE-02, CORE-03 | Login, secure storage, one-app workspace, bounded offline grant; role/device tests. | TODO |
| OPS-01 | Rust / CORE-03, CORE-04 | Named ticket, atomic first round, immutable lines/units, append/rename; no floor dependency. | TODO |
| FIN-01 | Rust / OPS-01 | Checked integer money and deterministic allocations, tax fixtures; property tests conserve every kip. | TODO |
| OPS-02 | Rust / OPS-01, FIN-01, OPS-03 | Merge/split/cancel/bill/void and approval; stable jobs and amounts, concurrency tests. | TODO |
| OPS-03 | Rust / OPS-01, CORE-04 | Station jobs, state transitions, transactional cursor/outbox; no duplicate jobs, correct audience. | TODO |
| OPS-04 | Flutter+Rust / OPS-01, OPS-03, CORE-05 | Persistent command queue, snapshots, filtered replay, WSS, conflict handling; fault injection and cache purge. | TODO |
| OPS-05 | Flutter / FND-02, FND-03, CORE-05, OPS-02, OPS-04 | Real Sales/Tickets UI against staging; complete staff flow on both OS. | TODO |
| OPS-06 | Flutter / OPS-03, OPS-04 | Assigned KDS, timers, ready/serve notifications; routing and reconnect latency. | TODO |
| OPS-07 | Flutter+Rust / FND-04, OPS-03, OPS-04 | Printer setup/routing/queue/fencing/review; real slips and failure recovery. | TODO |
| FIN-02 | Rust / FIN-01, CORE-03, OPS-02 | Checkout lock, atomic tenders/receipt/ledger, review of uncertain money; double-pay tests. | TODO |
| FIN-03 | Rust / FIN-02 | Full refund, shift ledger/reconciliation; immutable history and cap tests. | TODO |
| FIN-04 | Flutter / FIN-02, FIN-03, OPS-05 | Checkout and receipt UI, change/recovery/shift; insufficient funds and unknown outcome handling. | TODO |
| FIN-05 | Flutter+Rust / OPS-07, FIN-02, FIN-03 | Bill/receipt/refund/COPY templates; printing never rolls back payment. | TODO |
| MGT-01 | Flutter+Rust / CORE-04, FND-02 | Back Office catalog, routes, bulk editing; changes sync to POS. | TODO |
| MGT-02 | Flutter+Rust / MGT-01 | CSV/XLSX mapping/validation/atomic import/export; malformed and replay tests. | TODO |
| MGT-03 | Flutter+Rust / CORE-02, CORE-03 | Employee/permissions/station/device/register management and onboarding; self-service evidence. | TODO |
| MGT-04 | Rust / FIN-03, OPS-03 | Rebuildable report projections, business days/branches; exact ledger reconciliation. | TODO |
| MGT-05 | Flutter / MGT-04, MGT-03, OPS-04 | Owner dashboard, alerts, approvals, preferences, stale state; branch scope verified. | TODO |
| QA-01 | QA / OPS-05, OPS-06, OPS-07, FIN-04, FIN-05, MGT-02, MGT-05 | Complete staging E2E, no mocks substituted for integrations. | TODO |
| QA-02 | QA / QA-01 | Security, concurrency and fault tests; no unresolved critical/high defects. | TODO |
| QA-03 | QA / QA-01, FND-04 | Physical iOS/Android, printer, latency/load/soak; recorded benchmarks and hardware evidence. | TODO |
| QA-04 | DevOps / QA-02, QA-03 | Staging deploy, backup/restore, migration and monitoring rehearsal; measured RPO/RTO. | TODO |
| QA-05 | Owner+QA / QA-04 | Three-day suggested synthetic pilot, staff feedback and owner acceptance; no critical defects. | TODO |
| REL-01 | DevOps+Owner / QA-05 | Confirm tax/compliance/production budget, signed release, monitoring and owner approval; no real-money test sale. | TODO |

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

**Owner-authorized Backend-First and Google Cloud deployment decision (2026-12-29):** recorded in [ADR `backend-first-gcp-multi-frontend.md`](adr/backend-first-gcp-multi-frontend.md) and [coordination issue #13](https://github.com/tay1862/pos-platform/issues/13). Pause new Flutter UI work temporarily while preserving existing CI checks; implement and cross-test 100% of the Rust/Axum + PostgreSQL backend and contracts in GitHub (`OPS-01` -> `FIN-01` || `OPS-03` -> `OPS-02` || `OPS-04` backend -> `FIN-02` -> `FIN-03` -> `OPS-07`/`FIN-05` backend -> `MGT-01..04` backend -> `QA-02`/`QA-04` hardening) before one-step deployment to Google Cloud Run (`pos-api` + `pos-worker`), Cloud SQL for PostgreSQL 17, Cloud Storage, and Secret Manager (Options 2A + 3B). This does not waive any Blueprint requirement, Gate A physical test, or production release sign-off.
