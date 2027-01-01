# B04 connected configuration paging and local drafts

Status: REVIEW. Test-only coverage on exact green PR #115
(`c2ac9c591b5cfa71bd01ec753bcb5168672e3ed8`). The previous compiled
rehearsal opened first-page category and modifier records and retained
drafts across sections. Flutter widget coverage also exercises cursor
parameters and late page results.

After the existing checks, the disposable PostgreSQL fixture grows to
26 categories and 6 modifier groups. Chromium uses the actual limits of
25 and 5, follows the expected UUID from the first response, returns to
the first page and follows the same cursor again. For each resource it
edits a page-two draft locally, then verifies the same unsaved preview
on reopen. Every page is compared to its server baseline, and no UI
mutation requests are allowed during inspection.

Local validation uses `node --check tests/integration/core02_browser.mjs`
and `git diff --check`. Hosted compiled web and Chromium/PostgreSQL
results are recorded by exact source in Issue #13. No application code
or management task status changes.
