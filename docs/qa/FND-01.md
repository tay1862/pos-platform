# FND-01 verification

**Status REVIEW** · **2026-12-27** · **Branch `foundation/fnd-01`**

Tested implementation commit `90b9344c2a45912ef22013c01d36e3df64a52dd3`. The verification checkout was created with `git clone --no-local` from the local repository. The following documentation update records the evidence.

## Scope and dependencies

FND-01 has no prerequisites and was the only assigned task. This is build and infrastructure evidence for the foundations of **R-01** and **R-14**, Blueprint §12.1 operational probes, §14 FND-01 and §15.2 CI. Product tests **E2E-01**, **UX-01**, **SEC-01** and **REC-01** require later implementation and their own evidence. The blueprint is copied byte-for-byte and the AGENTS instructions, all 32 backlog rows and all 14 ADR decisions match it. The dependency graph check found FND-01 as its sole root and found no cycles.

## Implementation and changed files

| Files | Result |
|---|---|
| `AGENTS.md`, `README.md`, `docs/blueprint/`, `docs/backlog.md`, `docs/adr/`, `docs/engineering/`, `docs/runbooks/`, `docs/qa/` | Canonical blueprint, instructions, backlog, decision register, architecture and development guides, local runbook and evidence |
| `apps/mobile/`, `apps/backoffice/`, `packages/` | One Flutter Android/iOS bootstrap and a separate Flutter Web bootstrap, widget tests, native harnesses and reserved shared package paths |
| `rust-toolchain.toml`, `server/`, `deploy/compose/` | Rust workspace and operational probes, a digest-pinned local database, and a limited synthetic probe role |
| `contracts/`, `tests/integration/` | OpenAPI 3.1 health operations, v1 event envelope schema, hash-locked validators and real-database smoke checks |
| `.flutter-version`, `.github/workflows/foundation.yml`, `.gitignore`, reserved `deploy/` and `tests/` paths | Toolchain and CI wiring, artifact exclusions and blueprint directory boundaries |

Use `git diff-tree --root --no-commit-id --name-status -r 90b9344c2a45912ef22013c01d36e3df64a52dd3` for the exact implementation file list. Both probes expose only health and a request ID. The readiness probe queries PostgreSQL and returns the documented transient-error envelope when it cannot connect. The local SQL script provisions a probe login. Product migrations and RLS belong to CORE-01.

## Executed checks

The [validation transcript](FND-01-validation.txt) records the commands and selected console output. Versions used were Flutter 3.50.4 with Dart 3.14.4, Rust 1.101.0, PostgreSQL 17.12, Docker Engine 29.9.2 and Compose 2.40.3 on Debian Linux, and Temurin JDK 21.0.13.1+2 with Android SDK Platform 36, Build Tools 36.1.0, NDK 28.2.13676358 and Gradle 9.5.0.

| Check | Actual result |
|---|---|
| Rust formatting, Clippy, tests and build with the lockfile | PASS. One API unit test passed and all five workspace crates built. |
| OpenAPI 3.1 and JSON Schema | PASS. Three health response examples, a valid v1 event and four invalid event cases checked. |
| Real PostgreSQL in Docker Compose | PASS. The probe login lacked SUPERUSER and BYPASSRLS. Liveness held HTTP 200 through an outage. Readiness returned 200, 503 and 200 across startup, stop and restart. The isolated volume was removed. |
| Mobile and Back Office locked pub resolution, formatting, analysis and widget tests | PASS. Both analyzers reported zero issues and one bootstrap widget test passed in each app. |
| Flutter Web release build | PASS. Static `index.html` and `main.dart.js` were produced. |
| Flutter Android release-mode APK | PASS. The 32.7 MB APK used the development debug key and passed `apksigner verify`. SHA-256 `cc9b0bcf57d8dfef1867849263e1281d1a1365000e8ddad06b4fb46175b3eea4`. |
| Workflow lint, dependency scan and Git-history secret scan | PASS locally. actionlint accepted the workflow. OSV-Scanner reported zero issues in the four scanned lockfiles. Gitleaks reported zero leaks. |
| iOS simulator compile and hosted GitHub Actions | PENDING. This is a Linux workspace without Xcode and the local repository has no GitHub remote. The workflow defines the macOS/Xcode simulator job. |

## Limitations and review

- Local disk limits interrupted the initial Flutter SDK extraction, concurrent verification, and Android build dependencies and packaging. The run used the exact Flutter release tag, a smaller official PostgreSQL image, serialized the larger checks, and put the Android NDK and build intermediates on temporary memory-backed storage. The finished APK is saved in the repository’s ignored build output.
- Android setup initially hit an unavailable Java compiler and proxy TLS trust failures. Validation used the full pinned Temurin JDK and the environment’s trusted Java CA bundle. The Flutter analyzer’s Material import deprecation was resolved with the maintained Flutter Material UI package. The PostgreSQL test harness now keeps its loopback port stable across restart.
- This task used synthetic setup data. Android evidence covers build and APK signature integrity. The iOS simulator and hosted CI remain pending. Printer, physical devices, performance, business behavior and product security gates remain assigned to later tasks.
- FND-01 is in REVIEW. Following review, FND-02 and FND-04 are the next Phase 0 tasks under the blueprint. FND-03 depends on FND-02. Production deployment requires owner approval.
