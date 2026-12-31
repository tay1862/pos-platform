# MGT-01 B02–B04 isolated draft integration

Status: REVIEW of integration only; MGT-01 remains IN_PROGRESS.

Exact parents:
- Dot PR91 `29c59de87996924c190f7eadb28da0c686c15306`, tree `df40b7b3b5347efaa9f39ee1c32538ba5b9d5903`, Foundation 52940459460 passed 4/4; Flutter 30 design, 5 mobile, 60 Back Office.
- Codex PR90 `e92cd6ac5665d7b9d67ccc98de7543852eb5becd`, tree `94eb6ceec1d53086fb6c8609b645137b57682c3e`, Foundation 52939368261 passed 4/4; Flutter 30 design, 5 mobile, 39 Back Office.

The clean merge preserves B02 branch availability and branch-price controls, B03 read-only details and local basic edit draft, and B04 read-only configuration plus separate local category/modifier draft components. No new connected writer, backend, network contract, production path, or main merge. Parent CI results are not evidence of testing the combined revision.

New synthetic widget regression: review a local product name/base-price draft, return to baseline and confirm availability and branch price using current fixture versions, verify these commands have not saved the draft, reopen and verify retention of raw draft values. Existing B04 category/modifier widget tests are retained and must pass on the combined revision. Fixture commands are in memory; they do not claim server/browser end-to-end evidence.

Merged exact hosted CI and integrated browser rehearsal: NOT_RUN at publication. Physical device and release gates remain NOT_RUN.
