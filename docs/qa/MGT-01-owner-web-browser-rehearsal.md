# Owner web business selector — hosted real-backend rehearsal

Test-only follow-up to PR74 exact `e5a2db333143c6b59154ea9947eee377aa239c37`. The existing compiled connected Owner web is served on the existing disposable HTTPS browser fixture only when `POS_TEST_OWNER_WEB_DIST` is set. The normal original browser fixture remains default. The optional scenario creates a named synthetic business using the documented normal API in the disposable database, opens the real compiled web UI, verifies its business and selected-business branch reads reach the actual API, uses the visible business and branch web controls, and verifies the final selected branch using the existing identity endpoint. Neither production code nor any existing security policy, session mechanism, real data or release setting is changed. This is not the completed B02 table.

The standalone GitHub Actions workflow uses the pinned Flutter, Node and Rust/PostgreSQL setup, compiles the connected web, and runs the existing browser test with the optional rehearsal. Docker, browser processes, and test data are disposable. No deployment or distribution step.

## Actual local evidence at draft time

- PR74 actual local Flutter 10/10, analyze clean, connected web build pass (see its QA report). This is separate from the new real-backend rehearsal.
- `node --check tests/integration/core02_browser.mjs` passed; workflow YAML parsed; `git diff --check` passed.
- Local pinned Rust and PostgreSQL 17.12 installed; normal backend `cargo build --locked -p pos-api` passed and fresh disposable PostgreSQL reported 170012. The changed Rust browser test also compiled with `cargo test --locked -p pos-api --test owner_browser --no-run` (PASS). Local Chromium executable installed, but the execution environment denies its process socket; both ordinary and authorized local test launch reported Operation not permitted before browser initialization. No actual browser result is credited and no further local socket workaround is attempted.
- The real browser/DB rehearsal is **NOT_RUN locally**; exact hosted workflow is required to confirm visible controls, current real API responses and scope selection. Any failure remains visible and is corrected only from real evidence. No task promotion or release approval.
