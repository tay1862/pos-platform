# B02 connected Catalog cursor boundary

Status: REVIEW. Test-only staging evidence for Blueprint B02 / UX-01.
The parent is PR #113 `7dca3f3cb92e08cf7349cd93f055b3f8206d5c8f`.
The connected browser previously exercised search and saved views across
two synthetic products. Native PostgreSQL and Flutter tests cover paging
separately. This rehearsal crosses a real cursor via the compiled UI.

The existing disposable rehearsal seeds 26 synthetic catalog records through
the existing fixture API after its smaller-catalog checks. It verifies the
server fixture independently and uses the existing connected Catalog search
and page controls. The observed UI must send the first request without a
cursor, continue with the 25th UUID, render exactly 25 then one matching
product, return with no cursor, and clear the cursor on a new search from the
second page. The read-only interval requires zero mutation requests and
unchanged server records.

Local checks: `node --check tests/integration/core02_browser.mjs` and
`git diff --check`. Compiled release and disposable Chromium/PostgreSQL use
the standard hosted workflows. Exact hosted evidence is tracked in Issue #13.
This slice does not measure device latency, support concurrent-edit snapshot
claims, or change management task status.
