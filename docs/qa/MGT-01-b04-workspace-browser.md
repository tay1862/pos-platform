# B04 connected workspace draft browser rehearsal

Test-only follow-up to exact PR94 `e0832a818acbc7be00223455a9748a95dc9d0b82` / `95a0e6f79574d4de56b120f0a60fced96cae3ae6`. Foundation 52957263188 first attempt passed server/contracts, security, and Flutter Linux: design 30, mobile 5, Back Office 67, clean analyzer, Android and Web builds. iOS simulator was cancelled without steps; single-job retry requested. Do not credit the cancelled job.

Reuse exact PR93 `cfeb7e4ee550406e4f6b371c03047b21c3f8652f` synthetic real-browser fixture (6/6 CI passed, including actual browser/PG). Retain B02 and B03 steps. In B04 read actual category and group snapshots, open correctly scoped local drafts using visible controls, edit category name/signed rank and group name/maximum, see previews, switch sections, cancel then confirm local-only discard of category, reopen clean category, retain modifier draft, return to products and confirm prior B03 draft retention. Compare full actual category, modifier and both product snapshots and require no mutating requests throughout B04. No runtime, backend, network contract, authorization, financial or production changes.

Local Node/Python/YAML syntax and diff checks pass; exact hosted browser and combined CI NOT_RUN at publication. This is not proof of connected category or modifier writes or physical/production readiness.
