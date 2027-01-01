# B02 connected sort and category filtering

Status: REVIEW. Test-only extension of PR #114
(`7e4f748ae68028fc43988fae5572a5ebb4f68ff2`) for Blueprint B02 and §10.
The existing browser rehearsal covers default UUID paging. Widget and
native PostgreSQL tests cover additional selectors separately.

The browser fixture still has 26 searchable products. Their SKUs reverse
UUID order, and two matching products are assigned to a second synthetic
category. The test traverses to page 2, selects SKU sort, and checks that
the same search returns to page 1 with no cursor and different products.
Next uses the new 25th row UUID. From that second page, selecting a category
must preserve the active search and SKU sort, restart at page 1, and show
24 matching products. The two pre-existing products in the selected
category do not match the search and must remain absent. The test confirms
unchanged snapshots and zero UI mutations.

Local checks: `node --check tests/integration/core02_browser.mjs` and
`git diff --check`. Compiled web and disposable Chromium/PostgreSQL
evidence are tracked by exact source in Issue #13. No physical-device
evidence or task promotion is claimed.
