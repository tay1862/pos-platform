# FND-03 supplemental physical-device QA runner (draft; not acceptance)

Base `b98109bac987aed66ea1fc31f0d435e14a439c2f` is the already-tested original unified candidate. This isolated review branch is a side-by-side diagnostic APK with Android application ID `com.kanghanvalley.pos_mobile.qa_runner`, label Kanghan QA Runner, distinct private synthetic cache. Never replace or uninstall an existing POS or the earlier FND-03 app. Do not merge the diagnostic app ID or temporary draft-only workflow gate into the product branch. No credentials, sales, network API or printer writes.

## Reproducible search workload

QA timing sheet offers **Run 120 automated searches** for the selected 157- or 5,000-product fixture. Twelve deterministic rounds cover Lao, Thai, English, exact mixed-case SKU, blank and zero-match queries. Each case queries the native Sales store, verifies the expected count and renders the result grid before the next case. The run reports raw microseconds, p50/p95/p99 and actual/expected sample count separately from manual timings.

The run stops if the Sales route is covered, the Sales workspace is hidden, the app leaves the foreground, or the operator selects **Stop automated searches**. The query and framework frame each have a three-second deadline. A late result cannot count or update Sales after cancellation. The operator’s search and filter remain in place underneath the temporary benchmark results, so stopping requires no restore query and does not change the draft. An interrupted run is reported as incomplete with its previously recorded samples. Raw export is clipboard-only.

The measurement starts before the programmatic query and ends at Flutter’s framework post-frame callback. Physical input latency and the time until pixels are visible require separate measurement. Run one sequence per fixture in release mode on the same identified Android device. Neither an emulator nor cloud SQLite result establishes device acceptance. Verify actual human taps and modifier selection, screenshot/save exact synthetic draft, force-stop and reopen without uninstall/clear storage, recheck target/quantity/modifier/total. Independently profile full warm Sales entry from navigation to visible catalog (the existing cached-open timer starts inside initialization, not full navigation). Record OS, model, build hashes, raw reports, thermal/power conditions, repeated samples, errors. Targets p95 <=100 ms search/tap, warm usable catalog <=1 s. Separate FND-04 physical printer gate.

## Validation plan

Hosted draft CI will enforce existing lockfile, capture formatter output, analyze, run real native tests including expected counts for all 240 cases (not measured phone frames), benchmark helper negative/partial tests, and normal app QA sheet widget entrypoint. Build side-by-side test-signed release APK and verify exact checksum and signer only if software tests pass. Full Foundation intentionally does not rerun on this supplementary diagnostic branch; it is not accepted/source for production. Full normal workflows must be restored before any product merge and hardware evidence remains NOT_RUN.


## Bootstrap result, 13:33 Laos

[Run 52068740127](https://github.com/tay1862/pos-platform/actions/runs/52068740127) SUCCESS exact b9534a4bfc69def7f05e3242d4c1c9479b46a290. Analyzer clean; nine actual Flutter tests passed, including all 240 fixture search counts on a native SQLite store, sequential stop/partial export, QA timing sheet visible at normal entrypoint, restored draft, compact grid, probe statistics. Android QA runner release-mode APK built (61.4 MB) and CI signature verification passed. Formatting changed three files; private review artifact17959538173 SHA256 `93b82bb87af9b1da8e8ce02933fdd01ecb6e7bb1a81d3146b7ffd6fde9f84955` retrieved and checksum verified. Retained exact three formatter output blobs; lockfile unchanged. Restore strict format check and rebuild from exact source before delivering side-by-side diagnostic. No physical device test yet, no task acceptance.

## Independent review remediation bootstrap

Codex supplied the seven-file patch with SHA-256 `d226f298fee9ce38b2a8f763cd0132c6321720be28f7b570bb1251158b10f09b`. Dot independently verified all original seven blob hashes against the exact draft head and the patch hash. The local patch applied without whitespace errors; Flutter SDK is unavailable locally. Hosted QA revalidation adds shared design-system tests for the new optional route observer. This bootstrap captures actual formatter output before testing; if any source differs, retain formatter changes and restore strict no-change checks before considering a replacement APK. Physical testing remains NOT_RUN. No production or product merge.
