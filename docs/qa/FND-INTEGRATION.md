# Foundation software integration candidate (FND-03 + FND-04)

**Status: REVIEW; Gate A OPEN, physical NOT_RUN.** Owner development sequencing decision: [issue #5 comment](https://github.com/tay1862/pos-platform/issues/5#issuecomment-8120108241), 2026-12-27 19:16 Asia/Vientiane. Existing Master Blueprint and fourteen ADRs unchanged. No deployment or production release.

## Exact input revisions and verified prior software evidence

- FND-03 baseline [PR #1](https://github.com/tay1862/pos-platform/pull/1), `b98109bac987aed66ea1fc31f0d435e14a439c2f`: prior strict Foundation CI [52064462377](https://github.com/tay1862/pos-platform/actions/runs/52064462377), local-store [52064462366](https://github.com/tay1862/pos-platform/actions/runs/52064462366), diagnostic APK [52064462358](https://github.com/tay1862/pos-platform/actions/runs/52064462358). Software tests include 10 SQLite, 4 native Drift, 5 mobile widget/session tests, 30 design system, 1 web; prior APK/web and unsigned iOS simulator builds. This is prior exact-source evidence, not a physical device acceptance.
- FND-04 baseline [PR #2](https://github.com/tay1862/pos-platform/pull/2), `106d7c5641f12bce64072017b447ec2c8ed86219`: prior strict Foundation [52064584164](https://github.com/tay1862/pos-platform/actions/runs/52064584164), raster [52064584143](https://github.com/tay1862/pos-platform/actions/runs/52064584143) 5 offline Flutter codec/render cases. No actual printer transport/paper verified.

## Integration scope

Use exact FND-03 and FND-04 product baseline source blobs; resolve overlapping foundation security workflow by preserving both lockfile scans and all four existing required jobs, and reconcile backlog records without changing dependencies. The QA-only [catalog runner PR #3](https://github.com/tay1862/pos-platform/pull/3) and [printer diagnostics PR #4](https://github.com/tay1862/pos-platform/pull/4) remain independent diagnostic branches. Do not introduce their test package IDs, native transport experiments, or draft-CI guards to the integration candidate. The original FND-03 device-artifact job stays scoped to its intended diagnostic branch; no extra diagnostic build required for this integration.

This software candidate is synthetic-only: the catalog cache/draft UI is not a real checkout, and the printing package provides offline test raster preparation, not a production dispatcher. OPS-05/OPS-07 must implement actual integration and permission/fencing contracts. See [FND-03 device protocol](FND-03-device-check.md) and [FND-04](FND-04.md) for physical acceptance steps. Latest independent QA runners are identified by [PR3 exact tested source](https://github.com/tay1862/pos-platform/commit/e7328b540b308377df92d1a2705de1ccb28663dc) and [PR4 exact tested source](https://github.com/tay1862/pos-platform/commit/ea81e911626ca02c0fb1817e7edda692cb658c52); existing signed test artifacts are for controlled owner tests, not a production app.

## Integration verification plan, not a result

- Compare every non-conflicting exact source blob and merged security workflow/backlog against approved inputs; review PR file scope.
- Re-run one full strict Foundation CI and the two targeted local-store and raster checks on this exact integration revision. Do not count a skipped branch-only diagnostic artifact as a pass; no new APK delivery needed.
- Actual controlled phone local input/display profiling (UX-04), draft acknowledgement/kill/reopen (SYN-03), supported physical device/transport and paper compatibility (PRT-01, PRT-02) remain NOT_RUN. Printing recovery and queue behavior must satisfy later PRT-04/05/06, not inferred from offline rendering or diagnostic transport. Any later real-device or printer defects must be fixed and re-tested. No real money, no production approval, and no VERIFIED status before actual evidence/review.

### Initial integration CI observation

The first integration head `7f006a8d7ee6aea4f20238adc0dea671390cdde3` triggered Foundation `52107554871` and FND-03 Local Store `52107554877`. FND-04 raster `52107554887` skipped because the original raster workflow only admitted the FND-04 branch. The FND-03 branch-specific diagnostic APK `52107554913` also intentionally skipped. Neither skip counts as pass. The corrected candidate adds the integration branch to the FND-04 raster job eligibility only, preserving all original raster steps, pinned tooling, strict format/lock/test behavior and artifact output. Re-run corrected source, record actual conclusions. The earlier run does not establish successful corrected-source evidence.
