# POS project progress

The [Master Blueprint v1.0](blueprint/POS_Master_Blueprint_v1.0.md) is the approved design. Its SHA-256 is `de8a31e415beffbbb9543bcf308c2e4b67f3a6749ef50c4f26db2e03336faa12`, identical to the owner's attached copy. The [backlog](backlog.md) records all 32 tasks, dependencies and acceptance criteria.

## B03 read recovery and connected locale rehearsal — 1 January 2027, 19:45 Laos

Development remains 11/32 VERIFIED, 4 REVIEW, 2 IN_PROGRESS, 15 TODO; main two tasks. In parallel on exact green PR118 (combined 5/5, 124 Back Office tests), Codex [PR119](https://github.com/tay1862/pos-platform/pull/119) `3d32604cf98a33b2e3ebddd88be90a95ef48d588` / tree `862216c2e3f57bec3647777fdfced62f8b4c1bf6` (5/5, 125 Back Office tests, immediate detail and independent reference read retry), and Dot [PR120](https://github.com/tay1862/pos-platform/pull/120) corrected `d570e8ffd3f87afa3bc1240e96692bf9d0d6a493` / tree `9753ab245b3e4dba7003a9dc94991b3ce8101ba9` (5/5, actual Lao/English/Thai/Lao representative controls, local draft retention and B11/B05 actual reads, no UI mutations). Independent static reviews found no confirmed remaining blocker; [cross-test evidence](https://github.com/tay1862/pos-platform/issues/13#issuecomment-8281285966). Current draft combines both exact parents, preserving application, widget and browser assertions byte-for-byte; combined hosted evidence pending. The locale rehearsal is not a comprehensive language or accessibility audit. No task promotion, physical evidence, or production.

## B04 read recovery and connected paging — 1 January 2027, 19:24 Laos

Development remains 11/32 VERIFIED, 4 REVIEW, 2 IN_PROGRESS, 15 TODO; main has two verified foundation tasks. In parallel on the exact reviewed PR115 base, Dot corrected [PR116](https://github.com/tay1862/pos-platform/pull/116) `71d225f375f8f711047d634d1c285f95b24dd494` / tree `94864a1e4a5b6da1be204d2c1d6ff40dfa1adfd8` (hosted 5/5, 124 Back Office tests including two immediate failure recovery cases), and Codex corrected [PR117](https://github.com/tay1862/pos-platform/pull/117) `35d6eb6777e4353cf35225db7e682f69a2a99a5f` / tree `40f7fc63500e8d826e40a107cf04066ebbd8c376` (hosted 5/5, connected browser exact category 25→1/group 5→1, draft reopening, unchanged synthetic server state). Independent static reviews found no remaining confirmed issue. [Cross-test evidence](https://github.com/tay1862/pos-platform/issues/13#issuecomment-8280926042). The current draft integrates both exact parents without application or scenario changes; combined hosted evidence pending. No field acceptance, task promotion or production.

## Owner Back Office integration checkpoint — 1 January 2027, 12:03 Laos

Development is **11/32 VERIFIED (34.4%), 4 REVIEW, 2 IN_PROGRESS, 15 TODO**. Main remains at two verified foundation tasks. This is reviewed development work, not production readiness.

- [B05 combined PR109](https://github.com/tay1862/pos-platform/pull/109), exact `079986892b428daa3da8abf5ca43605b5aab4b88` / tree `8e9b48ca5925c24e692d329da61264296b1364fe`: hosted 6/6; 30 design, 5 mobile, 113 Back Office. Actual disposable PostgreSQL/Chromium station inventory and saved category/product routing, lazy target-name reads, unchanged records/no UI writes.
- [B02 current-page route check PR110](https://github.com/tay1862/pos-platform/pull/110), exact `f5549e88fda409bc068c6e83ca55595251881a9e` / tree `0c66a8a28bfe237208613f9b10f7c00b5fee38f6`: hosted 5/5; 118 Back Office. Actual one route GET for loaded product names and destinations only, no per-item reads or UI writes. Local filtering is not global routing/sale readiness.
- [Owner navigation PR111](https://github.com/tay1862/pos-platform/pull/111), corrected exact `1f6b944018e048a5210547970c243ef9f2f4d76c` / tree `efab79a0f05fc2b92c8b86bf3ec54e908b3ddc59`: hosted 5/5; 117 Back Office. Actual section switching, local catalog draft and named filter retained and hidden interactive Catalog controls absent when away. This does not establish removal of all browser-native static form artifacts.

Current draft integrates the two green exact parents PR111 and PR110 with unchanged product/section implementation and tests. The connected browser explicitly returns to Catalog after inspecting Production routes using the new section control, then exercises the existing B02 checks. Combined exact PR112 `345e41e44646f3a298a9ddd2b232977b6f3a4899` / tree `1531f1a201fba5f2510dee851b3c2e1a89b177eb` passed Foundation and connected browser 5/5 (one standard infrastructure rerun). 122 Back Office tests and actual retained drafts/filters, populated routes and one-page inspection passed. [Coordination](https://github.com/tay1862/pos-platform/issues/13#issuecomment-8274471995). The new mixed-route browser-only rehearsal is pending hosted execution.

Connected catalog authoring and management lifecycle operations, full sync, FIN-03 reconciliation review, physical printers/phones, complete staging/UAT and production gates remain open. No deployment, live data or real money.

## Current management integration checkpoint — 1 January 2027, 09:03 Laos

Development remains at **11/32 VERIFIED (34.4%), 4 REVIEW, 2 IN_PROGRESS, 15 TODO**. This counts reviewed development tasks, not release readiness. Main retains the two verified foundation tasks. The current draft integrates two dependency-eligible MGT-03 read-only Owner Back Office slices:

- [B11 selected-branch settings PR104](https://github.com/tay1862/pos-platform/pull/104), exact `2bf47cf85b6109ba7289a1ccd696b7d0f8b42049`, tree `042d206f0d799a504db570b3cb98f5506026ccc5`: Foundation and real browser 5/5; 30 design, 5 mobile, 92 Back Office tests. Selected branch profile and settings are separate current GETs, not a transactional snapshot. [QA](qa/MGT-03-branch-settings-ui.md).
- [B07 register inventory PR105](https://github.com/tay1862/pos-platform/pull/105), exact `d7583f9cf4f9273bb3d330f0022c578cfc4f02d1`, tree `bb7e74147391c388fb54b541ad2336d75345840a`: Foundation, browser and image 6/6; 30 design, 5 mobile, 93 Back Office tests. Actual register GET/refresh, unchanged record; configured status is not a device or shift status. [QA](qa/MGT-03-register-inventory-ui.md).

Both use synthetic data, no mutations; independent static reviews found no confirmed remaining issue in their corrected individual trees. The integration retains separate panel identities, both read adapters and both browser assertion sequences. Combined runtime evidence is pending on the exact merged source; neither parent run verifies the merge. See [AI coordination](https://github.com/tay1862/pos-platform/issues/13#issuecomment-8270700297).

MGT-01 and MGT-03 are still IN_PROGRESS. Connected catalog configuration editing and management lifecycle operations, financial reconciliation/FIN-03 review, multi-device sync, physical printers/phones, full UAT and release gates remain incomplete. No production deployment or live-money test.

## FIN-02 independent acceptance — 31 December 2026, 06:21 Laos

Codex PR50 exact `22add1f9b07b4eebb847753c0a20dee4bac8a4d3`, tree `a6918cb9608a73f64763a8a840042a1e108f9219`, resolves the independently reproduced duplicate transfer recovery defect. Dot cross-tested exact source via fresh PostgreSQL17.12 full OPS, pinned contracts and strict Clippy; exact hosted Foundation and image CI 5/5. [Independent acceptance](https://github.com/tay1862/pos-platform/issues/13#issuecomment-8237813640). FIN-02 is VERIFIED on that backend source. FIN-03 is dependency-eligible and [Codex has claimed the isolated work](https://github.com/tay1862/pos-platform/issues/13#issuecomment-8237835424), not production. Unknown-outcome local FIN04 recovery and physical/release gates remain required.

## Latest local management checkpoint — 31 December 2026, 08:15 Laos

The stable Owner list now supports optional ID/name/SKU/effective branch price order; default UUID ascending and existing filters retained. Local first-page p95 for name/price sorting is 17.38/14.59 ms at 157 and 27.31/29.32 ms at 5,000 synthetic rows. Stable cursor ties, selected-branch price and pagination passed. [QA](qa/MGT-01-product-list-sort.md). Full five fresh native PostgreSQL suites, restored processes, strict/Rust52/contracts passed; separate static review no issue. Exact hosted CI and external runtime review pending.

PR71 ten concurrent read-only synthetic refresh p95 302.12/5,134.51 ms at 157/5,000 with exact JSON parity; configured image CI passed. PR69 Foundation iOS was cancelled, not a successful iOS build. MGT01/03 remain IN_PROGRESS; 11/32 VERIFIED reviewed development, no production deployment or phone/printer acceptance.

## Latest backend checkpoint — 31 December 2026, 08:05 Laos

[PR69](https://github.com/tay1862/pos-platform/pull/69) exact full snapshot projection equality at 157/5,000 synthetic rows, p95 80.89/803.21 ms vs PR68 baseline 475.31/10,284.90 ms. Full JSON bytes unchanged; native CORE04 3/3, OPS01/03 1/1, Rust52 strict/contracts and source/restored API/worker passed. PR67/68 exact hosted CI5/5. PR69 original image passed, Foundation queued at this checkpoint. [Local QA](qa/MGT-01-sales-snapshot-plan.md).

[PR70](https://github.com/tay1862/pos-platform/pull/70), exact `7c419c8861795400a822dcb0ecef708e86125479` / `1bde5383b57856e513b145ccc4fe586af4bbf414`, adds configured release image QA; native synthetic fixture verified API and worker PUBLISHED:1 and fresh CORE04 passed. Exact hosted [configured Docker test](https://github.com/tay1862/pos-platform/actions/runs/52874988664) passed. [QA](qa/backend-configured-image-smoke.md). No deployment.

Management reconciliation confirms employee-centric station assignments, branch onboarding/profile/settings, register/employee/device operations, baseline modules and narrow CATALOG policy, typed management audit details. MGT01/03 remain IN_PROGRESS: Back Office sorting, UI/cache/sync and full independent integration evidence are still required; separate entitlement/support and media retention policies remain unresolved. 11 reviewed development tasks VERIFIED, 4 REVIEW, 2 IN_PROGRESS, 15 TODO; main remains 2. Physical/release gates open.

## Latest catalog performance checkpoint — 31 December 2026, 07:42 Laos

[PR67](https://github.com/tay1862/pos-platform/pull/67), exact `87e7f1dc21d1600e9071080bf16b1f858017a60d` / `aa011f39eb72f90a8dfde9213eb2850fea025d37`, is stacked on [PR64](https://github.com/tay1862/pos-platform/pull/64) integrated product filters, reproducible benchmark PR65 and query/index PR66. Initial 5,000-row local category filter p95 was 2,004.87 ms broad and 1,776.33 ms selective; final comparable local p95 is 31.16 ms broad and 19.19 ms selective. This is synthetic sequential in-process backend evidence, not phone/network or production performance. [Before](qa/MGT-01-product-filter-benchmark.md) · [first plan](qa/MGT-01-product-filter-plan.md) · [final scope plan and verification](qa/MGT-01-product-scope-plan.md).

Full combined PR67 native five PostgreSQL suites, current logical restore and configured original/restored API/worker, Rust52 and strict contracts passed. Independent static review and the actual synthetic scoped-result parity tests showed equivalent original product authorization and unchanged mutation policy; exact hosted and independent runtime review of PR67 are pending. PR65 hosted 5/5; exact PR62/63/64 server/Flutter/security and image where applicable passed, iOS was cancelled (not passed). No production deployment, field speed or full MGT01 acceptance.

## Latest integrated backend checkpoint — 31 December 2026, 07:21 Laos

The latest combined **development** candidate is documented in [management integration QA](qa/integration-management-dec31.md), built from [draft PR62](https://github.com/tay1862/pos-platform/pull/62) and [draft PR63](https://github.com/tay1862/pos-platform/pull/63). Actual local integrated Rust52, five PostgreSQL suites, full synthetic restore and configured API/worker checks passed. Exact combined hosted CI/external review remain pending. The earlier published [draft PR61](https://github.com/tay1862/pos-platform/pull/61), exact head `d32fc9da1984057c15cca8b647f2c969a69301d9`, tree `0d8e74fca2c2e5f5118bdfcac260ffba5145bf2c`, added read-only DB media readiness QA on PR60 implementation. PR60 locked Rust52, native CORE04 3/3, configured API/worker and strict/contracts passed. PR61 fresh CORE04 and actual process smoke passed. PR56 and PR58–61 each exact hosted 5/5; PR57 exact hosted 4/4 and independently cross-tested normal configured API/worker process including all 30 synthetic notifications ([Codex QA](https://github.com/tay1862/pos-platform/issues/13#issuecomment-8238801192)). Full independent approval of the combined tree is still pending. Separate FIN-03 [PR55](https://github.com/tay1862/pos-platform/pull/55) has passed native tests, but review corrections remain outstanding and it is not integrated. Codex published the ordinary product-list search/filter slice PR63, independently locally retested; the integration contains that source. See [backend handoff and remaining gates](engineering/backend-handoff-dec31.md) and [Issue #13](https://github.com/tay1862/pos-platform/issues/13).

Across development branches, 11/32 tasks are VERIFIED on their independently reviewed sources, 4/32 REVIEW, 2/32 IN_PROGRESS, and 15/32 TODO. Main remains at two independently verified foundational tasks at the last observed main checkpoint. All release gates remain open; no staging/production cutover, physical printer/device acceptance, or real-money test is claimed. The owner’s sequencing decision allows eligible software work while physical tests are consolidated; it is not a test waiver.

## GitHub and checked-out code

| Scope | Observed state |
|---|---|
| GitHub `main` at audit | `950fd0b528f6699bacf250fd42e870c3f83dc883`. Two of 32 tasks VERIFIED: FND-01 and FND-02. The gallery and its interactions use synthetic data. [GitHub main](https://github.com/tay1862/pos-platform/tree/950fd0b528f6699bacf250fd42e870c3f83dc883) |
| Combined development source reviewed | `b0b9ec0c64e5b91ee79cefe0f3d6fe9c2eb07749`, on the CORE-01 draft branch. It includes both Foundation software candidates and the migration layer. The original local FND-01 checkout was 10 commits behind GitHub main and is preserved. [CORE-01 PR](https://github.com/tay1862/pos-platform/pull/8) |
| Verified development source | The independent reviewer approved CORE-02 at `ce4756dc3413d707df3e8cf50333a8ebb5f6c544`. All four Foundation CI jobs passed on that source, stacked on verified CORE-01. [CORE-02 PR](https://github.com/tay1862/pos-platform/pull/9) · [Foundation CI](https://github.com/tay1862/pos-platform/actions/runs/52210881555) |
| Verified authorization | The independent reviewer approved CORE-03 at `360bf6d7b610df9ae7b516b3ec8c27d0c4b64946`. All four Foundation CI jobs passed. [CORE-03 PR](https://github.com/tay1862/pos-platform/pull/10) · [Foundation CI](https://github.com/tay1862/pos-platform/actions/runs/52258447381) |
| Verified catalog | The independent reviewer approved CORE-04 at `fc6ca76b8524e51ff20e8cec82b654ff28501879`. All four Foundation CI jobs passed at `1b58f29fbc3e0ec55598105a4d37b2932c2cac0a`, which adds the QA documentation to that source. [CORE-04 PR](https://github.com/tay1862/pos-platform/pull/11) · [Foundation CI](https://github.com/tay1862/pos-platform/actions/runs/52309646876) |
| Development task counts across branches | 11 VERIFIED, 4 REVIEW, 2 IN_PROGRESS and 15 TODO. Pending physical evidence keeps Gate A open. |

| Task | Development status | What has been demonstrated |
|---|---|---|
| FND-01 | VERIFIED | Clean foundation builds and hosted GitHub Actions, including the iOS simulator. [Evidence](qa/FND-01.md) |
| FND-02 | VERIFIED | Shared Lao-first design system, interactive synthetic gallery and hosted builds/goldens. [Evidence](qa/FND-02.md) |
| FND-03 | REVIEW | Native Drift cache, 157/5,000 fixtures, search, drafts, and software regression checks. Linux regression passed 10 SQLite and four Drift cases. Required physical device p95 and force-stop/reopen remain pending. [Evidence](qa/FND-03.md) · [Device procedure](qa/FND-03-device-check.md) |
| FND-04 | REVIEW | Multilingual offline raster and diagnostic test build. Five Flutter raster regression tests passed on Linux. Actual M804 protocol, Android/iPhone transport, and physical slip tests or an approved validated fallback remain pending. [Evidence](qa/FND-04.md) |
| CORE-01 | VERIFIED | Seven SQLx migrations, 69 tables, and PostgreSQL evidence for clean install, upgrade, composite scope, RLS, history, rollback and restore. [Evidence](qa/CORE-01.md) |
| CORE-02 | VERIFIED | Independent review accepted the revised device PIN limits, auth-login privilege checks and current-scope PIN reset replays. PostgreSQL, Chromium, Caddy and hosted CI evidence passed. [Evidence](qa/CORE-02.md) |
| CORE-03 | VERIFIED | Independent review accepted current authority after lock waits, per-state mixed cancellation amounts, exact payload binding, membership epoch changes and native refresh corrections. [Evidence](qa/CORE-03.md) |
| CORE-04 | VERIFIED | Branch sales and Owner catalog management passed PostgreSQL and independent review. All four hosted jobs passed at the evidence commit, including the iOS simulator. [Evidence](qa/CORE-04.md) |
| CORE-05 | REVIEW | Owner logout corrections accepted. Native Owner, offline authorization and physical evidence remain open. [Review](https://github.com/tay1862/pos-platform/pull/12#issuecomment-8192801732) |
| OPS-01 | VERIFIED | Independent review accepted the corrected coherent ticket detail, label disambiguation and latest-change timestamp. [Review](https://github.com/tay1862/pos-platform/pull/15#issuecomment-8212025594) |
| FIN-01 | VERIFIED | Independent review accepted checked integer LAK, allocation and the correction suite on the finance branch. [Review](https://github.com/tay1862/pos-platform/pull/16#issuecomment-8212025327) |
| OPS-03 | VERIFIED | Independent review accepted unit-to-station routing, scoped inbox, versioned transitions and PostgreSQL outbox after validating the shared approval lock order and the Staff handoff. [Evidence](qa/OPS-03.md) |
| OPS-02 | VERIFIED on the reviewed backend source | Independent cross-test approved exact head 1cbafa7a26d396830144d43ffb921a6d9416d7a6, including PostgreSQL operations, exact quote conservation and rollback; hosted CI 4/4. [Evidence](qa/OPS-02.md) |
| FIN-02 | VERIFIED on reviewed backend PR50 | Checkout/receipt and duplicate-transfer durable review independently checked via native actual PG and exact hosted CI; FIN04 local unknown-outcome integration pending. [Evidence](qa/FIN-02.md) |
| FIN-03 | REVIEW, separate PR55 | Full refund/shift backend candidate passed native tests; independent corrections and exact hosted CI outstanding. No dependent task unlocked. |
| MGT-01 and MGT-03 | IN_PROGRESS | Bulk catalog, private media, product filters/sort, full snapshot, Owner business/store/employee/register/device/station/settings, baseline modules, narrow CATALOG policy and typed audit details have backend slices. UI, sync and remaining reviewed management policy still pending. |
| Later tasks | TODO | Sync, printing, reports, imports and release readiness follow dependency gates. |

The development branches demonstrate the Lao-first gallery, synthetic local drafts, scoped backend identity and catalog, named tickets and the independently reviewed kitchen workflow. Payment, production sync to devices, printer dispatch and reporting remain scheduled in the backlog.

## Gates

- **Gate A** is open for physical speed, draft recovery and printer checks. The [owner’s sequencing decision](https://github.com/tay1862/pos-platform/issues/5#issuecomment-8120108241) permits dependency-eligible software work while the device and printer tests are consolidated. Pass results still require real hardware evidence.
- **Gates B–E** remain open. Staging requires its approved verification gates. Production requires the owner's release approval.

### Combined B02/B03 enlarged Lao category labels (REVIEW)

The two independent UI-only slices were based on PR123 `6a883e95b0ae7018e73377c8354c923c7261d103`.

- Dot B03 PR124 `618ce9b10f7a7ad5c5ab596ce1b8bdd8f10199b9`: Foundation [53147131746](https://github.com/tay1862/pos-platform/actions/runs/53147131746) 4/4 and connected browser [53147131844](https://github.com/tay1862/pos-platform/actions/runs/53147131844) PASS; Flutter job `164577813239` confirms both 200% Lao 320/390 dp widget regressions and 127 Back Office tests, 30 design and 5 mobile tests. Browser job `164577813413` confirms existing ordinary connected journeys.
- Codex B02 PR125 `4374dc114c62096148f8b4780b6efe839ab0b8a1`: Foundation [53147179686](https://github.com/tay1862/pos-platform/actions/runs/53147179686) 4/4 after one Maven rate-limit retry, connected browser [53147179614](https://github.com/tay1862/pos-platform/actions/runs/53147179614) PASS; Flutter job `164580159485` confirms both actual font-loaded 200% Lao 320/390 dp tests and 127 Back Office tests, 30 design and 5 mobile tests. Browser job `164577963857` confirms existing normal-size journeys. B02 category query and B03 local draft selection remain unchanged outside layout.

The combined candidate preserves all six parent UI/test/QA blobs exactly. Independent static reviews found no confirmed concrete issue. Combined local Flutter runtime NOT_RUN; exact combined hosted results pending. Widget evidence does not establish physical iPhone, Android, Safari, OS text scaling, VoiceOver/TalkBack, full UX-02, MGT-01 acceptance or production readiness.
