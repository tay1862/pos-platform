# FND-02 · Shared Flutter design system and gallery

**Status** VERIFIED for the FND-02 design-system and interactive-gallery task only. Exact tested source `17b5c215b2df852785bd91773ac6b102410f70c4`. See final acceptance below; the preceding sections retain historical findings and incomplete test attempts. Device and production QA remain separate, unverified gates.

**Branch** `foundation/fnd-02`. The implementation is `4de3d0bab3711eac4c250fc00c3bfb56bad272bd`. The preceding commit `3f3d9804336e44b6e3a710fbeec70658a93b2133` is the rendered and tested Dart code. The final implementation commit adds only the OFL notice asset declarations. The handoff commit adds this evidence record.

**Dependency** FND-01 is VERIFIED at `dbd93fb7cf47cc5a460a3e7f4442247272935857`. The isolated branch started clean at that exact commit. The accepted run covered Rust/PostgreSQL, Android/web, iOS simulator, and security. [FND-01 acceptance](FND-01.md), [accepted Foundation CI run](https://github.com/tay1862/pos-platform/actions/runs/52041148901).

**Traceability** Blueprint §§3–4, ADR-01/02/03/04/14, and gallery-level evidence for R-01, R-04, R-05, R-07–R-13 and UX-01–UX-03. Domain, API, physical hardware, usability and performance tests have their own tasks.

## Original review submission

The evidence below covers the original submission. See the remediation record at the end for the latest changes and results.

## Implementation

- `packages/design_system/lib` holds the theme and design tokens, shared components, role and responsive navigation, and synthetic previews. Sales supports menu search, filters, grid/list, modifiers, an in-memory cart, and named ticket picking. Kitchen sample jobs move between waiting, preparing and ready. Owner and Back Office include the sample dashboard, catalog search/filter/sort/selection/pagination, and operations cues.
- `packages/localization` supplies Lao-first copy and locale-aware LAK formatting, with English and Thai. The shared package carries Inter, Noto Sans Lao, Noto Sans Thai, their OFL notices, and six photograph credits and licenses in [the asset notice](../../packages/design_system/assets/menu/README.txt). The Lucide dependency is pinned in all relevant lockfiles.
- `apps/mobile` and `apps/backoffice` load the actual gallery in their normal Flutter entry points. The gallery settings expose role, language, theme, reduced motion, loading, empty, error, stale and permission-denied previews.
- `packages/design_system/test` contains interaction, theme, accessibility and golden checks. Both app test directories have an entry-point smoke test. `.github/workflows/foundation.yml` includes the shared package in the existing Flutter checks and bundles the web renderer in the release output. `docs/engineering/development.md` documents the corresponding local commands.

The sample registry includes lightweight presentations for later product screens. In particular, authentication, activation, import and some administration or financial screens have preview notices, sample fields or generic selection/confirmation cards. They do not constitute full product flows. State changes are in memory and explicitly use synthetic records. This commit changes neither contracts nor migrations.

For the exact file list, run `git diff --name-status dbd93fb7cf47cc5a460a3e7f4442247272935857..4de3d0bab3711eac4c250fc00c3bfb56bad272bd`. The local evidence directory includes this list and the final handoff changes.

## Verification

In the command table, `$evidence` is the absolute path to the sibling `fnd02-evidence` directory. Used the official Linux Flutter 3.50.4 distribution, framework `fd84ba6db8` and its bundled Dart 3.14.4. The downloaded archive passed the checksum in the official release manifest.

| Command | Result and evidence |
|---|---|
| `dart format --output=none --set-exit-if-changed packages/localization/lib` | Passed. |
| In `packages/design_system`, `apps/mobile` and `apps/backoffice`: `flutter --suppress-analytics pub get --enforce-lockfile --offline`, `dart format --output=none --set-exit-if-changed lib test`, `flutter --suppress-analytics analyze --no-pub`, `flutter --suppress-analytics test --no-pub --reporter expanded` | Passed. Three analyzer runs reported no issues. All 11 shared tests and both one-test app suites passed. See `final-static-and-app-checks.txt` and `shared-tests-final.txt`. Design system tests cover Lao default plus Thai and English, cart state retention, desktop catalog controls, keyboard focus, labeled and 48 dp touch targets, 200% text at 320 dp and 1024 dp, a non-financial Kitchen flow, three Lao raster goldens, payment-preview guards, and WCAG AA color pairs in all ten brand and brightness combinations. Each app has one smoke test. |
| `flutter --suppress-analytics test --no-pub --update-goldens --reporter expanded` in `packages/design_system` | Passed, 11 tests. The three baselines use the actual Flutter widget renderer, loaded fonts and product images. |
| `flutter --suppress-analytics build bundle --release --no-pub` in `apps/mobile` | Passed. The final run also used `--asset-dir "$evidence/mobile-flutter-assets"` and verified all three packaged OFL notices. See `mobile-license-assets-verified.txt`. This command is distinct from APK packaging. |
| `flutter --suppress-analytics build web --release --no-pub --no-web-resources-cdn --output "$evidence/backoffice-web-final"` in `apps/backoffice` | Passed. The locally served release passed Chromium checks at 1440 × 900 and 390 × 844. All three packaged OFL notices were present. See `web-build-final-licensed.txt` and `web-render-verified.txt`. |
| `flutter build apk --release --no-pub` in `apps/mobile` | APK unverified. The first two attempts failed with a network error fetching the pinned Gradle distribution. The distribution then passed its pinned SHA-256 check and was seeded locally. A diagnostic `timeout 150 gradle --no-daemon --info :app:assembleRelease` reached Gradle plugin resolution but timed out with exit 124. Automatic review declined to continue a separate cached APK attempt because the subprocess triggered an external Google Analytics request with an unverified payload. There is no APK in the expected output directory. |
| `flutter build ios --simulator --debug --no-codesign --no-pub` | Unrun. This Linux computer has no Xcode/iOS simulator. FND-01’s iOS simulator run covers the base commit only. |

### Rendered evidence

- [Lao mobile Sales, 390 × 844 Flutter golden](../../packages/design_system/test/goldens/sell-lo-phone.png)
- [Lao desktop Back Office, 1440 × 900 Flutter golden](../../packages/design_system/test/goldens/backoffice-lo-desktop.png)
- [Lao desktop catalog, 1440 × 900 Flutter golden](../../packages/design_system/test/goldens/catalog-lo-desktop.png)

Chromium 151.0.7922.34 ran `python3 ../fnd02-evidence/render-web.py ../fnd02-evidence/backoffice-web-final` against the compiled Back Office release on a loopback server. It navigated through the Lao overview and catalog at both widths and captured four screenshots. The harness rejects requests outside the local gallery origin. The corrected run observed no external requests or uncaught page errors.

Raw logs, including earlier unsuccessful attempts, are kept in the sibling `fnd02-evidence` directory on the selected computer. The initial runs exposed pre-extraction Material localization delegates, missing icon fonts in the first goldens, a 200% text-scale cart overflow, and missing Lao glyphs in inherited catalog headers. The last finding came from reading the Chromium render and led to the bundled font being applied to inherited styles. Automatic review cut off an earlier combined validation when it detected an external analytics request. The final CLI checks explicitly suppressed analytics.

### Pending acceptance

Physical Android/iPhone, VoiceOver, TalkBack and printer behavior require external device review. Native-language approval of the Lao wording remains an owner review item. This task does not assert UX-04 profiling, UX-05 usability, FND-04 printer compatibility, or end-to-end business verification. No GitHub Actions, publication, or deployment was started for this branch.

## Independent review remediation

**Status** REVIEW. Started from the clean local handoff at `52bb792fdae5cc054abc709f82b81db0dbf820a2` on `foundation/fnd-02`. The accepted FND-01 base remains `dbd93fb7cf47cc5a460a3e7f4442247272935857`.

The owner approved a compact visual refinement after reviewing the rendered Sales and catalog views. Shared `PosCompact` tokens reduce typography, glyphs, strokes and spacing without reducing the 48 dp interaction floor or suppressing OS text scaling. Sales shows a 3 × 4 grid of 12 equally sized synthetic products at 390 × 844. Images use consistent card crops and related product variants reuse six reference photos. The Photo credits action displays the authors, licenses and crop/reuse notes. The desktop catalog has compact 48–52 dp rows. Large text switches the table to a list and gives phone cards room to expand and scroll.

| Blueprint pages | Implemented preview |
| --- | --- |
| A01–A06 | Entry and language choices, owner sign-in/sign-up, sample password and recovery verification, passkey/MFA states, business setup, assigned role and store/station, code/QR invite, expired/reused invite and masked PIN with local lockout. |
| S01–S06 | Compact sale grid, modifiers, cart and named picker, ticket search/status/age/grid, separate payment and production status, item totals by round and add-order draft targets. |
| S07–S12 | Rename with version context, separate merge source and target, whole-unit split with amounts left and moved, started/awaiting-approval cancellation, ready handoff and sync retry/conflict states. |
| K01–K04 | Assigned station inbox and timer, individual job selection and cancelled units, preparing/ready/recall, station settings and visual fallback for notification sound. No financial content in the Kitchen workspace. |
| F01–F09 | Unpaid bill and print preview, cash/transfer/mixed validation, sample receipt completion/unknown-outcome warning, access-gated receipt search and COPY audit, refund to original tenders with reason, register opening/cash movement/count/variance. |
| P01–P04 | Last-seen printer list and dispatcher, transport/paper width and test-slip preview, route and fallback, pending/failed/accepted/unknown queue with reviewed COPY. |
| O01–O06 | Branch/date dashboard and visible trend values, tickets and Sale draft handoff, live operational examples, distinct reports by date/branch and breakdown, exact approval target/version, workspace switch that retains Owner identity. |
| B01–B14 | Overview, station-filtered catalog and image/category/modifier/routing/archive editor, category and station administration, employee scopes, device binding/revocation, printer routing and queue, sample CSV mapping and validation, filtered reports/transactions, business settings and activity, entitlement display and backup/export information. |

All screen actions are synthetic. Existing FAQ-level detail previews remain lightweight where the later product screens require business APIs or physical hardware. The gallery illustrates selected states without session enrollment, transactions, printer transport, filesystem import or physical QR scanning. Draft and page state are isolated by role identity and workspace. Denied receipt access exposes no receipt rows. Offline state keeps drafts and history accessible and disables financial and privileged confirmation, including when opening a nested sheet.

### Checks and evidence

Use the official Flutter 3.50.4 / Dart 3.14.4 SDK and the locked workspace dependencies. The remediation uses `flutter --suppress-analytics config --no-analytics`, `dart --disable-analytics` and the Flutter suppression flag. The CI configuration also sets analytics suppression for its Flutter and Dart subprocesses and adds the shared package lockfile to the existing security scan.

The remediation transcripts are in the sibling `fnd02-remediation-evidence` directory. Early runs show caught layout, semantic and test-driver regressions. A concurrent test compile failed with a heap allocation error. The subsequent package suite was run serially with a fresh generated test cache.

- [Lao compact mobile Sales](../../packages/design_system/test/goldens/sell-lo-phone.png)
- [Lao compact desktop catalog](../../packages/design_system/test/goldens/catalog-lo-desktop.png)
- [Staff receipts granted](../../packages/design_system/test/goldens/staff-receipts-granted-en.png) and [denied](../../packages/design_system/test/goldens/staff-receipts-denied-en.png)
- [Owner sign-in](../../packages/design_system/test/goldens/owner-sign-in-en.png), [reports](../../packages/design_system/test/goldens/owner-reports-en.png), [refund](../../packages/design_system/test/goldens/owner-refund-en.png) and [print queue](../../packages/design_system/test/goldens/owner-print-queue-en.png)
- [Back Office import mapping](../../packages/design_system/test/goldens/backoffice-import-mapping-en.png)

Independent native-language acceptance, TalkBack, VoiceOver and physical device checks remain open. The earlier automatic review block on continuing the local Android build is unchanged and the denied operation was not retried. Android packaging and iOS simulation are pending the authorized hosted CI. No workflow was dispatched.

### Dot continuation after quota interruption (27 December 2026)

The Codex remediation commit `7cd61c20878330a11403180ae45ac748c363bfb5` and uncommitted QA report were recovered from the private verified checkpoint archive (SHA-256 `83bd93a82fc1652fcc9f08fd945e3fbdcf0687f8b84293b72c2bc928a1e3a497`) after the cloud workspace restarted. The Blueprint SHA-256 remains `de8a31e415beffbbb9543bcf308c2e4b67f3a6749ef50c4f26db2e03336faa12`. The previous complete shared suite was 26 passed/1 failed (split/merge); the most recent partial transcript confirmed the compact grid and split/merge passed but was interrupted before a final suite result. Both app entry-point test logs passed; the source commit's mobile asset bundle and earlier web output succeeded. Do not treat incomplete transcripts as completed tests.

Independent code inspection identified a repeated ticket-selection issue: after selecting ticket A from Tickets and changing the cart target to ticket B, another explicit Add order action for A had the same string as the original request and was ignored. The gallery now treats each action as a distinct request, preserves the cart and uses stable sample ticket IDs. The picker now includes Takeaway as in the Open Tickets list and filters on the short ID as well as name. The tablet's inline cart opens the picker directly instead of a redundant cart sheet. Two regression widget tests exercise the actual gallery navigation and tablet inline cart. These remain synthetic UI examples; business mutations belong to later tasks.

`git diff --check` passed. The restored computer no longer contains the pinned Flutter installation; the official Linux release manifest and archive endpoints returned HTTP 404 during retrieval. No alternative SDK version was substituted, and no denied Android analytics operation was retried. The new tests, Dart format/analyzer, exact web and Android/iOS builds are pending the already authorized private hosted CI. FND-02 remains REVIEW; do not mark VERIFIED solely from this source change or screenshot.

## Final gallery acceptance — 27 December 2026

**VERIFIED (gallery scope)**. Independent source review, remediation, owner-directed compact visual refinement, actual Flutter golden inspection and final hosted build/test evidence fulfill Blueprint FND-02. The owner reviewed the rendered compact UI and requested continuation. This is not acceptance of a real business workflow, accessibility on physical phones, or a production app.

**Exact source:** `17b5c215b2df852785bd91773ac6b102410f70c4` on `foundation/fnd-02`, clean when pushed, 61 changed files vs verified FND-01 `dbd93fb7cf47cc5a460a3e7f4442247272935857`. Blueprint source SHA-256 remained `de8a31e415beffbbb9543bcf308c2e4b67f3a6749ef50c4f26db2e03336faa12`. The following results supersede historical PENDING entries in the original report.

[Foundation CI run 52055309490](https://github.com/tay1862/pos-platform/actions/runs/52055309490), completed SUCCESS: 4/4 jobs. Checked actual logs and artifact metadata, not just workflow configuration.

| Job and actual commands | Recorded result |
| --- | --- |
| [Flutter Linux](https://github.com/tay1862/pos-platform/actions/runs/52055309490/job/160955647392): locked `flutter pub get`, `dart format --output=none --set-exit-if-changed`, `flutter analyze --no-pub`, `flutter test --no-pub` in shared design system and both apps (analytics suppressed) | 30 shared widget/golden tests + 1 mobile + 1 Back Office = 32 passed, zero failed. Formatting zero changes; all three analyzers no issues. The 3×4 compact grid, receipt grants/revocation, role-local draft isolation, 320 dp/200% text, accessibility semantics, contrast, offline confirmations, split/merge, repeated ticket targeting and tablet picker tests passed. All 7 golden test cases passed. |
| Same job: `flutter build apk --release --no-pub` and `flutter build web --release --no-pub --no-web-resources-cdn` | Android release-mode **test** APK 53.8 MB; Back Office Web built; committed configuration preserved. This APK is not a signed production release. |
| [iOS simulator](https://github.com/tay1862/pos-platform/actions/runs/52055309490/job/160955647082): Xcode 26.3, `flutter build ios --simulator --debug --no-codesign --no-pub` | Built `build/ios/iphonesimulator/Runner.app`. Simulator compilation, not physical iPhone installation or end-to-end use. |
| [Rust/contracts](https://github.com/tay1862/pos-platform/actions/runs/52055309490/job/160955647396): Rust format/clippy/test/build, hash-locked contracts and PostgreSQL probe | Passed; PostgreSQL 17.12, probe role lacks SUPERUSER/BYPASSRLS, readiness 200 → 503 → 200; liveness 200; OpenAPI/response/event valid and invalid fixtures passed. Only foundation backend scope, not later modules. |
| [Security](https://github.com/tay1862/pos-platform/actions/runs/52055309490/job/160955647352): pinned Gitleaks and OSV Scanner including shared design system lockfile | No leaks and no dependency issues found in this run. Not comprehensive security certification. |

Test artifact [foundation-test-builds](https://github.com/tay1862/pos-platform/actions/runs/52055309490/artifacts/17954531316), ID 17954531316, 43,620,062 bytes, SHA-256 `8c77be2cea8ec898b4f60dc783d6b495c2e11ddeb5dc4a36c87f76493705ccef`; artifact's recorded head SHA matches exact tested source. The real rendered Lao Sales golden shows 12 equal 3×4 product cards at 390×844 and the desktop golden demonstrates compact type/table rows; subsequent Dart changes left those baselines unchanged and the final golden suite passed. No mock image generation substituted for Flutter rendering.

**Remaining gates:** FND-03 implements real cached catalog/durable drafts and must measure release-mode device performance; FND-04 must verify actual M804 transport/physical slips or obtain owner-approved validated alternative. Native VoiceOver/TalkBack, physical Android/iPhone, complete native-language UAT, real transactions, real-time multi-device sync, operational printer behavior, and production UX/performance remain unverified and belong to the subsequent relevant QA/implementation gates. No deployment, money collection, real staff or restaurant data used. FND-02 VERIFIED refers only to the shared design system and synthetic interactive gallery, not UX-04/UX-05, R-01/R-04 end-to-end or Gate A overall.
