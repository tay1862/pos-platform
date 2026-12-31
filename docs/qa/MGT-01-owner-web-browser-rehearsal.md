# Owner web business selector — hosted real-backend rehearsal

Test-only follow-up to PR74 exact `e5a2db333143c6b59154ea9947eee377aa239c37`. The existing compiled connected Owner web is served on the existing disposable HTTPS browser fixture only when `POS_TEST_OWNER_WEB_DIST` is set. The normal original browser fixture remains default. The optional scenario creates a named synthetic business using the documented normal API in the disposable database, opens the real compiled web UI, verifies its business and selected-business branch reads reach the actual API, uses the visible business and branch web controls, and verifies the final selected branch using the existing identity endpoint. Neither production code nor any existing security policy, session mechanism, real data or release setting is changed. This is not the completed B02 table.

The standalone GitHub Actions workflow uses the pinned Flutter, Node and Rust/PostgreSQL setup, compiles the connected web, and runs the existing browser test with the optional rehearsal. Docker, browser processes, and test data are disposable. No deployment or distribution step.

## Actual local evidence at draft time

- PR74 actual local Flutter 10/10, analyze clean, connected web build pass (see its QA report). This is separate from the new real-backend rehearsal.
- `node --check tests/integration/core02_browser.mjs` passed; workflow YAML parsed; `git diff --check` passed.
- Local pinned Rust and PostgreSQL 17.12 installed; normal backend `cargo build --locked -p pos-api` passed and fresh disposable PostgreSQL reported 170012. The changed Rust browser test also compiled with `cargo test --locked -p pos-api --test owner_browser --no-run` (PASS). Local Chromium executable installed, but the execution environment denies its process socket; both ordinary and authorized local test launch reported Operation not permitted before browser initialization. No actual browser result is credited and no further local socket workaround is attempted.
- The real browser/DB rehearsal is **NOT_RUN locally**; exact hosted workflow is required to confirm visible controls, current real API responses and scope selection. Any failure remains visible and is corrected only from real evidence. No task promotion or release approval.

## Hosted first attempt and test-driver correction (31 Dec, 11:40 Laos)

PR75 exact `4b670c7148f92b4078b4fe1921abbbe36e8d22e6`, run 52902259929: connected web compilation, Rust/CLI preparation, disposable PostgreSQL startup, and existing CORE02 tests 5/5 passed. The web browser did retrieve `/v1/tenants` (the subsequent control lookup was reached), but the synthetic business control was not found. The rehearsal FAILED, so branch selection is not accepted. The compiled Flutter engine places its 1px accessibility opt-in at (-1,-1); the first test sent a pointer outside the viewport. This follow-up invokes the explicit opt-in control and uses browser AX-tree and DOM geometry for real visible selections. Adds a screenshot and bounded visible role/name diagnostic from the synthetic UI only, even on failure; no browser profiles, session data or credentials are uploaded. No production change. Local browser remains unavailable, so exact hosted retest is required.

Local correction: Node syntax and workflow YAML parse PASS, Rust workspace format PASS, pinned `cargo test --locked -p pos-api --test owner_browser --no-run` PASS. No local browser pass claimed. The exact hosted retest remains pending.

## Second hosted attempt (31 Dec 11:50 Laos)

PR77 exact `93ede727358f6bb229ace45bc56a14ace44f85a3`, run 52903419696: current browser reached the actual business page, selected the synthetic business through the visible UI, then retrieved only that business's branch page from real PostgreSQL/API. The test stopped before selecting the branch: actual diagnostic artifact 18304244241 contains the visible Lao branch list and the accessible button name `Synthetic Browser Branch Synthetic Browser Business` (combined ListTile title and subtitle), whereas the test looked for the title alone. This is concrete evidence of a test selector mismatch, not a diagnosed application failure. Updated the test to match the observed combined label. No application or authorization changes. New hosted retest pending; full E2E not yet PASS.
