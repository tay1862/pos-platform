# POS project progress

The [Master Blueprint v1.0](blueprint/POS_Master_Blueprint_v1.0.md) is the approved design. Its SHA-256 is `de8a31e415beffbbb9543bcf308c2e4b67f3a6749ef50c4f26db2e03336faa12`, identical to the owner's attached copy. The [backlog](backlog.md) records all 32 tasks, dependencies and acceptance criteria.

## GitHub and checked-out code

| Scope | Observed state |
|---|---|
| GitHub `main` at audit | `950fd0b528f6699bacf250fd42e870c3f83dc883`. Two of 32 tasks VERIFIED: FND-01 and FND-02. The gallery and its interactions use synthetic data. [GitHub main](https://github.com/tay1862/pos-platform/tree/950fd0b528f6699bacf250fd42e870c3f83dc883) |
| Combined development source reviewed | `b0b9ec0c64e5b91ee79cefe0f3d6fe9c2eb07749`, on the CORE-01 draft branch. It includes both Foundation software candidates and the migration layer. The original local FND-01 checkout was 10 commits behind GitHub main and is preserved. [CORE-01 PR](https://github.com/tay1862/pos-platform/pull/8) |
| Verified development source | The independent reviewer approved CORE-02 at `ce4756dc3413d707df3e8cf50333a8ebb5f6c544`. All four Foundation CI jobs passed on that source, stacked on verified CORE-01. [CORE-02 PR](https://github.com/tay1862/pos-platform/pull/9) · [Foundation CI](https://github.com/tay1862/pos-platform/actions/runs/52210881555) |
| Verified authorization | The independent reviewer approved CORE-03 at `360bf6d7b610df9ae7b516b3ec8c27d0c4b64946`. All four Foundation CI jobs passed. [CORE-03 PR](https://github.com/tay1862/pos-platform/pull/10) · [Foundation CI](https://github.com/tay1862/pos-platform/actions/runs/52258447381) |
| Verified catalog | The independent reviewer approved CORE-04 at `fc6ca76b8524e51ff20e8cec82b654ff28501879`. All four Foundation CI jobs passed at `1b58f29fbc3e0ec55598105a4d37b2932c2cac0a`, which adds the QA documentation to that source. [CORE-04 PR](https://github.com/tay1862/pos-platform/pull/11) · [Foundation CI](https://github.com/tay1862/pos-platform/actions/runs/52309646876) |
| Development task counts at this checkpoint | 6 VERIFIED, 3 REVIEW and 23 TODO. Pending physical evidence keeps Gate A open. |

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
| CORE-05 | REVIEW | Native Staff and Kitchen sign-in and Owner browser passkey and branch selection passed local integration checks. Native Owner, real device credentials and offline authorization remain open. [Evidence](qa/CORE-05.md) |
| OPS-01 onward | TODO | Operations, finance, management and release follow the dependency graph in the backlog. |

The combined app currently demonstrates the Lao-first gallery and synthetic local drafts, and the backend serves operational health probes over the verified database foundation. Operational tickets, payments, reports, and printer dispatch still require their designated implementation and acceptance tasks.

## Gates

- **Gate A** is open for physical speed, draft recovery and printer checks. The [owner’s sequencing decision](https://github.com/tay1862/pos-platform/issues/5#issuecomment-8120108241) permits dependency-eligible software work while the device and printer tests are consolidated. Pass results still require real hardware evidence.
- **Gates B–E** remain open. Staging requires its approved verification gates. Production requires the owner's release approval.
