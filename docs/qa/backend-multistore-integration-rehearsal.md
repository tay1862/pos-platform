# Backend multi-store integration rehearsal — REVIEW candidate

Combine PR29 (9456feeaba06f2ac7b5954d42a42ae9c255dbf62) and latest PR26 (01f7e918aca094cf17291375f64157b31486bc7b). Existing 65 paths/136 schemas retained; only selected-store permission description amended. No main merge/deployment.

Fresh PostgreSQL17.12 actual CORE04 3/3 with full management and bulk catalog: multi-store Staff permission changes advance membership epoch; old access rejected, fresh selected/sibling policies differ, sibling records unchanged; restoration refreshes both sessions before subsequent catalog flows. Real synthetic OPS1/1 includes onboarding, authorization, register, checkout, catalog price changes and preserved receipts. CORE01 69-table upgrade/rollback/restore, ordinary Rust38 (14 database-specific ignored in ordinary run), strict fmt/clippy, OpenAPI and events20/39 all pass.

Log SHA-256 CORE04 4369bdf5440ec788818be19effcc52dfdc1b938cd62522f0ae886466ddacc5ba; OPS 0e1fce0e76106674ee4268c38d76cca4e4ab743944a244ce7ace284c63c5616c.

FIN02 REVIEW; MGT01, MGT03 IN_PROGRESS. Independent review, exact hosted CI and remaining backend/UI/hardware/sync evidence pending. No real staff, real money, physical print, or production.
