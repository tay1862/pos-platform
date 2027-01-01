# B04 connected category page recovery

Status: REVIEW. Test-only follow-up to exact green PR #122
(`c5337e54d145f27afae9684724b82103467e3df8`) for Blueprint B04 and UX-03.
Earlier Chromium evidence covers the success path, and widget tests cover
immediate page failures and retry.

After the existing success-path assertions, the localhost browser proxy
answers one exact category next-page GET with a 503 and disarms itself.
The compiled Back Office must show the failure state and enabled Retry.
The retry must issue the identical GET and cursor and display the real
second-page records from disposable PostgreSQL. Reopening that category
must retain the unsaved draft. The rehearsal compares both fixture pages
with their prior snapshots and rejects any UI mutation request.

Local validation uses `node --check tests/integration/core02_browser.mjs`
and `git diff --check`. The fault is synthetic and scoped to the test
proxy. The retry uses the unchanged backend. Exact hosted evidence is
recorded in Issue #13. No physical or production evidence is claimed.
