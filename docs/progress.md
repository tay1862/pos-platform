# POS project progress

The [Master Blueprint v1.0](blueprint/POS_Master_Blueprint_v1.0.md) is the approved design. Its SHA-256 is `de8a31e415beffbbb9543bcf308c2e4b67f3a6749ef50c4f26db2e03336faa12`, identical to the owner's attached copy. The [backlog](backlog.md) records all 32 tasks, dependencies and acceptance criteria.

## GitHub and checked-out code

| Scope | Observed state |
|---|---|
| GitHub `main` at audit | `950fd0b528f6699bacf250fd42e870c3f83dc883`. Two of 32 tasks VERIFIED: FND-01 and FND-02. The gallery and its interactions use synthetic data. [GitHub main](https://github.com/tay1862/pos-platform/tree/950fd0b528f6699bacf250fd42e870c3f83dc883) |
| Combined development source reviewed | `b0b9ec0c64e5b91ee79cefe0f3d6fe9c2eb07749`, on the CORE-01 draft branch. It includes both Foundation software candidates and the migration layer. The original local FND-01 checkout was 10 commits behind GitHub main and is preserved. [CORE-01 PR](https://github.com/tay1862/pos-platform/pull/8) |
| Active development | `core/core-02`, stacked on the verified CORE-01 branch. The recovery source and the Foundation documentation checkpoint passed all four Foundation CI jobs. The Employee PIN revision also passed all four jobs. The current candidate adds real Chromium evidence for passkeys, cookies and the trusted proxy boundary. [CORE-02 PR](https://github.com/tay1862/pos-platform/pull/9) |
| Development task counts at this checkpoint | 3 VERIFIED, 3 REVIEW, and 26 TODO. Pending physical evidence keeps Gate A open. |

| Task | Development status | What has been demonstrated |
|---|---|---|
| FND-01 | VERIFIED | Clean foundation builds and hosted GitHub Actions, including the iOS simulator. [Evidence](qa/FND-01.md) |
| FND-02 | VERIFIED | Shared Lao-first design system, interactive synthetic gallery and hosted builds/goldens. [Evidence](qa/FND-02.md) |
| FND-03 | REVIEW | Native Drift cache, 157/5,000 fixtures, search, drafts, and software regression checks. Linux regression passed 10 SQLite and four Drift cases. Required physical device p95 and force-stop/reopen remain pending. [Evidence](qa/FND-03.md) · [Device procedure](qa/FND-03-device-check.md) |
| FND-04 | REVIEW | Multilingual offline raster and diagnostic test build. Five Flutter raster regression tests passed on Linux. Actual M804 protocol, Android/iPhone transport, and physical slip tests or an approved validated fallback remain pending. [Evidence](qa/FND-04.md) |
| CORE-01 | VERIFIED | Seven SQLx migrations, 69 tables, and PostgreSQL evidence for clean install, upgrade, composite scope, RLS, history, rollback and restore. [Evidence](qa/CORE-01.md) |
| CORE-02 | REVIEW | Local PostgreSQL tests passed for Owner enrollment, passkey sign-in, cookies and scope, recovery, native activation and PIN enrollment, secure rotation, Owner PIN reset and device revocation. A real Chromium run verified the loopback HTTPS boundary and separate proxy client rate buckets. Independent security review is pending. [Evidence](qa/CORE-02.md) |
| CORE-03 onward | TODO | CORE-03 depends on CORE-02 acceptance. Catalog, operations, finance, management and release follow the dependency graph in the backlog. |

The combined app currently demonstrates the Lao-first gallery and synthetic local drafts, and the backend serves operational health probes over the verified database foundation. Operational tickets, payments, reports, and printer dispatch still require their designated implementation and acceptance tasks.

## Gates

- **Gate A** is open for physical speed, draft recovery and printer checks. The [owner’s sequencing decision](https://github.com/tay1862/pos-platform/issues/5#issuecomment-8120108241) permits dependency-eligible software work while the device and printer tests are consolidated. Pass results still require real hardware evidence.
- **Gates B–E** remain open. Staging requires its approved verification gates. Production requires the owner's release approval.
