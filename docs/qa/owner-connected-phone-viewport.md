# Connected Owner Back Office at a phone-sized viewport

Status: REVIEW. Test-only follow-up to exact PR #121
(`b39dd2792ae848553a8e872eafa7004a8047b486`) for Blueprint UX-01.
Earlier connected tests used narrow but tall or desktop viewports.
390×844 coverage was limited to widget tests.

The connected rehearsal keeps the existing local B04 draft open and
checks a 390×844 CSS viewport in Chromium. Real test touch events
scroll to the draft preview, tap the Branch menu and settings,
inspect actual branch values, and return to the retained draft.
Each tapped control must have positive dimensions and an on-screen center.
The test also checks that a swipe moves the visible navigation. The existing
disposable PostgreSQL fixture must remain unchanged with no UI mutation requests.

Historical validation ran on exact PR #122 commit
`e0000e0efb94c924af5847e7de9f06fbf31f982b` and tree
`47b6c45584c302a6bb47c123f1240a2015e4af51`.

- PASS [Foundation CI](https://github.com/tay1862/pos-platform/actions/runs/53142827181) 4/4, including 125 Back Office tests and the unsigned iOS simulator build.
- PASS [connected Chromium](https://github.com/tay1862/pos-platform/actions/runs/53142827188) on job `164566081386`, after job `164564243342` failed at startup before assertions. [390×844 screenshot and accessibility capture](https://github.com/tay1862/pos-platform/actions/runs/53142827188/artifacts/18404060226) · [Issue #13 test result](https://github.com/tay1862/pos-platform/issues/13#issuecomment-8281884029).
- PASS `node --check tests/integration/core02_browser.mjs` and `git diff --check`.

This is simulated Chromium viewport and touch input evidence. Physical iPhone,
Safari, and OS accessibility checks were NOT_RUN.
