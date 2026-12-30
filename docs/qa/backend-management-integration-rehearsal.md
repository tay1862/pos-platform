# Backend management integration rehearsal — REVIEW candidate

Parents: PR25 exact head 2751794b252090a6759bc7b2663227fe20288b7b (FIN02, register/device binding) and PR26 exact head 621674d8c8e2ceb5f55f7db16f1a3b1244ffab95 (employee lifecycle + Staff permissions). No main merge, no production deployment. Blueprint v1.0 remains authoritative. Both source candidates still need independent exact-head review.

Conflicts resolved without discarding additive routes or tests: OpenAPI exact semantic union 64 paths and 135 schemas; MGT03 backlog stays IN_PROGRESS; retain both register/device and employee/permission integration cases. No architectural changes.

Actual disposable PostgreSQL 17.12 with SQLx and real Axum routes: Owner creates a fresh Staff membership, issues one-use activation, native Staff enrolls an individual synthetic PIN, Owner creates a register/series and binds that device, unauthorized checkout is denied both before binding and before permission grant, Owner grants payment and receipt permissions, old access no longer identifies the current actor, native refresh obtains current authority, then actual checkout and settlement proceed. Shift, printer and foreign-store users are explicitly synthetic fixtures; no real tender, physical print, device or shop activity. Existing checks retain versioned tickets, station routing, split/merge conservation, immutable quote, mixed tenders, ledger, dispatch errors, zero-total and business date/cutoff. OPS suite 1/1 plus CORE04 3/3 passed.

Local Rust 1.101.0 locked workspace tests 37/37 (14 database-specific tests ignored by ordinary run), strict fmt/clippy, contracts, and isolated migration/restore PASS. Raw log hashes:
- OPS suite: 9faa7499b48bf753351604808b98f466220b36fde9f767b26c46366810e2d0d4
- CORE04: e3df4bb1250690d9f30ee06775fc3a5a9acd78ee55190e1e9cb94216a3d921cd

Not a production release. FIN02 remains REVIEW, MGT03 IN_PROGRESS. FIN03/04, shift self-service, printer management, sync, reports, UI, independent review, hosted exact-head CI, hardware tests and owner release approval remain open.
