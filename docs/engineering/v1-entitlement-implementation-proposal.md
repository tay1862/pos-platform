# Proposed V1 module entitlement implementation — for independent design review

**Status:** Proposed implementation detail under Blueprint R-15, B13, §9/§12.1 and ADM-08. This is not an approved commercial plan or a change to the Rust/PostgreSQL/Flutter architecture. It must not be treated as completed module enforcement. [Current read-only module metadata checkpoint](../qa/MGT-03-module-metadata.md) returns configured rows only; empty results do not disable V1.

## Registry and policy

V1 includes the Blueprint's P0/P1 restaurant modules, no subscription billing. Proposed stable application keys are below; these are names of capability groups, not paid tiers, roles or new privileges. Every baseline module starts enabled for an eligible restaurant tenant. Optional KDS use continues to be per-station operating configuration, not an unapproved subscription paywall. No weighted items, advanced inventory, delivery, loyalty, subscription billing, or other explicitly deferred scope is activated.

| Proposed key | Relevant covered operations |
|---|---|
| SALES | Named tickets, rounds, move/split/merge/cancel, billing request |
| CATALOG | Sales catalog, Owner catalog updates/import/export and private product media |
| PRODUCTION | Stations, routing, assigned redacted KDS/production transitions |
| PAYMENTS | Checkout, immutable receipts, refund and shifts |
| PRINTING | Printer profiles, routing, claim/attempt/review/COPY and templates |
| STAFF_ADMIN | Scoped employee, assignments, permission and device administration |
| BACK_OFFICE | Verified Owner store/register/settings, management and scoped audit |
| REPORTS | Authorized dashboards and immutable ledger-derived reports |
| SYNC | Authorized snapshots, command result/replay and realtime notifications |

The approved three roles and exact capability decisions continue to be authoritative. Module access is an additional check after current authentication, scope and capability; it never grants authority to a disallowed role. Entitlement records do not carry credentials or customer data. A missing/invalid row must not silently invent access; the migration and self-service provisioning must initialize required V1 rows before switching a guarded operation to the new registry. Do not retroactively reinterpret old incomplete metadata as a disabled restaurant.

## Safe implementation slices

1. Independently agree registry keys and API/UI mapping; typed Rust registry and generated/contract-tested Flutter mapping, no new external service.
2. Use existing `tenant_modules` table. In a reviewed migration, initialize baseline records transactionally for existing tenants and new self-service tenant creation with narrowly scoped privileges/RLS. Do not overwrite a retained explicitly configured record without a documented migration decision. Real migration dry-run, clean/upgrade/restore, missing/duplicate/malformed fixtures required.
3. A bounded limits object is typed against reviewed per-module limit names. Empty limits mean no commercial limit has been configured, not an approved infinite capacity guarantee. Existing command size/rate bounds stay applicable. Numerical plan quotas are a separate Owner/business decision; no billing or provider purchase. If a quota is approved later, enforce it under a tenant-scoped atomic write lock, including concurrent provisioning and station creation.
4. Enforce module policy on API authorization and project an authorized effective module snapshot to UI; deny absent/nonenabled feature operations with stable typed error, no caller-supplied entitlement. Existing role/grant/branch/station restrictions apply before any module action. Avoid broad changes to independently verified money paths without cross-test. UI only reflects decisions; it is never a substitute for server enforcement.
5. Do not provide a generic Owner disable toggle for required V1 features. If a future optional module is disabled, define an audited drain/transition policy first. Never hide immutable receipts, erase history, abandon an unresolved checkout/return/print, or invalidate an existing financial obligation to satisfy an entitlement change. Recovery/read rights and operational obligation handling must remain explicitly scoped and tested.
6. Separately design support access: time-limited, explicitly approved grant on separate identity, least privilege, individual audit events and reliable revocation. No impersonation or support bypass in the Owner route.

## Acceptance matrix for ADM-08

- Actual clean/retained PostgreSQL migration, atomic owner onboarding/default rows, rollback and restore, no new tenant data leakage.
- Current Owner/Staff/Kitchen with and without their normal permissions; module entitlement cannot grant a denied capability. Direct role and cross-tenant/store tests.
- Missing/malformed/nonenabled record fails closed for a new guarded feature; history and existing unresolved work recover under approved scoped rules. No paywall or access loss from unexplained absent legacy row during migration.
- Atomic concurrent quota checks only if concrete numerical limits are approved; actual API/UI consistency including stale offline cache and revocation.
- Separately approved support identity audit/revoke evidence; use synthetic data, do not add real support accounts.
- Independent review of each affected path and exact CI before marking MGT-03/ADM-08 complete. No production cutover or real financial use.

This sequence intentionally separates design/default seeding from enforcement and from unapproved commercial quota/tier decisions. It preserves the current Blueprint and requires a review before applying an enforcement migration.
