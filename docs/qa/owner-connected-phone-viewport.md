# Connected Owner Back Office at a phone-sized viewport

Status: REVIEW. Test-only follow-up to exact PR #121
(`b39dd2792ae848553a8e872eafa7004a8047b486`) for Blueprint UX-01.
Earlier connected tests used narrow but tall or desktop viewports.
390×844 coverage was limited to widget tests.

The connected rehearsal keeps the existing local B04 draft open and
checks a 390×844 CSS viewport in Chromium. Real test touch events
scroll to the draft preview, tap the Branch menu and settings,
inspect actual branch values, and return to the retained draft.
Control geometry must be inside the viewport. The existing disposable
PostgreSQL fixture must be unchanged with no UI mutation requests.

Local validation uses `node --check tests/integration/core02_browser.mjs`
and `git diff --check`. Exact hosted results and any screenshot or AX
artifact are recorded in Issue #13. This is simulated browser viewport
and input evidence. Physical iPhone, Safari and OS accessibility remain
outside this check.
