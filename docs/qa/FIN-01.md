# FIN-01 checked integer LAK money, deterministic allocations, and kip-conservation properties

**Status REVIEW (corrections awaiting independent cross-test).** FIN-01 is stacked on `ops/ops-01` at `5291c16d4ca6c0eb1e219969fdca2aa2238b7c49` (PR #15). The Master Blueprint and `AGENTS.md` are unchanged. [Blueprint](../blueprint/POS_Master_Blueprint_v1.0.md) · [FIN-01 ADR](../adr/fin-01-money.md) · [Coordination Issue #13](https://github.com/tay1862/pos-platform/issues/13)

## Review corrections

Codex continued the three findings from the independent review of `f0ce5eb0829d36d7150065afc5bada0510aaafad`. The correction commit is `17ff8d7d001155e80a7836d8cbf9236745f34736`. [Cross-test findings](https://github.com/tay1862/pos-platform/pull/16#issuecomment-8206274037)

- The stored snapshot reader accepts `{}` as no tax and reads the configured shape produced by OPS-01. It rejects partial, unknown and null policy fields. A complete historical policy can omit the optional display name. [`finance.rs`](../../server/crates/application/src/finance.rs) · [`fin01_tax_snapshot.rs`](../../server/crates/api/tests/fin01_tax_snapshot.rs)
- Restoring conserved allocations validates the policy identity and version, rejects tax at zero rate, and checks the discounted-base cap. A group rounding kip stays with its unit through a split and a subsequent append. [`allocation.rs`](../../server/crates/domain/src/money/allocation.rs) · [`fin01_money_properties.rs`](../../server/crates/domain/tests/fin01_money_properties.rs)
- Signed summation applies the JSON-safe bound after cancellation. Shift reconciliation holds the signed adjustments and the ledger cross-check in `i128` until it has the reported totals, including the opening cash. Reported values outside the safe range still fail. [`money.rs`](../../server/crates/domain/src/money.rs) · [`settlement.rs`](../../server/crates/domain/src/money/settlement.rs)

### Correction validation

- `cargo fmt --all -- --check`, `cargo clippy --workspace --all-targets --locked -- -D warnings`, `cargo test --workspace --locked` and `cargo build --workspace --locked` passed using `server/Cargo.toml`. The workspace passed 34 tests, including the 7,000 property trials and all 17 checked-in FIN-01 domain and snapshot tests.
- Seven regression tests failed when run against the pre-fix source. All 17 targeted checks passed on the corrections. The six cases from the prior independent report passed in a disposable archive of the correction commit.
- The five PostgreSQL 17.12 integration suites passed, including all 12 database and Chromium tests run separately from the workspace suite. The local HTTP smoke test verified liveness, readiness, the database-down 503 and recovery. Migration upgrade, rollback, tenant isolation and dump/restore checks passed.
- OpenAPI and event schema validation, `actionlint`, `git diff --check`, active Chrono exclusion, OSV and Gitleaks passed. The Blueprint matches both uploaded copies byte for byte. The correction leaves API contracts, migrations and the lockfile intact. [Raw validation log](FIN-01-review-validation.txt)

Before FIN-02 wires checkout, align catalog tax profile validation with the finance allowlist and review any retained snapshots that finance would reject. The compatibility probe still confirms that catalog normalization accepts an unsupported rounding policy and 10,001 bps. Independent acceptance of the corrections and PR #15 remain open. [Hosted checks](https://github.com/tay1862/pos-platform/pull/16/checks)

## Requirements and test IDs

- Requirements: `R-06`, `R-09`
- Rust coverage for test scenarios `FIN-01` and `FIN-02`, plus domain conservation and calculation for `TKT-04`, `TKT-05`, `FIN-04`, `FIN-07`, and `FIN-10`
- Not in scope / deferred to downstream tasks: HTTP/PostgreSQL persistence for merge/split/cancel/bill/void (`OPS-02`), checkout sessions/payments/receipts (`FIN-02`), and full-refund/shift endpoints (`FIN-03`). Laos statutory tax and legal receipt rules remain an external production gate per Blueprint §§1.2, 9.1, and 16.

## Delivered and demonstrated

| Blueprint behavior | Observed result |
|---|---|
| `FIN-01` checked integer LAK & safe JSON bounds | `Lak` (`0..=9_007_199_254_740_991`) and `SignedLak` (`-9_007_199_254_740_991..=9_007_199_254_740_991`) reject negative prices, `> 2^53 - 1` integers, `0` quantities, and `> 10_000` basis points in both Rust constructors and `serde_json` deserialization. `compute_unit_price` sums modifier deltas in `i128` so operand ordering (`[+MAX_SAFE_LAK, -MAX_SAFE_LAK, +5000]`) never overflows prematurely while net negative or out-of-range unit prices fail closed. |
| `FIN-02` worked fixtures & rounding boundaries | Blueprint §9.1 Example A (`350,000 - 35,000 = 315,000`; `100,000` transfer + `250,000` cash -> `215,000` cash applied, `35,000` change), Example B (`265,000 - 10% = 238,500`; `250,000` cash -> `11,500` change), Example C (`350,000 - 35,000 = 315,000` + exclusive `1000 bps` tax `31,500` = `346,500`), and hypothetical inclusive `1000 bps` tax (`330,000 - 10% = 297,000` -> `27,000` inclusive tax, `270,000` ex-tax net, `297,000` due) all match exact kip expectations. Exact `0.5` ties (`HalfUp`, `HalfEven`, `Floor`, `Ceil`), odd denominators, and fail-closed unknown `rounding_policy` strings are verified. |
| Largest-remainder + UUID tie-break & order invariance | `allocate_proportional` and `allocate_capped_proportional` distribute remainder kips strictly by `(Reverse(remainder), unit_id)` (`Uuid` ascending). Zero-weight items never receive remainder kips, capped allocations never exceed unit weights, and shuffling input `UnitInput` order yields identical `TicketFinancialQuote` snapshots. |
| Void exclusion, historical tax versions & post-split discounts | Voided units are excluded from gross, discount, tax, and due while recorded in `excluded_voided_unit_ids`. Units from different rounds referencing `(profile_id, version = 1)` and `(profile_id, version = 2)` compute separate `TaxGroupSummary` entries accurately, whereas conflicting definitions for the same `(profile_id, version)` fail with `ConflictingTaxProfile`. Units with conserved `prior_discount_lak` and `eligible_for_new_discount = false` retain exact prior allocations when new eligible units receive a ticket discount. |
| `TKT-04` / `TKT-05` split & merge kip conservation | `split_ticket_quote` and `merge_ticket_quotes` transfer immutable `UnitAllocation` rows (including rounding remainders) without recalculating, rejecting empty selections, duplicates, unknown IDs, and moving all units (`SplitMovesAllUnits`). Across 5,000 seeded randomized property trials (up to 32 units, mixed inclusive/exclusive/group/unit tax policies, modifiers, voided units, fixed/percent discounts, 2-way and chained 3-way splits + re-merges), every single kip is conserved (`merged == original`). |
| `FIN-04` / `FIN-07` / `FIN-10` settlement, refund & shift ledger | `validate_settlement`, `plan_full_refund`, and `reconcile_shift_cash` enforce `pos.payment_tenders` and `pos.cash_movements` rules, authorized zero-total sales (zero tender rows), Blueprint §9.2's exact shift example (`500,000 + 3,250,000 + 100,000 - 50,000 - 250,000 = 3,550,000`; actual `3,500,000` -> `-50,000`), and 2,000 randomized settlement/refund/shift property trials. |
| `pos_application::finance` catalog & snapshot bridge | `expand_catalog_line_units` and `StoredTaxSnapshot::into_tax_policy` convert `CORE-04`/`OPS-01` `CatalogLine` and JSONB `tax_snapshot` objects directly into validated `pos-domain` inputs, failing closed on partial/corrupt tax metadata. |

## Changed files and contracts

- Rust domain & application: `server/crates/domain/Cargo.toml`, `server/crates/domain/src/lib.rs`, `server/crates/domain/src/money.rs`, `server/crates/domain/src/money/allocation.rs`, `server/crates/domain/src/money/settlement.rs`, `server/crates/domain/tests/fin01_money_properties.rs`, `server/crates/application/Cargo.toml`, `server/crates/application/src/lib.rs`, `server/crates/application/src/finance.rs`, `server/Cargo.lock` (workspace-internal dependency edges only; zero third-party crate updates)
- Contracts & migrations: none modified (`OpenAPI 3.1`, event envelope schema, and SQL migrations remain unchanged and verified compatible)
- Docs: `docs/adr/fin-01-money.md`, `docs/adr/README.md`, `docs/backlog.md`, `docs/qa/FIN-01.md`, `docs/qa/FIN-01-validation.txt`

## Original implementation validation

Full raw stdout/stderr transcript is in [FIN-01-validation.txt](FIN-01-validation.txt).

- `cargo fmt --manifest-path server/Cargo.toml --all -- --check` — PASS
- `cargo clippy --manifest-path server/Cargo.toml --workspace --all-targets --locked -- -D warnings` — PASS
- `cargo test --manifest-path server/Cargo.toml --workspace --locked` — PASS (26/26 non-DB unit & property tests: 8 `pos-domain` including 5,000 quote/split/merge + 2,000 settlement/refund/shift trials in 1.41s, 14 `pos-application`, 4 `pos-api`)
- `cargo build --manifest-path server/Cargo.toml --workspace --locked` — PASS
- `/tmp/pos-venv/bin/python tests/integration/foundation.py contracts` — PASS (OpenAPI 3.1 + 3 examples; event envelope schema + 5 valid / 12 invalid fixtures)
- `/tmp/pos-venv/bin/python tests/integration/foundation.py postgres` — PASS (PostgreSQL 17.12 live/ready/503/recovery)
- `/tmp/pos-venv/bin/python tests/integration/ops01_tickets_postgres.py` (PostgreSQL 17.12) — PASS (migration 024 bounds + upgrade + `ops01_tickets` ok in 12.89s)
- `chrono` absence check (`cargo tree ... --locked --all-features --target all`) — PASS
- `/tmp/pos-sec/osv-scanner` (`server/Cargo.lock`, 5 Flutter `pubspec.lock`, `tests/integration/requirements.txt`) — PASS (No issues found; `RUSTSEC-2026-0543` filtered per `server/osv-scanner.toml`)
- `/tmp/pos-sec/gitleaks git --redact --no-banner --log-opts=--all .` — PASS (no leaks)
- `git diff --check` — PASS

## Limitations and next eligible tasks

- Implementation commit SHA: `5605049bc2ad3a9fbdba2416eef3f9449d3ade3a` (`fin/fin-01`).
- No Flutter UI changes were made (per Owner's 2026-12-29 Backend-First directive); UI screenshots and physical device/printer evidence are not applicable to this pure Rust domain task.
- Skipped/not-run locally in this pass: `flutter analyze` / `flutter test` / iOS simulator build (covered by hosted CI on PR).
- OPS-03 becomes eligible after independent acceptance of OPS-01 and can run alongside FIN-01 review. OPS-02 requires OPS-01, FIN-01 and OPS-03. Backend sync and replay proceed with the OPS-04 dependency checks.
