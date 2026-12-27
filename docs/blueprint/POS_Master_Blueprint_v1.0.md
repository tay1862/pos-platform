# POS Platform — Master Blueprint v1.0

**Kanghan Valley | Restaurant-first | Commercial SaaS**  
**27 December 2026 · Design baseline · Engineering handoff**

> ເອກະສານຫຼັກສະບັບລວມ: ຂໍ້ກຳນົດທຸລະກິດ, Design System, UI/UX, Architecture, Database, API, Testing ແລະວຽກສຳລັບ Codex. ເອກະສານນີ້ແມ່ນແຜນອອກແບບ ບໍ່ແມ່ນ Software ທີ່ສ້າງ ຫຼືທົດສອບສຳເລັດແລ້ວ.

| Document control | Value |
|---|---|
| Version | 1.0 — consolidated design baseline |
| Product owner | Kanghan Valley owner |
| Intended readers | Owner, designer, Flutter/Rust developers, Codex, QA, DevOps |
| Pilot | Restaurant, Lao-first, personal Android/iPhone devices |
| Status | Design handoff; implementation and release approval pending |
| Supersedes | v0.1, v0.2, v0.3 and earlier contradictory UI prototypes |
| Source of truth | This file; approved changes must be recorded as ADRs and update this baseline |

## Reading guide / ວິທີໃຊ້ເອກະສານ

Owner: read chapters 1–10, 15–16 first. Developer/Codex: read the entire file, then begin FND-01 only. QA: use requirement IDs, screen IDs, rule IDs, task IDs and test IDs to establish traceability. English is used for precise engineering contracts; Lao summaries and UI terminology support owner review. All prices and screen data shown are illustrative, not the restaurant's verified current catalog. SHALL/MUST = mandatory; SHOULD = recommended; MAY = optional. V1 = first restaurant release; P0 = release-critical; P1 = included before commercial rollout; V2 = explicitly deferred.

## 1. Product vision and scope / ເປົ້າໝາຍ

Create an original, fast, mobile-first POS that follows familiar Loyverse-style operating workflows without copying proprietary source, branding or assets, and without claiming knowledge of its internal technology. The first customer is Kanghan Valley; later tenants may operate restaurants, cafes, retail, wholesale or resorts. Staff primarily use personal phones. The restaurant already uses named tickets and paper/Bluetooth printing; users can move seating without a fixed floor layout.

**ສິ່ງທີ່ Owner ຕັດສິນໃຈ:** ມີ 3 Roles ເທົ່ານັ້ນ, ໃຊ້ຊື່ Ticket ແທນແຜນຜັງໂຕະ, ສ້າງ Station ໄດ້ເອງ ແລະຜູກເມນູກັບ Station. ພະນັກງານຕ້ອງຮັບ Order ໄດ້ໄວ, Owner ຄຸ້ມຄອງສິດ ແລະກວດຍອດໄດ້ຈາກມືຖື.

### 1.1 Requirements register (SRS)

| ID | Requirement | Priority | Verification |
|---|---|---|---|
| R-01 | One Flutter mobile app, role-specific Owner/Staff/Kitchen workspaces; responsive Back Office web | P0 | E2E-01, UX-01 |
| R-02 | Self-service owner onboarding, tenant, store, register, individual employee activation/PIN | P0 | SEC-03, E2E-01 |
| R-03 | Exactly OWNER, STAFF, KITCHEN; individual staff grants and store/station scopes | P0 | SEC-01–08 |
| R-04 | Cached products, image thumbnails, search, modifiers, persistent cart and Lao UI | P0 | UX-01–04, SYN-03 |
| R-05 | Named open tickets; all authorized staff view/add/move/merge within store; no floor plan | P0 | TKT-01–04 |
| R-06 | Owner-only split, full void and refund; after-start cancellation with reason/approval | P0 | TKT-05–08, SEC-04 |
| R-07 | Dynamic station creation; category default and per-menu routing; kitchen status, timers and handoff | P0 | KDS-01–06 |
| R-08 | Printer management, routes, queue, test slip, reprint and Lao receipt support | P0 | PRT-01–06 |
| R-09 | Cash, manual transfer and mixed payment; immutable receipt; shifts and cash reconciliation | P0 | FIN-01–10 |
| R-10 | Durable offline drafts, idempotent sync, version conflicts and reconnect replay | P0 | SYN-01–09 |
| R-11 | Owner product/category/modifier/availability, employee, device and station administration | P0 | E2E-01, ADM-01–04 |
| R-12 | Owner mobile dashboard, live operations, approval center, reports, daily summary | P1 | REP-01–04 |
| R-13 | CSV/XLSX import/export with preview; branch-specific prices and availability | P1 | ADM-05–07 |
| R-14 | Tenant isolation, audited actions, secure storage, release/restore processes | P0 | SEC, REC suites |
| R-15 | Tenant self-service provisioning and module entitlements; support access separately audited | P1 | SEC-01, ADM-08 |
| R-16 | Advanced inventory, recipes, suppliers, retail/wholesale/resort, subscriptions, loyalty | V2 | New approved specifications |

### 1.2 Release boundary and constraints

V1 restaurant release includes all P0/P1 modules in this baseline, with staged implementation gates. Pilot is synthetic/test-only; keep the existing Loyverse system for real payments until owner acceptance. Offline V1 is local drafting, not autonomous restaurant settlement or LAN-only confirmed orders. No production launch with unverified tax rules or hardware. Excluded from V1: graphical table layout, arbitrary custom roles, offline cash settlement, auto bank verification, partial/deposit/credit sales, weighted-item model, advanced stock/recipe costing, external payment provider integrations, subscription billing, multi-authority store gateway. A configurable static payment QR may be added only after approval; recording a transfer is not bank confirmation.

### 1.3 Decision reconciliation (binding)

| ADR | Final decision | Replaces / rationale |
|---|---|---|
| ADR-01 | One mobile app + Back Office web | Earlier separate POS/KDS app proposals; share shell, use isolated role views |
| ADR-02 | Exactly 3 tenant roles | No Manager/Cashier/Waiter roles; checkout and discount are staff grants |
| ADR-03 | Named tickets, no table/floor dependency | Ticket card grid is not a spatial floor plan |
| ADR-04 | Split/refund/full void Owner only | Earlier waiter/cashier split demos superseded |
| ADR-05 | Cloud authority with local drafts | No offline settlement or multi-device LAN authority in V1 |
| ADR-06 | Stable order units + separate production jobs | Allows quantity split and cancellation without duplicate cooking |
| ADR-07 | CLOSED means successful settlement; VOIDED and MERGED are separate terminal states | PAID is derived payment state; DRAFT is local; bill request is a flag |
| ADR-08 | REST commands + committed event stream + outbox | WSS is notification, not sole delivery or payment authority |
| ADR-09 | PostgreSQL modular monolith; no Redis/Kafka initially | Minimize infrastructure until measured need |
| ADR-10 | Full receipt refund only, mixed tenders atomic | No partial refunds or debt in V1 |
| ADR-11 | One logical print job per document/route, uncertain output needs review | Transport acknowledgment is not physical print proof |
| ADR-12 | Owner confirmation before closing/voiding; delegated staff checkout can close paid tickets | Explicit close warning; no unpaid close bypass |
| ADR-13 | Stable per-store cursor allocated under transactional counter lock, publish after commit | Refines earlier post-commit cursor proposal; avoids sequence/commit races and simplifies consistent snapshots |
| ADR-14 | Original visual identity; configurable theme | Forest green default, no proprietary visual asset copying |

## 2. System architecture / ໂຄງສ້າງລະບົບ

| Layer | Technology / responsibilities |
|---|---|
| Mobile | Flutter + Dart, Material 3 foundation with custom components; Android/iOS; role-specific routes |
| Web | Flutter Web, responsive owner administration; separately deployed static build |
| Local persistence | SQLite + Drift, isolated by tenant/store/user; reactive reads, drafts, pending commands |
| Backend | Rust, Axum, Tokio, SQLx; modular monolith; domain/application/infrastructure boundaries |
| Authoritative storage | PostgreSQL with constraints, RLS, transactions, durable outbox and event stream |
| API | HTTPS REST /v1, OpenAPI 3.1; authenticated WSS notifications, REST replay |
| Media | S3-compatible private object storage; signed scoped downloads, thumbnails |
| Deployment | Linux VPS, Docker Compose, Caddy TLS/reverse proxy, separate web/API services |
| CI/CD | GitHub Actions; pinned versions, lockfiles, build and test gates; signed mobile distribution |

```mermaid
flowchart TD
  M[One Flutter mobile app: Owner / Staff / Kitchen] --> L[(SQLite / Drift: cache + drafts + commands)]
  L --> A[HTTPS REST / Rust Axum]
  W[Flutter Web Back Office] --> A
  A --> D[(PostgreSQL: authoritative state)]
  D --> E[Committed event stream + transactional outbox]
  E --> N[Worker: WSS notifications / reports / push]
  N --> M
  N --> W
  A --> O[Object storage]
  M --> P[Native print dispatcher / hardware]
```

**Boundary rules.** API handlers parse and authenticate, application use cases authorize and manage transactions, domain implements state transitions and money rules, infrastructure persists and transports. No direct mobile-to-PostgreSQL connection. No business rules hidden in widgets. Flutter calculates previews only; server recomputes totals. Event workers are at-least-once, consumer deduplication mandatory. A single authority for ticket/payment commits prevents split brain. Dependency versions, auth library and hosting provider must be selected and recorded during foundation, not invented as already verified.

## 3. Design system / ມາດຕະຖານໜ້າຕາ

Design direction: Quiet & Functional / Quiet Premium. Use the familiar operating rhythm of Loyverse, tactile feedback, restrained surfaces and concise labels. Prefer one primary action per screen, progressive disclosure, short localized messages, and icons paired with labels for irreversible or ambiguous actions. Avoid decorative gradients and excessive animation. Staff should not read long instructions while serving customers.

### 3.1 Tokens

| Token | Light / value | Usage |
|---|---|---|
| brand.primary | #173E35 | Main action, selected navigation |
| brand.50 / 200 / 300 / 600 | #EAF3EF / #C5DDD2 / #8CB9A6 / #39745E | Tints, selection, accent |
| surface / canvas | #FFFFFF / #F7F8F5 | Cards / app background |
| border / text / muted | #E2E6E2 / #171C19 / #52605A | Dividers and readable text |
| success | #166534 on #DCFCE7 | Confirmed, ready/available with label |
| warning | #92400E on #FEF3C7 | Waiting, stale, needs action |
| danger | #B91C1C on #FEE2E2 | Failed, destructive |
| info | #1D4ED8 on #DBEAFE | Informational status |
| dark canvas / surface | #111513 / #1D231F | Dark theme |
| dark text / muted / brand | #F4F6F4 / #B2BCB5 / #9DCCB4 | Dark readable content |
| spacing | 4, 8, 12, 16, 24, 32, 48, 64 dp | Consistent rhythm |
| radius | 4, 8, 12, 16 dp | Inputs, cards, sheets |
| touch height | 48 dp standard; 56 send; 64 pay | Minimum interactive target 48 x 48 dp |
| motion | press 80–120ms; add 120–170; tabs 150; sheets 200; success 250–300 | Reduced-motion alternative |

Theme alternatives: Carbon #242629, Ocean #1E40AF, Terracotta #9A3412, Plum #6B3A75. Dark accents respectively #D6D8DD, #93B8FF, #FFC1A1, #E5B6EC. Theme changes must not change semantic meanings. Use Noto Sans Lao, Noto Sans Thai, Inter candidate fonts, bundle approved font assets and licenses, verify Lao combining marks and fallback; tabular digits for prices. Lucide outline 24dp icon direction; use vetted Flutter implementation and license; actual gallery source currently uses Material icons as a prototype. Font scale: display 32 semibold, page 24 semibold, section 20 semibold, body 16, label 14 medium, caption 12. Text scaling, wrapping, contrast targets WCAG AA (4.5:1 normal, 3:1 large), non-color status indicators, keyboard focus and VoiceOver/TalkBack. Contrast and fonts require measured QA; colors are not certified yet.

### 3.2 Responsive and navigation

| Width (logical dp) | Layout |
|---|---|
| 320–599 | Phone; catalog grid/list, cart sheet or full screen; bottom action bar |
| 600–839 | Compact tablet/foldable, adaptive split where space permits |
| 840–1199 | Expanded tablet; catalog + cart, rail navigation |
| 1200+ | Desktop Back Office sidebar, dense table, detail drawer |

Staff: Sell / Tickets / Receipts (if permitted) / More. Kitchen: Orders / Preparing / Ready or Done / More, station selector for assigned stations. Owner: Home / Tickets / Reports / Alerts / More; switch into POS or KDS without changing role. Back Office: Overview, Catalog, Operations, Management, Settings. No floor-plan screen. Role and permission changes refresh navigation and clear disallowed cache. Critical buttons show local feedback immediately but only display confirmed success after server acknowledgment.

### 3.3 Component inventory (gallery acceptance)

| Component | Required behavior and states |
|---|---|
| PosButton / PosIconButton | primary, secondary, tertiary, destructive, disabled, pressed, focused, busy; accessible label |
| PosTextField / PosSearchBar | validation, clear, keyboard focus, error, no-results, debounce only remote search |
| PosProductCard | thumbnail, name, price, sold-out overlay, quick add, modifier entry |
| PosQuantityStepper / PosCartBar | fast add/remove, integer bounds, sticky item count and total |
| PosTicketCard / PosTicketPicker | name, short ID, age, separate payment/production labels, search/presets |
| PosPaymentSelector | cash, transfer, mixed; total, change, insufficient funds |
| PosStatusChip / PosSyncIndicator | text+icon, pending/committed/stale/conflict; last updated |
| PosBottomSheet / PosConfirmDialog | safe-area, keyboard, back, destructive confirmation and reason |
| PosPinPad | six digits, masked, rate-limit state, accessible keys |
| PosPrinterCard | profile, route, assigned dispatcher, last known status, unknown outcome |
| PosEmptyState / PosErrorState | meaningful next action, localized text, diagnostic reference |
| PosDataTable | selection, pagination, filters, sort, keyboard, responsive list fallback |
| PosNavigation | role routes, safe-area, preserve independent navigation stacks |

Additional patterns: toast/snackbar (2–3 sec, critical errors persist), skeleton only for uncached load, category chips, modifier groups, ticket history, date range selector, approval card, KDS item group and timer. Theme, state and layout tests use shared package, not duplicated screen-specific constants. Existing gallery ZIP is a source prototype, not validated Flutter build; rebuild/verify under FND-02.

## 4. Screen specifications / ໜ້າຈໍທັງໝົດ

Every screen supports loading, empty, error, offline/stale, permission denial and retry where applicable. Destructive actions require explicit confirmation and reason where defined. Use safe-area padding, retain draft on navigation, no silent data loss. The following registry is a UI contract, not pixel-perfect Figma or production screenshots.

| ID / screen | Primary interaction | Guard / detail |
|---|---|---|
| A01 Welcome | Owner or employee entry | Language selector, no real credential in demo |
| A02 Owner signup/login | Email verify, password/MFA/passkey | Recovery, rate limit, error states |
| A03 Business setup | Create tenant, first store/register | Timezone, currency, logo optional |
| A04 Activation | Code or QR invite | Role from server, one-time, expiry |
| A05 PIN lock | Unlock assigned identity | Six digits, mask, lockout, offline grant |
| A06 Store/station selection | Choose allowed scope | Never self-select privileged role |
| S01 Sales | Product tap/add, search, category, grid/list | Local cache, sold-out disabled |
| S02 Modifiers | Required options, quantity, note | Option min/max and price preview |
| S03 Cart | Change quantity, review, send | Durable draft; pending versus confirmed |
| S04 Ticket picker | New free-text name/preset or existing ticket | Duplicate-name warning, show short ID |
| S05 Open Tickets | Search/list/grid, age/status filters | No floor plan; all allowed open tickets |
| S06 Ticket detail | Add order, rounds, total, status | Separate production and payment states |
| S07 Ticket actions | Rename/move, merge, split, bill | Permission and version checks |
| S08 Merge | Select source + target, preview | Same store; unpaid; preserve jobs |
| S09 Split | Owner chooses units + new ticket | Allocation preview, retain units in source |
| S10 Cancel | Select quantity/reason, approve if needed | Waiting vs started; cancel event |
| S11 Ready inbox | View ready items, mark served | Staff handoff, no duplicate served action |
| S12 Sync center | Pending, conflict, retry/review | Preserve drafts; no duplicate submit |
| K01 Station inbox | Assigned station, new orders, timers | No financial payload |
| K02 Job detail | Start / ready selected units or group | Notes, modifier, order round, audit |
| K03 Preparing / Ready | Update job, recall with reason | Version guard, cancellation visible |
| K04 KDS settings | Assigned stations, sound, screen awake | System notification permission/fallback |
| F01 Bill preview | Review total, discount, tax, print bill | Unpaid bill is not receipt |
| F02 Checkout | Select tender, server quote, confirm | Lock/version, permission, owner warning |
| F03 Cash / transfer / mixed | Received amount, change, manual transfer confirmation | No screenshot-only verification |
| F04 Receipt success | Print or finish, immutable receipt ID | Unknown payment recovery before retry |
| F05 Receipt history/detail | Search, reprint COPY, refund | Scope, audit, immutable financial snapshot |
| F06 Refund | Full receipt, reason, tender breakdown | Owner step-up; no duplicate refund |
| F07 Shift open | Opening float, register | One active shift/register |
| F08 Cash movement | In/out and reason | Positive amount, signed ledger |
| F09 Shift close | Actual cash count, variance | Blind count optional, confirm/review |
| P01 Printer list | Add/edit printer and binding | Show last known status, supported transports |
| P02 Printer setup | Test actual slip, width, route | Transport capability before enable |
| P03 Print routes | Kitchen/bar/cafe/receipt destinations | Category/product route and fallback explicit |
| P04 Print queue | Pending, failed, accepted, unknown | Single dispatcher, manual review and COPY |
| O01 Owner home | Net sales, open tickets, approvals, issues | Branch/date selection, stale indicator |
| O02 Owner tickets | Outstanding total, age, detail | Switch to same ticket in Sales workspace |
| O03 Live operations | Stations, jobs, device/printer state | Last-seen, unknown vs offline distinct |
| O04 Reports | Sales, products, tender, shifts | Date/branch filters, source reconciliation |
| O05 Alerts & approvals | Inspect, approve/deny | Exact action/version, step-up; no offline approval |
| O06 More | POS/KDS switch, staff/device/catalog quick actions | Owner stays owner |
| B01 Back Office overview | KPI, trend, operational issues | Same metric definitions as mobile |
| B02 Products | Dense table, search, filters, bulk edit | Pagination, version checks |
| B03 Product editor | Name, SKU, image, price, category, modifiers, station | Archive/availability separate |
| B04 Categories/modifiers | Reorder, option groups, min/max | Historical snapshots retained |
| B05 Station admin | Create/edit, route products and members | No arbitrary new roles |
| B06 Employees | Create staff/kitchen, permissions, store/station scope | Prevent last-owner removal |
| B07 Devices/registers | Invite, activate, revoke, assign register | Session revocation |
| B08 Printer admin | Profiles/routes/queue | Hardware checks at device |
| B09 Imports/exports | Map, validate, preview, confirm | No changes until commit |
| B10 Reports/transactions | Detailed filters, exports | Scoped server query |
| B11 Business settings | Currency, timezone, day cutoff, taxes, theme, notifications | Audit and effective version |
| B12 Activity/approvals | Filter immutable audit history | Secrets redacted |
| B13 Modules / subscription | Entitlement display | Billing integration deferred |
| B14 Support/data management | Export, backup status, help | Controlled retention/deletion, no silent impersonation |

### 4.1 Representative wireframes (static, not runtime screenshots)

```text
SALES                     OPEN TICKETS              KDS — KITCHEN
+----------------------+  +----------------------+  +----------------------+
| Store     Online     |  | Tickets        +     |  | Kitchen v    Online  |
| Search menu          |  | Search / Filter      |  | Waiting  Preparing   |
| All  Food  Drinks    |  | Sala 05     #0125    |  | Sala 05     Round 2  |
| [photo]   [photo]     |  | 5 items   245,000    |  | 2x Wings     04:12   |
| Wings     Coffee     |  | Preparing   24 min   |  | Note: no chili       |
| 45,000    25,000     |  | VIP         #0126    |  | [Start]              |
| [photo]   [photo]     |  | Bill requested       |  | VIP         Round 1  |
| 3 items     95,000   |  | [Open ticket]        |  | 1x Fish      08:21   |
| [View cart       >]  |  |                      |  | [Ready]              |
| Sell Tickets More    |  | Sell Tickets More    |  | Orders Ready More    |
+----------------------+  +----------------------+  +----------------------+
```

```text
OWNER HOME                         BACK OFFICE (DESKTOP)
+---------------------------+      +-------------+------------------------------+
| Kanghan Valley       Bell |      | Overview    | Store / Products      + Add  |
| All stores / Today        |      | Catalog     | Search | Category | Station |
| Net sales    7,500,000    |      | Operations  | [ ] Name   SKU  Price  State |
| [Sales trend]             |      | Employees   | [ ] Wings  FD1  45000  On    |
| Tickets 5 | Approvals 2   |      | Stations    | [ ] Fish   FD2  85000  On    |
| Stations 3| Printer issue |      | Printers    | Bulk edit / Import / Export |
| Cash / Transfer           |      | Settings    | Pagination / Detail drawer  |
| Home Tickets Reports More |      +-------------+------------------------------+
+---------------------------+
```

### 4.2 Key interaction details

Tap product once adds one unit if no required modifiers; otherwise open modifier sheet. Long press is optional shortcut, never the only path. Show quantity stepper and sticky total. Send uses a single command for all newly selected items, not one API request per tap. Staff chooses a named ticket only when required. New ticket creation and first order round must be atomic when sending from cart; do not leave an empty committed ticket on failure. Ticket details group by original round while displaying current allocation. Rename changes label only; current ticket label updates KDS and staff without sending a new cook command. Checkout uses prominent amount, exact cash shortcuts and confirmation; insufficient payment disables confirm. Unknown result displays “ກຳລັງກວດຜົນການຈ່າຍ — ຢ່າຮັບເງິນຊ້ຳ”.

## 5. Identity, access and SaaS tenancy / ການຈັດການສິດ

Tenant is a business boundary; a store is an operating branch; a register is a cash/receipt context; a device is an activated installation; a membership is a person's identity within a tenant. Owner can own several businesses. Staff and kitchen need no email; individual membership and PIN, not shared credentials. Platform support operator is a separate internal system identity, not a fourth restaurant role. No silent support impersonation. All queries, commands, events, exports and media require tenant/store scope.

### 5.1 Permission matrix (final V1)

Y = default allowed, G = individual Owner grant (default deny), A = request owner approval, S = assigned station only, N = prohibited. Owner actions still subject to domain rules, audit and step-up. Owner-only split, refund, full void cannot be delegated in V1.

| Action / key | Owner | Staff | Kitchen |
|---|:---:|:---:|:---:|
| ticket.read_all / ticket.create / ticket.append | Y | Y | N |
| ticket.rename / ticket.merge | Y | Y | N |
| ticket.split | Y | N | N |
| ticket.cancel_waiting | Y | Y | N |
| ticket.cancel_started | Y | A | N |
| ticket.bill_request / production.serve | Y | Y | N |
| ticket.void | Y | N | N |
| discount.apply | Y | G | N |
| payment.collect | Y | G | N |
| receipt.read / receipt.reprint | Y | G | N |
| payment.refund | Y | N | N |
| shift.open / shift.close / shift.cash_move | Y | G | N |
| shift.expected_cash.read | Y | G | N |
| production.read / start / ready / recall | Y | N | S |
| catalog.read (sale view) | Y | Y | N |
| catalog.availability.write | Y | G | N |
| catalog.write / station.manage / routing.manage | Y | N | N |
| printer.use (operational docs) | Y | G | S* |
| printer.manage / printer.retry_unknown | Y | N | N |
| employee.manage / device.revoke / permission.manage | Y | N | N |
| report.read / report.export | Y | G (scoped read) | N |
| audit.read / settings.manage / module.manage | Y | N | N |

* Kitchen may dispatch assigned production slips on configured device, not financial receipts. Grants restricted to relevant store and named capability; never elevate Kitchen to finance. No arbitrary roles. Staff defaults may be narrowed by owner, not grant owner-only capabilities. Server enforces each action even when UI hides button. Last owner cannot be disabled/deleted; support a second owner invitation and verified recovery. Staff checkout requires explicit confirmation; once fully settled closes automatically; only Owner voids unpaid bill.

### 5.2 Authentication and session lifecycle

Owner onboarding: verified email → credential/MFA/passkey enrollment → tenant → first store/register → catalog/staff/stations/printer. Use vetted Rust-compatible auth implementation, threat model and recovery procedure; choose library during CORE-02. Password hashing Argon2id, unique salt, tuned cost. PIN is low entropy: use protected verifier, server-side secret/pepper where appropriate, per-account/device/network rate limits, block common PINs, secure enrollment. Do not store plaintext PIN/password/code/token. Personal activation code or QR: high-entropy random secret, one-time, bound to membership/store, 15-minute expiry proposed, atomic consumption, store only protected hash. Role comes from verified membership. Device obtains scoped credentials; access token short-lived, rotating refresh token with reuse detection and revocation; store secure mobile Keychain/Keystore-backed storage, web secure HttpOnly cookie + CSRF protection, no browser localStorage tokens. Require reauthentication/MFA for critical owner actions and recovery.

| Policy | Proposed default |
|---|---|
| PIN | 6 digits, rate-limit after 5 failures; timed backoff and owner recovery |
| Access token / maximum device session | 15 minutes / 30 days |
| Staff idle lock | 5 minutes, configurable within safe bounds |
| Kitchen idle lock | Configurable for monitored KDS display |
| Offline authorization | Maximum 8 hours, bound to user/device/scope; drafts and permitted cache only |
| Approval expiration | 2 minutes, single use, exact target/version/payload hash |

Remote revocation rejects next online request, disconnects WSS and removes newly unauthorized local cache at reconnect; cannot instantly reach offline device. Keep unresolved drafts encrypted/quarantined, not accessible to another employee. Offline verifier requires device-protected key, OS local protections and bounded grant; if safe implementation cannot be validated, disable offline unlock. Logout/role change cannot silently delete unsent work; owner-mediated recovery if needed. No secrets in telemetry. Approval: staff requests exact operation with reason and affected units/amount → owner sees details → reauth/approve or deny → server applies approved action atomically or consumes single-use approval on matching execution; revalidate latest permission and target version; stale/expired/replayed requests fail. Push message is a hint; no sensitive detail on lock screen by default.

## 6. Ticket, catalog and restaurant operations / ການຮັບ Order

### 6.1 Named ticket model

Ticket ID is immutable UUID; name is a human label (e.g., ສາລາ 05, VIP, ໂຕະ 02, Takeaway). Owner may create reusable presets, not table entities. Normalize trimmed display name for lookup; warn on duplicate active label and offer existing ticket; explicit duplicate creation allowed with short-ID disambiguation (do not auto-merge). Names may repeat across closed tickets. No table coordinates, floor IDs or mandatory table record. Store IDs are immutable. Ticket list includes open and checkout states, outstanding amount, creation time, last change, bill request and production summary; non-financial roles get redacted views.

```mermaid
stateDiagram-v2
  [*] --> DRAFT: local only
  DRAFT --> OPEN: commit first order
  OPEN --> OPEN: append / rename / bill request / split
  OPEN --> CHECKOUT: quote and lock
  CHECKOUT --> OPEN: safe cancel, no funds received
  CHECKOUT --> CLOSED: atomic settlement
  OPEN --> VOIDED: owner confirm + reason
  OPEN --> MERGED: source into target
  CLOSED --> [*]
  VOIDED --> [*]
  MERGED --> [*]
```

CLOSED requires committed full payment or approved zero-total checkout; do not create a fake cash tender for free sale. Refund is a separate financial event, never reopens ticket. DRAFT is not server ticket status. Payment states UNPAID, PENDING/REVIEW, PAID, REFUNDED (derived from ledger). Bill-request flag is independent, reset when new items change quote and notify staff. Production can continue after payment (takeaway). All terminal ticket states exclude modifications. Checkout lock may expire only after confirming no external funds collected; ambiguous cash/transfer remains REVIEW until authorized reconciliation.

### 6.2 Order round, immutable line and unit

On each confirmed send, server records round ID/number, original ticket ID, actor/device/time, immutable line snapshots (product name/SKU, quantity, price, selected options, tax profile, target station and notes). Each whole sellable unit has UUID and current ticket ID; each unit has at most one primary preparation job in V1. One product routes to one primary station (or explicitly no production). Category default, product override, explicit no-production override take precedence; missing route for production-required menu blocks send, not silent fallback. Optional printer copies do not create extra preparation jobs. Unit grouping in UI is presentation only. For future weighted retail, design a separate quantity model; cap units/command and quantity in V1 to prevent abuse.

Example: first round wings ×2 at 45,000 and orange juice ×2 at 20,000 = 130,000 LAK; second round fish ×1 at 85,000 = 215,000; third juice ×1 = 235,000. Only new round is routed. Stable IDs prevent duplicate cooking. Catalog price or station changes do not rewrite existing confirmed snapshots; future sends validate catalog version and expected price/options/route. If changed, show old/new and ask for confirmation.

### 6.3 Core business rules

| Rule | Required behavior |
|---|---|
| TKT-01 | Create named ticket + first round atomically; save local draft before network |
| TKT-02 | Append independent new units to still-open ticket; no overwrite of existing lines |
| TKT-03 | Rename preserves ID, version increments, publish current display label |
| TKT-04 | Merge unpaid OPEN tickets within same store/currency; lock IDs in consistent order, explicit target, mark source MERGED and retain provenance |
| TKT-05 | Owner split by selected unit IDs into new ticket; preserve original line/job IDs and discount/tax allocation, reject moving all units (merge workflow instead) |
| TKT-06 | No merge/split during checkout, after payment, across store, or if conflicting versions |
| TKT-07 | Before preparation, authorized staff can cancel units with reason; after start owner approval required; server locks job and rechecks status |
| TKT-08 | Full void Owner only, reason and warning; cancel outstanding production with events; no hard delete or receipt mutation |
| TKT-09 | Bill request flag may coexist with cooking; adding items invalidates printed bill quote |
| TKT-10 | Paid ticket remains visible to kitchen until work completed/cancelled via explicit authorized operational process; refund does not silently erase jobs |

Merge conserves all active units and amounts. Split reassigns selected units, not copied lines; keep source unit/round history and append per-unit transfer records. Preserve fixed discount/tax allocations exactly; no recalculation that changes combined amount. Ticket-level discounts allocated to units deterministically and cannot exceed eligible amount. If incompatible policy/currency/tax representation prevents conservation, reject and require owner review. No last-write-wins. Staff may add independent rounds on stale versions only if ticket remains OPEN, no unsafe move/merge/split or catalog/discount conflict since base version, and server revalidates. Other mutations require exact expected version. Concurrent start/cancel and checkout/add serialize using row locks and state validation.

## 7. Production stations & KDS / ຄົວ, ບານ້ຳ, ຄາເຟ່

Owner creates unlimited station types subject to plan quotas; default examples Kitchen, Bar, Cafe. They are configurations, not additional roles. Station has store, name, icon, active flag, KDS/print mode, target duration, assigned employees/devices and optional notification settings. A Kitchen member may be assigned to more than one station; display one or a combined authorized inbox. Owner may view all and operate any station. Kitchen receives only product name, quantity, modifiers, notes, ticket name/ID, round, time and production status; no price, payment, discount, reports or unauthorized catalog. A station cannot be archived while outstanding jobs remain unless explicitly rerouted with audited recovery; already committed routing snapshots are immutable except a separate authorized transfer event.

| Job state | Allowed transition / actor |
|---|---|
| WAITING | Start by assigned kitchen/owner; cancel by authorized staff/owner |
| PREPARING | Ready by assigned kitchen/owner; cancel only with owner approval |
| READY | Served by staff/owner; recall to PREPARING by assigned kitchen/owner with reason; owner-approved cancel |
| SERVED | Terminal operational state; correction requires owner audit, never new order |
| CANCELLED | Terminal; remains visible in history and explicit cancellation notification |

Start/Ready may act on selected units or grouped units as one validated atomic command. Each job version checked. Display current ticket name after move/merge/split, preserve original round and job ID. Ready notification reaches authorized staff with handoff to S11. Staff acknowledges serving; multiple phones can see same state, server prevents duplicate completion. Use sound/vibration on new committed order only, deduplicate by event ID; optional foreground screen-awake while on shift, respect OS battery/notification policy. Background notification delivery is not guaranteed; reconnect/replay and foreground inbox are the reliable recovery path. Show last sync, waiting time and overdue labels. Timer uses server timestamps adjusted against local clock; elapsed = now minus queued/started; thresholds configurable per station/category/product, snapshot at job creation. Analytics: wait = start minus queued; prep = ready minus start; serve = served minus ready; total = served minus queued. Exclude cancelled units from completed metrics; disclose recall behavior and sample count.

**Example routing:** wings → Kitchen, juice → Bar, iced coffee → Cafe. Each creates one production job per unit; one order round can fan out to all three stations. Category route is default, item route overrides. Counter-only goods may use explicit no-production flag. KDS and printer are independent outputs: print failure does not cancel job; a printed slip is not a second order. If both enabled, staff coordinate through the same order/round identifiers. If outage requires paper workflow, reconcile manually produced units before releasing queued sends.

## 8. Printing & hardware / ຈັດການເຄື່ອງພິມ

### 8.1 Hardware gate and configuration

Current printer reference: DPDA M804 (exact model/interface/protocol not independently verified). Do not assume generic Bluetooth supports iOS. Phase 0 requires manufacturer/profile identification and actual physical tests. Android classic SPP only if device supports it; iOS via verified BLE protocol, MFi/vendor SDK, compatible LAN or AirPrint where supported. LAN ESC/POS is preferred for shared fixed stations if compatible; USB only after platform/device support validated. Provide connection profile, paper width 58/80 mm, character/raster mode, resolution, cutter/drawer capability, printer address/name, last-seen and test slip. Never expose pairing secrets or claim paper status if driver cannot report it. Use native adapter interface `discover/connect/test/send/queryStatus/disconnect` with capability flags and typed results. Hardware-independent renderer produces immutable document payload and raster Lao/Thai when encoding unsupported; test actual glyphs, line wrapping, logo and margins. Avoid unnecessary paper waste.

### 8.2 Routing and document types

| Document | Trigger | Content / destination |
|---|---|---|
| Production order | Confirmed new round | Ticket label, short ID, round, station, items/options/notes; configured station printer, no prices by default |
| Production cancellation / move | Approved cancel or label reassignment where configured | Explicit CANCEL / MOVE, original job/round reference; not a new cook slip |
| Bill | Staff requests unpaid quote | Item totals, discount/tax, amount due; mark UNPAID, cashier printer |
| Receipt | Committed settlement | Receipt ID/number, store details, snapshot, tender, change; cashier printer |
| Refund receipt | Committed reversal | Original receipt ref, amount, tender, reason; distinct document number |
| Test / NO SALE | Owner selects test | Clearly non-financial; no sale or drawer opening unless explicitly requested and supported |
| COPY | Authorized reprint | Original document reference, COPY label, reason, actor, timestamp |

Routing config is store-scoped; station route may have one primary and explicit additional copies (never implicit duplicates). Bind each printer to eligible dispatcher device(s), one active claim per job. Owner configures fallback; no automatic reroute after uncertain transmission. Receipt templates versioned, include logo, business contact, currency, locale, footer and legally required fields after compliance confirmation. Production slip original snapshot includes route/template revision. Reprints use original document data with copy metadata; do not recalculate historical price.

### 8.3 Durable queue and failure policy

```mermaid
stateDiagram-v2
  [*] --> PENDING
  PENDING --> SENDING: exclusive claim + lease
  SENDING --> ACCEPTED: transport accepted
  SENDING --> FAILED: known not sent
  SENDING --> UNKNOWN: crash / ambiguous transmission
  ACCEPTED --> CONFIRMED: physical confirmation if supported or operator verifies
  ACCEPTED --> UNKNOWN: uncertain output
  FAILED --> PENDING: safe retry
  UNKNOWN --> CONFIRMED: operator verifies paper
  UNKNOWN --> [*]: reviewed; authorized COPY is separate job
  CONFIRMED --> [*]
```

Logical print job unique by document key + printer route + revision; retries retain job ID. Claim token/fencing generation checked for every attempt. If dispatcher dies after starting transmission, expired lease leads UNKNOWN, not auto-retry. If known failure before bytes sent, safely retry same job with bounded backoff. If transport accepted but printer cannot confirm physical paper, display “Sent to printer; output unverified.” Only mark physical confirmation with trustworthy device result or operator evidence. Do not create a second payment or order due to printing failure. COPY requires permission and reason, creates separate child job. Retain immutable payload and attempt history; local spool reconciles with central queue; no competing dispatchers. No claim of exactly-once physical output on generic printers.

Acceptance: 10 actual consecutive test slips per supported OS/transport, Lao/Thai/English readable, long names and modifiers wrap, paper-out, reconnect, lost connection mid-send, duplicate claim, app kill, cutter/drawer if supported, cancel and COPY. Record model, firmware, phone OS, interface, driver, actual photos and failures. If M804 iPhone path fails, document supported Android/LAN alternative and owner approval before field rollout.

## 9. Financial engine & shifts / ການເງິນ

### 9.1 Monetary representation and calculation

Money is integer LAK (signed i64 in Rust, BIGINT PostgreSQL, INTEGER SQLite); use checked arithmetic with wider intermediate type for multiplication. JSON numeric values bounded to safe integer range; validate all amounts, quantities and aggregates. Percentages use integer basis points (10% = 1000 bps); policy specifies rounding scope and inclusive/exclusive tax. No binary floating-point accounting. Persist tax policy version, inclusive/exclusive flag, unit base and modifier price, discount/tax per unit, subtotal and final amount. Tax compliance and receipt requirements for Laos are unresolved production gates, not assumptions. Test using explicit synthetic no-tax and hypothetical tax fixtures.

| Step | Proposed algorithm (policy approval required) |
|---|---|
| 1 | Unit price = base + valid modifier deltas; nonnegative |
| 2 | Gross = sum active unit prices; voided units excluded |
| 3 | Apply permitted discount, cap at eligible gross; fixed or percent, deterministic precedence; V1 one ticket-level discount plus existing allocations |
| 4 | Allocate discount proportional to eligible unit amounts using integer quotient and largest remainder; stable UUID tie-break; sum equals exact discount |
| 5 | Tax per approved tax group/scope; exclusive tax = taxable base × rate; inclusive tax component = base × rate / (1 + rate); approved rounding; allocate remainder deterministically |
| 6 | Total due = net taxable/non-taxable amount + exclusive tax; inclusive tax already included |
| 7 | Mixed tenders sum exactly to due; cash applied = received minus change; transfer applied equals confirmed amount |

After a split, move unit allocations (including tax rounding remainder) with unit; combined pre/post totals identical. For new orders after a split, new adjustment explicitly applies only to eligible units; no silent recalculation of previously conserved allocations. On merge, carry existing allocations; changing discount later requires explicit reprice preview/permission/version. Reject incompatible currency/tax/policy conditions. Receipt lines include per-unit financial snapshots. Zero-total sale permitted only with explicit authorization and confirmed receipt, zero payment amount and no tender rows. Refund full amount by original tender allocation; if a transfer reversal is manual, record verified action/reference, not an automatic bank API call. Never infer received bank money from a screenshot alone.

**Example A — no tax:** gross 350,000, discount 35,000, due 315,000; transfer 100,000, cash received 250,000, applied cash 215,000, change 35,000. Sum applied = 315,000. **Example B:** gross 265,000, discount 26,500, due 238,500, cash received 250,000, change 11,500. **Example C — hypothetical exclusive 10% tax:** gross 350,000, discount 35,000, taxable base 315,000, tax 31,500, due 346,500. This is a calculation example, not a statement of local law.

### 9.2 Checkout, refund and reconciliation

Checkout: user with `payment.collect` requests quote for expected ticket version; backend locks eligible ticket, computes final amounts and checkout ID; confirm amount and tender choices; record manual transfer verification by authorized user after checking actual bank credit; commit payment, tenders, receipt, cash movement, ticket CLOSED, audit, print job/outbox together. Database uniqueness prevents multiple committed payments per ticket. If response lost, query original command/checkout status and retry original ID only. Never collect twice. If staff has physically collected cash or transfer and request failed/expired before server confirms, mark local/central REVIEW, hold ticket for owner reconciliation. Cancel/expire checkout only when known no funds collected; record reason and audit. No partial paid/deposit/credit state V1. Receipt numbering unique by store/document series; no promise of gapless legal numbering until rules confirmed.

Refund: owner selects original immutable receipt, sees amount and original tender breakdown, enters reason, reauthenticates and confirms full refund. Server locks payment/receipt, checks no prior refund, records reversal/refund tenders, refund receipt, cash ledger and audit atomically; original receipt unchanged. Actual external return is separate physical/bank action: unresolved result enters review, never silently marks refunded or repeats transfer. Partial refund V2. Refund does not automatically cancel preparation; handle remaining jobs as explicit operational action.

Shift: register belongs to store; one active shift per register. Authorized staff records opening float, cash in/out with reason, cash sales/refunds via immutable ledger, actual counted cash, expected amount and difference; optional blind count hides expected until count submitted. Close shift locks financial writes for that shift and checks unresolved checkout/refund actions; open tickets may remain for next shift. Correct discrepancy through separate adjustment with reason/approval, not editing prior entries. Net cash collected excludes change and refund as appropriate; do not count opening float twice. Formula: expected = opening + cash applied sales + cash in − cash refunds − cash out. Actual − expected = variance. Example: 500,000 + 3,250,000 + 100,000 − 50,000 − 250,000 = 3,550,000; actual 3,500,000 → −50,000. Report cash transfer separately; no fictitious cash movement.

### 9.3 Finance invariants

FIN-01 integer checked money; FIN-02 nonnegative sale and capped discount; FIN-03 server quote/version and no edits during checkout; FIN-04 exact tender sum and correct change; FIN-05 one settlement per ticket; FIN-06 immutable receipt/tenders and explicit reversal; FIN-07 no over-refund, V1 one full refund; FIN-08 physical cash/bank uncertain outcomes reconciled before retry; FIN-09 print failure never undoes payment; FIN-10 ledger/report reconciliation and shift close consistency. Owner cannot bypass these invariants through UI or API.

## 10. Back Office, Owner Dashboard & SaaS / ການບໍລິຫານ

Back Office desktop uses sidebar, header tenant/store, search, filters, compact data table, detail drawer, 25/50/100 pagination, bulk selections, confirm previews, saved filters, keyboard focus and shortcuts (Ctrl/Cmd+K search, Ctrl/Cmd+S save, Alt+N new, Esc close; avoid browser conflicts). On mobile use list and full-screen editor. All authoritative configuration edits require online access. Auto-save only local form drafts, not financial mutations. Undo only safe reversible configuration operations with audit. Product images compressed into thumbnails, cached by version; originals private. Product statuses AVAILABLE, SOLD_OUT, ARCHIVED; archiving preserves history; no deletion of referenced product. SKU unique within tenant (normalize case and whitespace), barcode optional, name, category, price, tax, image, options, store availability and route. Branch overrides apply before base price. Bulk edit validates every selected row and expected version; report errors before committing atomic batch or explicit chunk job with status; no silent partial success. Modifiers min/max selections, required group, price deltas, option ordering and historical snapshots. Dynamic station admin and membership assignments from Owner, not Kitchen privilege.

Import wizard: CSV/XLSX → map columns → validate SKU, price, duplicate rows, category, options, station, tax, data types → preview create/update counts, warnings/errors → Owner confirmation with import ID/hash/version → commit atomically for supported bounded file size. Reject formula execution, macros, malformed archives, oversized uploads and invalid rows; spreadsheet export neutralizes formula injection. SKU identifies existing product, no overwrite without explicit mode; duplicate replay returns original result. Export scoped catalog and reports, audit actor; secure time-limited download link. Test 157-item synthetic catalog and 5,000 item scale. Actual menu import file not included in this baseline.

Owner mobile: glance in 5 seconds target; Home shows selected branch/date, net sales, receipt count, average sale, outstanding tickets, approvals, station and printer issues; alerts prioritized, not every order. Tickets shows search, age/amount sort, current outstanding balance, detail and switch into POS. Reports show by item/category/employee/tender/date, refunds/discounts and shifts; production performance. Alerts permit exact-action approval, notification preferences, daily summary (suggest 22:00 Asia/Vientiane, configurable; not scheduled here). More includes role workspace switch, product sold-out, device/staff/stations and cash/shift actions. Owner view does not change identity when entering POS/KDS. Offline show last updated and cached authorized data, no sensitive approvals offline. Device online = last heartbeat within configured window, not proof employee at work; printer unknown distinct from paper-out.

| Metric | Definition (explicit data source) |
|---|---|
| Gross sales | Committed receipt gross before discounts, exclusive of separately reported tax per approved policy |
| Discounts | Sum receipt discount amounts for sale period |
| Net sales | Gross minus discounts minus refunded net sales; tax reported separately |
| Tax / refund tax | Immutable receipt and reversal tax components |
| Receipts count | Number of committed sale receipts in period; refund docs separately counted |
| Average sale | Net sales / sale receipt count, defined zero/no data when denominator zero; disclose refund treatment |
| Open ticket value | Current unpaid ticket total, not realized sales |
| Cash / transfer | Applied tenders net of corresponding refunds, not gross cash handed over |
| Shift variance | Actual counted minus expected ledger balance |
| KDS metrics | Jobs/units completed, wait/prep/serve durations and on-time rate; exclude cancelled |

Use store-local business date derived from UTC and configured cutoff, store timezone Asia/Vientiane default; persist business date at commit and version of cutoff. Refund reporting by refund business date with original receipt link; provide reconciliation across periods. Branch totals must not sum unlike currencies; V1 LAK per pilot, currency conversion separate future feature. Operating-days comparison (Fri–Sun pilot, configurable schedule) alongside calendar period comparisons. No profit claims without complete cost data. Derived report summaries rebuildable from immutable sources and deduplicated by event ID. Show projection watermark/last updated; report does not authorize payment.

Multi-tenant SaaS: per-tenant catalog/category/modifier shared, per-store price/availability, station/route, tickets/registers/shifts/devices/printers/receipts. Self onboarding and scoped exports. Entitlement check at API AND UI. Restaurant V1 with KDS optional for non-prep use; retail advanced functions, inventory, recipe cost, wholesale, resort, loyalty and subscription billing are deferred. Quotas per tenant, rate limits, isolated backup/restore and controlled account deletion/retention policies; legal retention must be confirmed before erase. Platform support access time-limited, approved, audited, separate identity and least privilege.

## 11. Database design & ERD / ຖານຂໍ້ມູນ

PostgreSQL authoritative, local SQLite cache, private object storage. This is a logical relational schema and key/constraint contract, not executed DDL. All tenant-owned rows include `tenant_id`; all store-owned rows additionally `store_id` even if abbreviated below. Tenant PK `(tenant_id,id)`, store PK `(tenant_id,store_id,id)`, global users PK `id`; relation FKs use matching composite scope. Stores PK `(tenant_id,id)`. Membership/store assignment must be checked, not inferred from ID. UUID client-generated for commands/drafts/entity creation; server UTC timestamptz; business date DATE. Money BIGINT integer LAK; positive unit quantity INTEGER; version BIGINT; enums via TEXT + CHECK; snapshot JSONB, not substitute for relations. SQLite maps IDs to TEXT, times UTC integer ms, money/boolean/version INTEGER, JSON TEXT. Sensitive data encrypted and access-scoped locally. Database migration owner separate from runtime role, no superuser/BYPASSRLS for runtime. RLS FORCE where appropriate, transaction-local authenticated context reset on pooled connections, authorized worker scope and integration tests.

```mermaid
erDiagram
  TENANTS ||--o{ STORES : owns
  USERS ||--o{ MEMBERSHIPS : joins
  TENANTS ||--o{ MEMBERSHIPS : includes
  STORES ||--o{ REGISTERS : contains
  STORES ||--o{ TICKETS : contains
  TICKETS ||--o{ ORDER_ROUNDS : originates
  ORDER_ROUNDS ||--o{ ORDER_LINES : contains
  ORDER_LINES ||--|{ ORDER_UNITS : expands
  TICKETS ||--o{ ORDER_UNITS : current_allocation
  ORDER_UNITS ||--o| PRODUCTION_JOBS : prepares
  STATIONS ||--o{ PRODUCTION_JOBS : receives
  TICKETS ||--o{ CHECKOUT_SESSIONS : quotes
  TICKETS ||--o| PAYMENTS : settles
  PAYMENTS ||--o{ PAYMENT_TENDERS : includes
  PAYMENTS ||--|| RECEIPTS : records
  RECEIPTS ||--o| REFUNDS : reverses
  REGISTERS ||--o{ SHIFTS : tracks
  SHIFTS ||--o{ CASH_MOVEMENTS : records
  PRINTERS ||--o{ PRINT_JOBS : receives
  PRINT_JOBS ||--o{ PRINT_ATTEMPTS : attempts
```

### 11.1 Logical data dictionary — identity, tenancy and catalog

Scope: G global; T tenant; S store. Columns omit inherited keys, created_at/updated_at where obvious. `id` UUID unless noted; reference IDs always scoped; nullable fields explicit when material. `version` starts 1 for mutable aggregates; lifecycle changes increment.

| Table / scope | Principal columns and constraints |
|---|---|
| users / G | id, normalized_email nullable unique, status; owner verified identity, staff may be email-less |
| owner_credentials / G | user_id PK/FK, password_verifier nullable, credential_version; passkey/MFA/recovery child records as chosen by vetted auth library |
| tenants / T | id, name, status, default_locale, created_at; tenant root PK id |
| stores / T | id, name, currency CHAR(3), timezone, day_cutoff TIME, status |
| store_settings / S | settings JSONB, version; one per store, schema validated |
| tenant_modules / T | module_key, enabled, limits JSONB; unique tenant+module |
| memberships / T | id, user_id FK, role OWNER/STAFF/KITCHEN, display_name, status, auth_version; unique tenant+user |
| employee_credentials / T | membership_id PK, pin_verifier, credential_version, lockout metadata; protected verifier |
| employee_permissions / T | membership_id, permission_key, allowed, optional store scope/limit; unique effective grant key |
| store_memberships / S | membership_id; unique membership/store |
| registers / S | id, name, receipt_series_id, active, version |
| devices / S | id, membership_id, register_id nullable, name, platform, status, last_seen_at, revoked_at |
| device_sessions / S | id, device_id, membership_id, refresh_token_hash, family_id, expires_at, revoked_at; rotation/reuse protection |
| activation_codes / S | id, membership_id, token_hash unique, expires_at, used_at; consume atomically |
| categories / T | id, name, sort_order, archived_at, version |
| products / T | id, category_id, name, normalized_sku, barcode nullable, base_price, tax_profile_id nullable, image_key, archived_at, version; unique normalized SKU |
| store_products / S | product_id, price_override nullable, availability, version; unique store+product |
| modifier_groups / T | id, name, min_select, max_select, version; min <= max |
| modifier_options / T | id, group_id, name, price_delta, active, sort_order |
| product_modifier_groups / T | product_id, group_id, sort_order; unique pair |
| tax_profiles / T | id, name, rate_bps, inclusive, rounding_policy, version |
| imports / T | id, file_key, file_hash, mode, status, preview JSONB, actor_id, version; commit idempotently |

### 11.2 Ticket, production and financial tables

| Table / scope | Principal columns and constraints |
|---|---|
| tickets / S | id, name, normalized_name, status, bill_requested, version, opened_by, opened_at, closed_at nullable, merged_into_id nullable |
| ticket_name_presets / S | id, name, sort_order, active; unique normalized preset |
| order_rounds / S | id, origin_ticket_id, round_no, actor_id, command_id, created_at; unique origin+round_no |
| order_lines / S | id, round_id, product_id, product_name, sku_snapshot, quantity, unit_price, station_id nullable, tax_snapshot, modifiers_snapshot, note; immutable |
| order_units / S | id, order_line_id, unit_no, current_ticket_id, voided_at nullable, void_reason nullable; unique line+unit_no |
| ticket_adjustments / S | id, origin_ticket_id, kind, amount, policy_snapshot, actor_id, supersedes_id nullable |
| unit_adjustments / S | adjustment_id, order_unit_id, allocated_amount; preserve immutable allocation versions and explicit superseding entries |
| ticket_transfers / S | id, from_ticket_id, to_ticket_id, type MERGE/SPLIT, actor_id, command_id, created_at |
| ticket_transfer_units / S | transfer_id, order_unit_id; unique pair; append-only history |
| stations / S | id, name, icon_key, target_seconds, kds_enabled, active, version |
| station_members / S | station_id, membership_id; enforce allowed store membership/Kitchen role |
| category_station_routes / S | category_id, station_id nullable, production_required, version; unique category/store |
| product_station_routes / S | product_id, station_id nullable, production_required, version; explicit override |
| production_jobs / S | id, order_unit_id, station_id, status, target_seconds, queued_at, started_at/ready_at/served_at nullable, version; unique unit primary job |
| production_events / S | id, job_id, from_status, to_status, actor_id, reason, created_at; append-only |
| checkout_sessions / S | id, ticket_id, ticket_version, total_due, status, actor_id, expires_at, quote snapshot, funds_review flag; one active lock/ticket |
| payment_attempts / S | id, checkout_id, command_id, outcome, reference, review_reason; ambiguous results tracked, no duplicate collection |
| payments / S | id, ticket_id, checkout_id, shift_id, amount, currency, committed_at; unique ticket and checkout |
| payment_tenders / S | id, payment_id, method CASH/TRANSFER, amount_applied, received_amount, change_amount, verification_type, verified_by nullable, reference nullable |
| receipt_series / S | id, document_type, next_no, version; transactional numbering scope |
| receipts / S | id, payment_id unique, series_id, receipt_no, subtotal, discount, tax, total, business_date, snapshot; unique series+number |
| receipt_lines / S | id, receipt_id, order_unit_id, gross, discount, tax, total, snapshot; immutable |
| refunds / S | id, receipt_id unique V1, shift_id, amount, reason, approved_by, committed_at; immutable |
| refund_tenders / S | id, refund_id, original_tender_id, method, amount, reference nullable; no over-reversal |
| refund_receipts / S | id, refund_id unique, series_id, document_no, business_date, snapshot; immutable |
| shifts / S | id, register_id, opened_by, opening_cash, expected_at_close nullable, actual_cash nullable, opened_at, closed_at nullable, version; one open/register |
| cash_movements / S | id, shift_id, type SALE/REFUND/IN/OUT/ADJUSTMENT, signed_amount, source_type, source_id, actor_id, reason, timestamp; unique financial source/type |

### 11.3 Printing, event, approval and reports tables

| Table / scope | Principal columns and constraints |
|---|---|
| printers / S | id, name, transport, profile, paper_width_mm, capability JSONB, active, version |
| printer_routes / S | id, printer_id, station_id nullable, document_type, copy_index, active, version |
| printer_bindings / S | printer_id, device_id, connection_config (no plaintext secret), active |
| receipt_templates / S | id, document_type, config JSONB, version |
| print_jobs / S | id, route_id, printer_id, document_key, revision, payload JSONB, status, copy_of nullable, lease_generation, lease_expires_at, reason; unique intended document/route/revision |
| print_attempts / S | id, job_id, device_id, attempt_no, lease_generation, outcome, diagnostic, created_at; unique job+attempt |
| processed_commands / T | command_id, store_id, actor_id, action, request_hash, result JSONB, created_at; unique tenant+command |
| store_stream_counters / S | last_cursor BIGINT; one row/store; transactionally incremented |
| store_event_stream / S | cursor, event_id UUID, event_type, aggregate_id, aggregate_version, audience metadata, payload, committed_at; unique cursor and event ID |
| outbox_events / S | event_id FK, delivery status, attempts, next_attempt_at, published_at; worker claims; one per event/consumer as needed |
| sync_cursors / S | device_id, membership_id, permission_epoch, last_cursor; scoped progress |
| audit_events / S or T | id, actor_id, device_id, action, target_type/id, request_id, before/after redacted, reason, created_at; append-only; tenant-only events separate nullable-store policy |
| approval_requests / S | id, requester_id, approver_id nullable, action, target_id, target_version, payload_hash, status, reason, expires_at, consumed_at |
| notification_preferences / T | membership_id, event_type, enabled, schedule/timezone; no secrets |
| push_endpoints / S | device_id, protected push token, active, updated_at |
| report_projection_offsets / S | projection_key, last_cursor; idempotent transactional apply |
| daily_sales_summary / S | business_date, gross, discount, tax, refund, net, receipt_count, watermark |
| product_sales_summary / S | business_date, product_id, quantity, net, watermark |
| employee_sales_summary / S | business_date, membership_id, role attribution, net, watermark |
| station_daily_metrics / S | business_date, station_id, completed, on_time, duration sums/counts, watermark |

All report summaries are rebuildable, not accounting authority. Receipt/ledger/audit/production events immutable after commit; enforce privileges/triggers as appropriate and allow controlled archival/retention only. Cross-row constraints (unit counts, tender sums, refund caps, allocation conservation, last owner) require transaction locks and tests, not ordinary single-row CHECK. Ensure FK indexes; partial unique active checkout/shift constraints; receipt series numbering; printer lease fencing. Parent deletes restricted for referenced historical rows. Use audit redaction and tenant retention schedules.

### 11.4 Illustrative DDL and RLS (not a complete migration)

```sql
CREATE TABLE tickets (
  tenant_id uuid NOT NULL,
  store_id uuid NOT NULL,
  id uuid NOT NULL,
  name text NOT NULL CHECK (length(trim(name)) > 0),
  status text NOT NULL DEFAULT 'OPEN' CHECK
    (status IN ('OPEN','CHECKOUT','CLOSED','VOIDED','MERGED')),
  bill_requested boolean NOT NULL DEFAULT false,
  version bigint NOT NULL DEFAULT 1 CHECK (version >= 1),
  opened_by uuid NOT NULL,
  opened_at timestamptz NOT NULL DEFAULT now(),
  closed_at timestamptz,
  merged_into_id uuid,
  PRIMARY KEY (tenant_id, store_id, id),
  FOREIGN KEY (tenant_id,store_id) REFERENCES stores(tenant_id,id),
  FOREIGN KEY (tenant_id,opened_by) REFERENCES memberships(tenant_id,id),
  FOREIGN KEY (tenant_id,store_id,merged_into_id)
    REFERENCES tickets(tenant_id,store_id,id),
  CHECK ((status = 'MERGED') = (merged_into_id IS NOT NULL)),
  CHECK (merged_into_id IS NULL OR merged_into_id <> id),
  CHECK ((status IN ('CLOSED','VOIDED','MERGED')) = (closed_at IS NOT NULL))
);
CREATE INDEX idx_open_tickets ON tickets
  (tenant_id,store_id,opened_at DESC) WHERE status IN ('OPEN','CHECKOUT');
ALTER TABLE tickets ENABLE ROW LEVEL SECURITY;
ALTER TABLE tickets FORCE ROW LEVEL SECURITY;
CREATE POLICY tenant_tickets ON tickets
  USING (tenant_id = NULLIF(current_setting('app.tenant_id',true),'')::uuid)
  WITH CHECK (tenant_id = NULLIF(current_setting('app.tenant_id',true),'')::uuid);
```

Application must add store authorization, membership validation and all parent schemas before running. RLS sample is tenant-only defense, not sufficient by itself. Use transaction-local `set_config` from authenticated server context, never raw client scope. Separate migration/admin roles; worker processes explicitly scope each transaction; test pool reuse and direct database role denial.

### 11.5 Indexes, migrations and local data

| Query | Index / strategy |
|---|---|
| Open ticket list | tenant/store/opened_at partial OPEN+CHECKOUT; normalized name search index as measured |
| Catalog SKU | unique tenant+normalized_sku; category and availability indexes |
| KDS inbox | tenant/store/station/status/queued_at, job version |
| Receipts / refunds | tenant/store/business_date, series+number unique |
| Shift ledger | tenant/store/shift_id/created_at, unique source |
| Print queue | tenant/store/printer/status/created_at and lease expiration |
| Events | tenant/store/cursor PK, outbox ready/next_attempt_at |
| Audit | tenant/store/created_at, target_id |

Use EXPLAIN ANALYZE on synthetic staging workloads; avoid indexing every column. Schema migration SQLx (server) and Drift (client), forward-compatible expand/migrate/contract, test clean install and old-version upgrade, backup+restore before risky changes, support app compatibility window and queued command versions. No automatic destructive reset when migration fails. Initial sizing estimate: 10 KB/receipt + 3 KB/order unit, 10 stores × 100 receipts × 156 days × 6 units → 156,000 receipts, 936,000 units, about 4.37 GB raw estimated transactional data; excludes indexes, WAL, backups and images; measure real growth. No sharding until evidence.

| SQLite table | Purpose |
|---|---|
| local_products/categories/modifiers | Versioned authorized catalog and thumbnails |
| local_tickets/order_units | Last confirmed ticket projection and allocation |
| local_production_jobs | Assigned KDS cache only |
| local_drafts/draft_lines | Persistent cart and editing intent, separate from confirmed data |
| pending_commands | command UUID, scope, actor, payload/schema version/hash, base version, state, retries, timestamps |
| local_command_results | durable confirmed or rejected result, reconciliation evidence |
| local_print_queue | Claimed jobs, attempt metadata, uncertain output recovery |
| local_sync_state | cursor, permission epoch, snapshot version, last sync |
| local_preferences | theme, locale, layout, notification preferences |

Enable SQLite foreign keys and transaction boundaries; use appropriate journal mode and durability settings tested under app kill. Separate sensitive credentials into OS secure storage. Pending drafts encrypted/protected, no cross-user leakage; retain quarantined drafts through logout/permission change with controlled owner recovery. On snapshot replacement update cache and cursor atomically, retain pending/drafts, remove unauthorized records.

## 12. API contract & synchronization / ການເຊື່ອມຕໍ່

REST `/v1`, JSON UTF-8, HTTPS only, OpenAPI 3.1 as contract source. WSS is a low-latency notification channel, never the sole durable event store. Version all commands/events and preserve backward compatibility for supported mobile versions. All store endpoints below use verified store scope (selected authenticated context or explicit route/header validated against membership); tenant IDs supplied by clients never establish authority. Consistent API shape: `{data, request_id}`; errors `{error:{code,message_key,details},request_id}`; pagination stable cursor and bounded limit. Do not return database/internal errors or secret data. Mutations require command UUID and applicable aggregate version; use command ID as idempotency key, do not accept inconsistent duplicate header/body. Auth/invite operations use specialized replay/rotation semantics.

### 12.1 Endpoint inventory

Method abbreviations: G GET, P POST, U PUT, H PATCH. All paths prefixed `/v1`. Scope checked server-side on every endpoint, and all outputs use audience-specific fields. The catalog/KDS read path does not expose financial fields to Kitchen. The complete machine-readable OpenAPI is an implementation task, not delivered as a validated artifact here.

| Domain | Method / endpoint | Contract / authorization |
|---|---|---|
| Auth | P /auth/register; P /auth/verify-email | Owner enrollment and email proof; rate limit |
| Auth | P /auth/login; P /auth/mfa/verify | Owner verified login and step-up |
| Auth | P /auth/recovery/start; P /auth/recovery/complete | Audited secure recovery; avoid account enumeration |
| Auth | P /auth/activate; P /auth/pin/verify | One-time device activation; individual PIN |
| Auth | P /auth/refresh; P /auth/logout | Rotate/revoke session |
| Auth | G /me; P /auth/select-store | Authorized identity, scope, permission epoch |
| Business | P /tenants; G /tenants | Verified Owner onboarding/list |
| Business | G/P /stores; H /stores/{id} | Authorized list / Owner create/edit |
| Business | G/P /registers; H /registers/{id} | Owner register management |
| Business | G/H /settings; G /modules | Scope settings / Owner updates |
| Catalog | G /catalog/snapshot | Versioned store sales catalog |
| Catalog | G/P /products; G/H /products/{id} | Read / owner create/edit, optimistic version |
| Catalog | P /products/bulk-update | Owner selected IDs + versions + patch |
| Catalog | G/P /categories; H /categories/{id} | Owner catalog CRUD/archive |
| Catalog | G/P /modifier-groups; H /modifier-groups/{id} | Owner options and rules |
| Catalog | G/P /tax-profiles; H /tax-profiles/{id} | Owner approved policy, versioned |
| Catalog | P /imports/preview; P /imports/{id}/commit | Owner upload/mapping/hash and confirmed commit |
| Catalog | G /imports/{id}; P /exports | Scoped job status / export request |
| Tickets | G /tickets; G /tickets/{id} | Authorized open list/detail |
| Tickets | P /tickets | Atomic named ticket + first round |
| Tickets | P /tickets/{id}/rounds | Append validated new items |
| Tickets | P /tickets/{id}/rename | Name/version, explicit duplicate confirmation |
| Tickets | P /tickets/merge | Source/target versions and IDs |
| Tickets | P /tickets/{id}/split | Owner, unit IDs, target name, expected version |
| Tickets | P /tickets/{id}/cancel-units | Units, reason, versions, approval if started |
| Tickets | P /tickets/{id}/bill-request | Flag, version, optional bill print |
| Tickets | P /tickets/{id}/void | Owner confirm/reason |
| Tickets | G/P /ticket-name-presets; H /ticket-name-presets/{id} | Read / owner manage presets |
| Production | G/P /stations; H /stations/{id} | Assigned read / Owner create/edit |
| Production | U /stations/{id}/members; U /station-routes | Owner assignment and routing overrides |
| Production | G /stations/{id}/jobs | Scoped redacted inbox |
| Production | P /jobs/{id}/start; P /jobs/{id}/ready | Assigned Kitchen/Owner, job version |
| Production | P /jobs/{id}/served; P /jobs/{id}/recall | Staff/Owner serve; assigned Kitchen/Owner recall |
| Production | P /jobs/batch-transition | Atomic selected job IDs+versions, validated action |
| Finance | P /tickets/{id}/checkout | Quote/lock version, permission, shift |
| Finance | G /checkouts/{id}; P /checkouts/{id}/commit | Recover state / atomic tender commit |
| Finance | P /checkouts/{id}/cancel; P /checkouts/{id}/review | Safe cancel / owner reconciliation |
| Finance | G /receipts; G /receipts/{id} | Scoped historical immutable receipt |
| Finance | P /receipts/{id}/refund | Owner full refund, reason, step-up, original tender reversal |
| Finance | G /shifts; P /shifts/open | Scope read / authorized opening float |
| Finance | P /shifts/{id}/movements; P /shifts/{id}/close | Cash movement / count and reconcile |
| Printing | G/P /printers; H /printers/{id} | Scoped read / Owner profile setup |
| Printing | U /printer-routes; U /printer-bindings | Owner routes and dispatcher bindings |
| Printing | G /print-jobs; P /print-jobs/{id}/claim | Authorized queue / exclusive dispatcher claim |
| Printing | P /print-jobs/{id}/attempts | Fenced result and diagnostic |
| Printing | P /print-jobs/{id}/review; P /print-jobs/{id}/reprint | Owner uncertain review / authorized COPY |
| Printing | P /printers/{id}/test; U /receipt-templates | Non-financial test / Owner template |
| Management | G/P /employees; H /employees/{id} | Owner membership list/create/disable |
| Management | U /employees/{id}/permissions; U /employees/{id}/stations | Owner grants and scope |
| Management | P /activation-codes; G /devices | Owner invite and device list |
| Management | P /devices/{id}/revoke | Owner revoke session/device |
| Management | G/P /approvals; P /approvals/{id}/decision | Staff request; Owner exact decision |
| Management | G /audit-events | Owner scoped history |
| Reports | G /dashboard; G /reports/sales | Owner/scoped grant |
| Reports | G /reports/products; G /reports/payments | Item and tender breakdown |
| Reports | G /reports/shifts; G /reports/production | Reconciliation / station metrics |
| Notifications | G/U /notification-preferences; P /push-endpoints | Individual preferences / device registration |
| Sync | G /sync/snapshot; G /sync/events?after=cursor | Authorized consistent snapshot / replay |
| Sync | G /commands/{id} | Recover own or authorized command result |
| Sync | P /realtime/session; WSS /realtime | Short-lived credential, scoped event notification |
| Ops | G /health/live; G /health/ready | No business data; readiness gated |

### 12.2 Representative command contracts

Create-and-send request (`POST /v1/tickets`): generated ticket_id, command_id, name, `allow_duplicate_name` (default false), catalog_version, items. Existing-ticket append uses the same items plus expected_version. Never accept tenant/role authority or final amount from client. Each item includes product ID, quantity, expected price, modifier selection IDs and expected route/config version. Server resolves real price/route/tax from authorized catalog. The example UUIDs are placeholders.

```json
{
  "command_id": "5d04b6bd-fb6f-45b2-937d-eab200000001",
  "expected_version": 7,
  "catalog_version": 31,
  "items": [{
    "product_id": "9e62b8a1-30f1-45e1-9b2a-100000000001",
    "quantity": 2,
    "expected_unit_price_lak": 45000,
    "expected_route_version": 3,
    "modifier_option_ids": [],
    "note": "ບໍ່ເອົາເຜັດ"
  }]
}
```

Successful append: `{status:"committed", data:{ticket_version:8, round_no:3, added_total_lak:90000, ticket_total_lak:215000, production_jobs_created:2, event_cursor:106}, request_id:"req_example_001"}`. Response also includes stable IDs or authorized link to refreshed projection. A response loss is not proof of failure.

| Command | Required fields and response |
|---|---|
| Rename | command_id, expected_version, name, duplicate confirmation; returns same ID and next version |
| Merge | command_id, source IDs+versions, target ID+version; returns target version, source terminal IDs, conserved total |
| Split | command_id, source version, unit IDs, new ticket UUID/name; returns both versions and conserved allocations |
| Cancel units | command_id, ticket version, unit/job versions, reason, approval_id if required; returns cancelled IDs and updated total |
| Job transition | command_id, job IDs+versions, action, reason for recall; returns confirmed job states |
| Checkout create | command_id, expected ticket version, register/shift context; returns checkout ID, expiry, quote, frozen version |
| Checkout commit | command_id, checkout ID/version, tenders with applied/received amount, manual transfer verification, confirmation; returns payment/receipt ID and CLOSED ticket |
| Refund | command_id, receipt ID, reason, authorized step-up/verification, shift context; returns refund receipt and reversal IDs |
| Print claim/attempt | job ID, device ID from session, generation, outcome; returns queue state; reject stale claim |
| Approval | target ID/version, action, payload hash, reason, expiry; decision bound to exact payload and actor |

### 12.3 Transaction, errors and idempotency

Pipeline: authenticate → authorize current scope → validate schema and request hash → reserve/check command ID under unique key in transaction → lock business rows in documented order → validate version/state, compute → write state, units/jobs, print intent, ledger where applicable, audit, event stream/outbox and command result → commit all or rollback all → respond → asynchronous notification. Concurrent identical commands wait/recover stored result; same ID with different actor/action/payload hash conflicts; results returned only to currently authorized actor/scope. Deadlock/serialization retry bounded and preserves command ID. Keep dedup records at least as long as supported offline replay; for money/orders retain permanent immutable command identity or tombstone so old IDs cannot recreate transactions. Do not cache transient pre-commit error as successful result. Validation rejection remains visible for human resolution; new corrected payload needs a new command ID after old outcome known.

| HTTP | Stable code | Client behavior |
|---|---|---|
| 400 | INVALID_REQUEST | Correct field input |
| 401 | SESSION_EXPIRED / SESSION_REVOKED | Refresh or reauthenticate; stop writes if revoked |
| 403 | PERMISSION_DENIED / STATION_DENIED | Do not retry; show appropriate owner request if allowed |
| 404 | RESOURCE_NOT_FOUND | Avoid cross-tenant existence leaks |
| 409 | VERSION_CONFLICT / TICKET_LOCKED | Refresh, review; no overwrite |
| 409 | PRICE_CHANGED / ROUTE_CHANGED / PRODUCT_UNAVAILABLE | Preserve draft; show updated values and confirm |
| 409 | IDEMPOTENCY_CONFLICT / DUPLICATE_TICKET_NAME | Review ID/payload or explicitly choose existing/new label |
| 409 | APPROVAL_EXPIRED / PAYMENT_REVIEW_REQUIRED | Reapprove or reconcile; no duplicate funds |
| 410 | CURSOR_EXPIRED | Authorized full snapshot; retain drafts |
| 422 | BUSINESS_RULE_VIOLATION | Localized actionable reason |
| 429 | RATE_LIMITED | Respect Retry-After; backoff |
| 503 | TEMPORARY_UNAVAILABLE | Preserve command; bounded retry/recover outcome |

### 12.4 Durable event protocol

Store event cursor allocated in business transaction under a per-store counter row lock acquired after business-row locks. Multi-store mutations acquire relevant stream locks in sorted order; catalog edits emit affected store events transactionally within bounded tenant size. This serializes only cursor allocation/commit per store and avoids ordinary sequence gaps/commit-order races. Validate contention with load tests. Outbox worker publishes notifications only after commit; retry at-least-once. Snapshot uses repeatable-read transaction: state and store cursor from the same snapshot; client atomically installs state + cursor then replays after it. Each event has event_id, cursor, aggregate_id/version, type, schema_version, occurred_at, audience and authorized payload. Consumers dedup event ID and reject stale aggregate version; version gap triggers projection refresh. REST replay page includes `next_cursor`, `has_more`, permission epoch and high-watermark; server advances cursor over filtered events without revealing unauthorized payload; permission change requires fresh scoped snapshot/cache purge. Cursor bound to tenant/store/user scope. Store cursor order is not global ordering across stores. Long offline beyond retention → snapshot, never discard local commands.

| Event | Audience |
|---|---|
| ticket.created/updated/renamed/merged/split/voided | Owner, authorized Staff; production-specific label/allocation events to affected stations |
| production.created/started/ready/served/recalled/cancelled | Assigned Kitchen and authorized operational staff; no financial fields |
| payment.committed/refund.committed/shift.changed | Finance-authorized users only |
| catalog.updated/station.changed | Authorized scoped devices; redacted per role |
| print.status_changed | Authorized dispatcher and operational viewers |
| approval.requested/decided | Owner and requester (scoped) |
| permissions.changed/device.revoked | Affected sessions; disconnect/re-auth and snapshot |
| report.updated | Owner or explicitly granted read scope |

WSS handshake uses short-lived session credential, no long-lived secrets in query/logs, origin checks for web, bounded payload and heartbeat, reconnection with backoff. Recheck session/permission changes for live connection; server-side filter before serialization. Treat notifications as hints to fetch replay; missed or duplicate WSS frames cannot create duplicate orders. APNs/FCM optional hint path after device consent; no guarantee of background delivery. UI relies on replay and foreground synchronization.

### 12.5 Offline sync state machine and recovery

```mermaid
flowchart TD
  A[Draft / local SQLite transaction] --> B[Pending command: stable UUID]
  B --> C{Connected and authorized?}
  C -->|No| B
  C -->|Yes| D[Send / retry same command]
  D --> E{Server outcome}
  E -->|Committed| F[Atomic local projection + result + cursor reconciliation]
  E -->|Unknown| G[Query command or checkout status]
  G --> D
  E -->|Conflict / denied| H[Keep draft; explicit review]
  H --> I[New corrected command only after old outcome known]
  I --> B
```

Local command lifecycle: DRAFT, QUEUED, SENDING, UNKNOWN, COMMITTED, CONFLICT, REJECTED, QUARANTINED. Persist draft and command before optimistic pending display. Show confirmed server state separately from local changes. Retry exponential backoff with jitter and network awareness; per-ticket ordering for dependent commands, allow independent tickets in parallel. New offline send intent may sync after reconnect only if permission/catalog/target unchanged and no manual-paper reconciliation flag. If manual workflow started, hold queued work for review to avoid cooking twice. Never auto-settle money or change permissions offline. Reconcile response with local confirmed projection transactionally before deleting pending record; if process killed, replay same ID. On stale price/route/availability or merged/closed target, preserve draft, display conflict, allow explicit corrected command. Revoked actor commands rejected and quarantined. Cached ticket/KDS/report state marked stale, not live. Local gateway V2 needs fenced store authority, replication, loss/recovery plan and acceptance; no two active writers.

## 13. Infrastructure, performance and operations / Server

### 13.1 Deployment and environments

Pilot proposed starting capacity 2–4 vCPU, 4–8 GB RAM, 80 GB SSD/NVMe Linux LTS; measure before purchase. Candidate regions Bangkok, Singapore or another supported region: measure RTT/loss from actual Lao ISP/Wi-Fi/mobile and app end-to-end latency; choose by measured performance, cost, availability and recovery. No promise of free hosting or current prices. Containerized Rust API and worker, static Back Office build, Caddy reverse proxy, PostgreSQL private network/persistent volume, encrypted off-site backups/object storage. Expose HTTPS/WSS only; no public PostgreSQL port. DNS/TLS configured on approved domain; provider-independent migration documented. Caddy and database resource limits, readiness/health checks, connection pool initially conservative, tune via measurements. One VPS is a pilot single point of failure; production SLA/high availability later based on requirements and budget. No Redis/Kafka/microservices until profiling justifies.

| Environment | Data / release policy |
|---|---|
| Development | Local Docker, synthetic fixtures, independent credentials |
| Staging | Public or restricted test URL; separate DB/storage/signing; test-only banner, no real money; Android signed test build and iOS TestFlight |
| Production | Approved release, real data only after sign-off; separate secrets, restricted access, backups, alerts |

Secrets injected by environment/secret store, never committed; rotate, audit access, TLS, dependency scanning, signed artifacts. Branch protection, review, CI checks. Migration expand/contract, deploy compatible server first, mobile supported version window, then remove old contract after pending clients reconciled. Rollback app/server only if DB schema compatible; otherwise forward fix or carefully approved restore, never discard committed payments. Maintain old Loyverse fallback during trial, documented paper workflow on Internet failure, no duplicate reporting across systems.

### 13.2 Performance and observability

| Target (proposed p95) | Measurement boundary |
|---|---|
| Local tap feedback <=100 ms | Tap to visible feedback on agreed release-mode phone |
| Cached menu search <=100 ms | Input to displayed filtered results with 157 and 5,000 product fixtures |
| Warm cached POS startup <=1 sec | Foreground navigation to usable catalog, not cold OS startup |
| Order API server <=200 ms | Server receive to response on agreed load, excluding network RTT |
| Order to KDS <=1 sec | Connected committed order submit to visible station update, measured end-to-end |
| Owner live metrics <=2 sec | Commit to updated authorized projection on connected network |
| Correctness | Zero lost committed orders, duplicate payments or unauthorized rows in specified tests |

Baseline stress workload: 10 POS devices + 3 KDS + 1 Owner, 157 items, 100 open tickets, 4 order rounds/POS/minute, 5 units/round, 30 min = 1,200 rounds, 6,000 units, about 0.67 order writes/sec before other traffic. Add KDS transitions, checkout, report reads, printer claims, reconnect bursts and concurrent ticket edits. Run burst, degraded network (latency/loss/disconnect), 8-hour soak, 5,000 catalog items and increasing tenant count. Record p50/p95/p99, error rate, queue age, memory, CPU, DB query/pool, event lag and client jank; measure actual supported phones and restaurant network. Local-first avoids per-tap network; no assertion that Rust/Flutter alone guarantees speed. Use thumbnail cache, indexed queries, bounded pages, batching, stable widget keys, profile release builds, avoid full-page refresh and excessive polling.

Monitoring: structured request IDs and redacted logs, latency histograms, DB pool saturation, outbox lag, WSS reconnect rate, pending command backlog, crash reports, print uncertain outcomes, auth rate-limit events, storage and backup age. Alerts actionable, not every order; no PIN/token/customer sensitive data in logs. Readiness depends on required services; worker health separate. Report cache/projection watermark and last sync. Define retention and support access approval before commercial rollout.

### 13.3 Backup and runbooks

Proposed RPO <=15 min, RTO <=4 hours; validate with restore drill. Daily encrypted backups plus WAL/PITR where supported, separate credentials/off-site storage and retention policy, monitor failures and restore on isolated environment. Back up DB and necessary object metadata/assets; validate consistency. Audit access and deletion; do not restore production blindly over newer committed payments. Runbooks must cover API down, DB disk full, failed migration, lost device, network outage, printer unknown, duplicate-risk payment, sync conflict, credential incident and backup restore. Each runbook: symptoms, diagnostic IDs, safe containment, recovery, reconciliation, verification and owner communication. Old project deletion instruction applies to abandoned project only, not new POS business records or backups.

## 14. Development roadmap and AI task backlog / ແຜນພັດທະນາ

Product Owner approves business decisions and production release. Lead Engineer coordinates architecture/PRs. Flutter, Rust, QA and DevOps are work streams, not additional business roles or currently running agents. Parallelize only independent tasks; assign branch/worktree, avoid overlapping changes, shared contracts approved before integration. Sequence: Phase 0 foundation and hardware/speed feasibility; Phase 1 core identity/catalog; Phase 2 restaurant operations; Phase 3 finance; Phase 4 management; Phase 5 staging QA; Phase 6 no-real-money pilot; Phase 7 approved release. FIN-01 monetary helper may run during Phase 2 because split allocation depends on it. Gate review before progressing. All 32 tasks below start NOT VERIFIED; no software completion claim. Dependency graph is acyclic by design.

| Task | Work stream / depends on | Objective and acceptance evidence |
|---|---|---|
| FND-01 | DevOps / none | Inspect environment; initialize monorepo, lock toolchains, local DB/Docker, CI, contracts/docs. Clean checkout builds and commands recorded. |
| FND-02 | Flutter / FND-01 | Shared design system and real gallery; theme/localization/widget/golden/accessibility checks, Lao text verified. |
| FND-03 | Flutter+QA / FND-02 | Local catalog 157 fixture, cached search/cart/Drift, release profiling; p95 local targets and kill/restart draft recovery. |
| FND-04 | Flutter+QA / FND-01 | Identify M804 protocol; physical Android/iOS supported transport, Lao raster slip; document unsupported paths and fallback. |
| CORE-01 | Rust / FND-01 | Complete versioned PostgreSQL migrations, composite keys, RLS/runtime roles. Clean/upgrade and isolation tests. |
| CORE-02 | Rust / CORE-01 | Owner auth/recovery, employee activation/PIN/session/revoke; verify one-time code, rate limits, secure rotation. |
| CORE-03 | Rust / CORE-02 | Three roles, individual grants, station scope, exact approval, last owner; table-driven permission tests. |
| CORE-04 | Rust / CORE-01, CORE-03 | Catalog/price/options/tax/station routes/version and availability; snapshot historical-price tests. |
| CORE-05 | Flutter / FND-02, CORE-02, CORE-03 | Login, secure storage, one-app workspace, bounded offline grant; role/device tests. |
| OPS-01 | Rust / CORE-03, CORE-04 | Named ticket, atomic first round, immutable lines/units, append/rename; no floor dependency. |
| FIN-01 | Rust / OPS-01 | Checked integer money and deterministic allocations, tax fixtures; property tests conserve every kip. |
| OPS-02 | Rust / OPS-01, FIN-01, OPS-03 | Merge/split/cancel/bill/void and approval; stable jobs and amounts, concurrency tests. |
| OPS-03 | Rust / OPS-01, CORE-04 | Station jobs, state transitions, transactional cursor/outbox; no duplicate jobs, correct audience. |
| OPS-04 | Flutter+Rust / OPS-01, OPS-03, CORE-05 | Persistent command queue, snapshots, filtered replay, WSS, conflict handling; fault injection and cache purge. |
| OPS-05 | Flutter / FND-02, FND-03, CORE-05, OPS-02, OPS-04 | Real Sales/Tickets UI against staging; complete staff flow on both OS. |
| OPS-06 | Flutter / OPS-03, OPS-04 | Assigned KDS, timers, ready/serve notifications; routing and reconnect latency. |
| OPS-07 | Flutter+Rust / FND-04, OPS-03, OPS-04 | Printer setup/routing/queue/fencing/review; real slips and failure recovery. |
| FIN-02 | Rust / FIN-01, CORE-03, OPS-02 | Checkout lock, atomic tenders/receipt/ledger, review of uncertain money; double-pay tests. |
| FIN-03 | Rust / FIN-02 | Full refund, shift ledger/reconciliation; immutable history and cap tests. |
| FIN-04 | Flutter / FIN-02, FIN-03, OPS-05 | Checkout and receipt UI, change/recovery/shift; insufficient funds and unknown outcome handling. |
| FIN-05 | Flutter+Rust / OPS-07, FIN-02, FIN-03 | Bill/receipt/refund/COPY templates; printing never rolls back payment. |
| MGT-01 | Flutter+Rust / CORE-04, FND-02 | Back Office catalog, routes, bulk editing; changes sync to POS. |
| MGT-02 | Flutter+Rust / MGT-01 | CSV/XLSX mapping/validation/atomic import/export; malformed and replay tests. |
| MGT-03 | Flutter+Rust / CORE-02, CORE-03 | Employee/permissions/station/device/register management and onboarding; self-service evidence. |
| MGT-04 | Rust / FIN-03, OPS-03 | Rebuildable report projections, business days/branches; exact ledger reconciliation. |
| MGT-05 | Flutter / MGT-04, MGT-03, OPS-04 | Owner dashboard, alerts, approvals, preferences, stale state; branch scope verified. |
| QA-01 | QA / OPS-05, OPS-06, OPS-07, FIN-04, FIN-05, MGT-02, MGT-05 | Complete staging E2E, no mocks substituted for integrations. |
| QA-02 | QA / QA-01 | Security, concurrency and fault tests; no unresolved critical/high defects. |
| QA-03 | QA / QA-01, FND-04 | Physical iOS/Android, printer, latency/load/soak; recorded benchmarks and hardware evidence. |
| QA-04 | DevOps / QA-02, QA-03 | Staging deploy, backup/restore, migration and monitoring rehearsal; measured RPO/RTO. |
| QA-05 | Owner+QA / QA-04 | Three-day suggested synthetic pilot, staff feedback and owner acceptance; no critical defects. |
| REL-01 | DevOps+Owner / QA-05 | Confirm tax/compliance/production budget, signed release, monitoring and owner approval; no real-money test sale. |

Task numbering is stable even where dependency order differs. Acceptance evidence must include exact commit, changed files, executed commands, test logs, screenshots or physical evidence, limitations and blockers. A planned test is not passed. Keep task records in `docs/qa/<TASK>.md`; include requirement/test IDs. Define statuses TODO, IN_PROGRESS, REVIEW, VERIFIED, BLOCKED; only review evidence marks VERIFIED. Report failed tests and skipped cases honestly, do not reduce severity to ship.

### 14.1 Repository structure

```text
pos-platform/
  AGENTS.md
  apps/
    mobile/          # one app, Owner / Staff / Kitchen workspaces
    backoffice/      # Flutter Web
  packages/
    design_system/   # tokens, theme, components, patterns, tests
    domain/          # typed client domain models
    api_client/      # generated and reviewed OpenAPI client
    local_store/     # SQLite / Drift repositories and migrations
    sync_engine/     # commands, replay, conflicts
    printing/        # native adapters, raster, spool
    localization/    # Lao, English, Thai
  server/
    Cargo.toml
    crates/{api,domain,application,infrastructure,worker}/
    migrations/
  contracts/
    openapi.yaml
    events/          # versioned JSON schema
  tests/{integration,e2e,performance,fixtures}/
  deploy/{docker,compose,caddy,monitoring}/
  docs/{blueprint,adr,runbooks,qa}/
```

Independent build/deploy frontend/backend despite monorepo. Use feature/task branches and PR review; no unrelated refactor. Rust API routes thin, domain money/state pure where possible, SQLx transaction in application/infrastructure. Flutter feature presentation/repository/local data separated. Dependency versions pinned after checking available SDK/toolchain; do not copy obsolete versions blindly. Existing gallery source is optional reference, not a production dependency.

### 14.2 AGENTS.md — copy this section into repository root

```markdown
# POS Platform Engineering Instructions
Read docs/blueprint/POS_Master_Blueprint_v1.0.md before work.
Follow approved requirements and ADRs; report conflicts before changing rules.
Exactly OWNER, STAFF, KITCHEN. Named tickets only; no floor plan.
Dynamic production stations and menu routing; no finance in Kitchen.
Owner-only split, full void and refund; started cancellation needs owner approval.
Use one Flutter mobile app, Flutter Web, Rust/Axum, PostgreSQL, SQLite/Drift.
REST commands, committed cursor stream, durable outbox; WSS is notification.
Server-side tenant/store/role authorization for every protected operation.
Checked integer LAK, stable IDs, atomic transaction, idempotent retries.
Never modify committed financial records or silently discard local drafts.
Use shared design tokens, Lao-first localization and all UI states.
Do not expose secrets, production data or real credentials in logs or tests.
Implement one assigned task; verify dependencies and contract compatibility.
Write tests with code; record exact commands, actual results, changed files and commit.
Include UI screenshots and actual physical printer/device evidence where required.
Never report a mock, skipped test or unexecuted benchmark as verified.
Use synthetic data in development/staging; no real-money testing.
No destructive changes or production release without explicit owner approval.
Maintain backup, recovery and migration plans; preserve audit history.
```

### 14.3 Initial Codex prompt — copy to start implementation

```text
Act as lead software engineer for this restaurant-first POS platform.
Read the complete Master Blueprint v1.0 and create AGENTS.md from its appendix.
This is an original implementation inspired by familiar Loyverse workflows.
Do not revive the previous slow server-dependent web architecture.
Start with FND-01 only. Inspect the current workspace and available SDKs.
Confirm Flutter, Dart, Rust, PostgreSQL, Docker, Android and iOS build tooling.
Do not delete or overwrite any existing repository without explicit approval.
Initialize the approved monorepo, pinned dependencies, CI and development DB.
Create the 32-task backlog and ADR register, all tasks initially unverified.
Run actual validation commands; report missing tools and blocked tests honestly.
After review, prioritize FND-02/03 (local speed and gallery) and FND-04 (hardware).
Use the approved dependency graph; do not implement every module at once.
Write tests and preserve stable contracts, roles, tenant isolation and money rules.
Do not deploy production, charge real money, or claim unexecuted test success.
Report task ID, status, files, commit, commands, results, evidence, blockers,
remaining limitations and the next eligible task. Ask for approval at gates.
```

### 14.4 Per-task report template

```text
Task ID / requirement IDs / test IDs:
Branch / commit / implementation status:
Dependency evidence:
Summary and changed files:
Contracts and migrations changed:
Executed commands and actual results (pass/fail/skip):
UI screenshots / physical device and printer evidence (if applicable):
Security, data integrity and performance impact:
Known defects, limitations, untested scenarios, blockers:
Reviewer decision / next eligible task:
```

## 15. Testing, acceptance and release gates / ການທົດສອບ

Testing pyramid: many unit/property/widget/golden tests; real PostgreSQL integration, OpenAPI/event contracts, concurrency/fault/security tests; fewer full E2E and physical UAT. Use synthetic fixtures with deterministic seed, fixture schema, reset only isolated test DB. Test real release build on representative low-end Android and iPhone; emulator alone cannot verify hardware, touch latency, battery, background or Bluetooth. iOS requires macOS/Xcode, signing and physical device access. All tests below are planned; current verified result count zero for implementation.

### 15.1 Test matrix (scenario IDs and expected results)

| ID | Scenario / expected result |
|---|---|
| TKT-01 | Create + first round atomic; failed send leaves draft, no empty committed ticket |
| TKT-02 | Append two rounds; only new units produce jobs |
| TKT-03 | Rename/move; stable ID/job, KDS current label updates |
| TKT-04 | Merge same-store unpaid; source MERGED, target total conserved |
| TKT-05 | Owner split selected units; exact discount/tax conservation, no new jobs |
| TKT-06 | Reject paid/locked/cross-store merge/split and stale versions |
| TKT-07 | Race start vs cancel; one valid transition, owner approval if started |
| TKT-08 | Full void Owner only; reason and cancel events, audit preserved |
| TKT-09 | Bill request then add items; quote invalidated, no final receipt |
| TKT-10 | Takeaway paid before ready; job remains in KDS |
| KDS-01 | Kitchen/Bar/Cafe route from category and product overrides |
| KDS-02 | Start/ready selected quantities, no duplicate state transition |
| KDS-03 | Ready notification + serve confirmation; replay recovers missed hint |
| KDS-04 | Rename/merge/split while cooking; no duplicate job |
| KDS-05 | Station-scoped user cannot read other stations or financial payload |
| KDS-06 | Recall/cancel/overdue timers and production metrics audited |
| FIN-01 | Property-based checked integer totals, modifier price and overflow validation |
| FIN-02 | Fixed/percent discounts and deterministic tax allocation, rounding boundary |
| FIN-03 | Checkout locks exact version; competing append rejected or committed first |
| FIN-04 | Cash exact/change/insufficient, transfer and mixed sum exact |
| FIN-05 | Two devices checkout concurrently; one committed payment/receipt |
| FIN-06 | Lost response after commit; recover same receipt, immutable history |
| FIN-07 | Full refund owner-only; cap, same tender split, duplicate rejected |
| FIN-08 | Unknown physical funds; review required, no second collection/return |
| FIN-09 | Print failure after payment; no rollback or duplicate transaction |
| FIN-10 | Shift open/cash movements/refund/count/close; expected vs actual reconciles |
| PRT-01 | Actual M804 or approved alternative per OS/transport, 10 slips |
| PRT-02 | Lao/Thai/English glyphs, width 58/80, long line wrap, logo |
| PRT-03 | Category/product station route and explicit copies, no duplicate cook slip |
| PRT-04 | Printer offline/paper out/reconnect; known failure retry only |
| PRT-05 | Crash mid-send/expired lease; UNKNOWN; second dispatcher rejected |
| PRT-06 | Authorized COPY, original immutable, reason and attempt history |
| SYN-01 | Two staff append same open ticket; both independent rounds retained |
| SYN-02 | Same command retry/concurrent duplicate; same result; changed payload conflicts |
| SYN-03 | Kill/reboot while saving/sending; durable draft/queue survives |
| SYN-04 | Network loss/return, reconnect/replay; no hidden pending or lost event |
| SYN-05 | Stale price/route/sold-out; stop and review, no unauthorized auto-change |
| SYN-06 | Revoked user before sync; reject, quarantine draft, purge scope |
| SYN-07 | Cursor allocation race + snapshot boundary; no missed committed event |
| SYN-08 | Expired cursor full snapshot; pending retained and audience filtered |
| SYN-09 | Manual paper reconciliation; no duplicate cooking after reconnect |
| SEC-01 | Cross-tenant direct API/DB/media/export access denied; composite FK tests |
| SEC-02 | Cross-store, station and role permissions; Kitchen receives no finance |
| SEC-03 | Activation expires/one-time/replay; PIN throttled; session rotation/revoke |
| SEC-04 | Exact approval target/version, expiry, step-up and single-use; owner-only operations |
| SEC-05 | Audit append-only, no secrets; runtime cannot edit receipts/logs |
| SEC-06 | Last-owner protection, secure recovery, web CSRF, WSS revoked connection |
| SEC-07 | SQL injection, malformed payload, oversized file, rate limits and dependency scan |
| SEC-08 | Connection pool context reset, worker scope, offline grant expiry/cache purge |
| ADM-01 | Owner creates business/store/register, staff and station without manual DB edits |
| ADM-02 | Product price change affects future orders only; old snapshot immutable |
| ADM-03 | Sold-out/archived propagation, station override and assignment |
| ADM-04 | Bulk updates version-check every row, no silent partial edit |
| ADM-05 | CSV/XLSX preview valid/invalid rows, duplicate SKU, atomic commit and replay |
| ADM-06 | Secure scoped export, formula injection protection |
| ADM-07 | Store-specific price and availability isolated |
| ADM-08 | Module entitlement enforced at API and UI; support access audited |
| REP-01 | Report totals exactly match receipt/refund/tender and cash ledger fixtures |
| REP-02 | Business day cutoff/timezone/operating days and refund period correct |
| REP-03 | Branch filters, projection rebuild and dedup; no currency mixing |
| REP-04 | Owner live/stale state, approval and daily summary scope |
| UX-01 | All role screens responsive 320dp+, tablet, desktop; navigation consistent |
| UX-02 | Lao glyphs/font scaling, contrast, 48dp controls, VoiceOver/TalkBack |
| UX-03 | Loading/empty/error/offline/permission states and reduced motion |
| UX-04 | Local latency/search, no per-tap network, cached startup profiling |
| UX-05 | New staff first order <=5 min, average usability >=4/5 target |
| REC-01 | Clean DB install and upgrade migrations, local pending commands retained |
| REC-02 | Backup restore isolated, measured RPO/RTO, verify ledger and assets |
| REC-03 | Server crash after commit before publish; outbox recovered |
| REC-04 | Rollback compatible release, secrets/logs/monitoring and incident runbook |
| PERF-01 | Baseline 14 clients / 30 min, all agreed p95 and correctness targets |
| PERF-02 | Burst, 5,000 item search, degraded network and 8-hour soak |
| E2E-01 | Owner signup → tenant/store → catalog/stations → staff activation |
| E2E-02 | Staff order → station jobs → ready → served |
| E2E-03 | Concurrent staff append → both rounds visible |
| E2E-04 | Merge → Owner split → exact amounts, original jobs |
| E2E-05 | Cancel waiting → after-start approval → audit |
| E2E-06 | Mixed payment → receipt → full refund → reports |
| E2E-07 | Offline draft → kill → reconnect → conflict or commit |
| E2E-08 | Payment committed → printer unavailable → review/COPY |
| E2E-09 | Revoke staff/device → API/WSS/sync denial |
| E2E-10 | Open shift → sales/refund/cash-out → close → report reconciliation |

### 15.2 CI and review

On PR: formatting, lints, dependency and secret scan, Rust unit/property tests, PostgreSQL migration and integration tests, Flutter widget/golden/localization tests, OpenAPI/event schema compatibility, permission matrix and security tests. Build artifacts on supported runners (Android/Linux or macOS as appropriate; iOS macOS/Xcode). Deploy staging only on reviewed merge/configured approval, then integration/e2e on actual API. Production release requires owner approval and signed artifacts. Commands below are illustrative; run from actual configured workspaces; no claim executed here.

```bash
cargo fmt --all -- --check
cargo clippy --workspace --all-targets -- -D warnings
cargo test --workspace
# In each Flutter app/package with its configured test dependencies:
flutter analyze
flutter test
flutter test integration_test
flutter build apk --release
flutter build web --release
# iOS: supported macOS runner, signing, real-device/TestFlight verification.
```

Severity: P0 critical = lost order, incorrect money, unauthorized access, data loss; block release. P1 high = critical workflow fails, KDS/checkout/printer unsupported without approved fallback; block release. P2 medium = degraded noncritical feature, review and explicit acceptance. P3 low = minor polish; backlog. No unresolved P0/P1 in release, no unresolved critical/high security defects. Fix regression and attach evidence.

### 15.3 Quality gates and evidence

| Gate | Exit criteria |
|---|---|
| A Foundation | Actual toolchain/build, gallery and Lao UI, local speed profile, physical printer compatibility/fallback approved |
| B Core/operations | 3 roles, tenant isolation, tickets, station routing, concurrent append, sync/crash recovery, printer queue; no critical defects |
| C Finance | Synthetic cash/transfer/mixed/refund/shift tests, immutable receipt, unknown outcome recovery and exact ledger reconciliation |
| D Management/staging | Owner self-service setup, report rebuild, imports, all E2E, security/load/physical tests, migration and restore drill |
| E Field/production | Staff UAT, compliance, actual hardware, approved server budget and monitoring, recovery/rollback/training, owner sign-off |

Suggested restaurant pilot Fri–Sun (schedule not booked): Day 1 basic owner setup, staff login, menu/ticket/station routing/test print. Day 2 busy concurrent service, move/merge/split, KDS, network recovery. Day 3 synthetic checkout/refund/shift/report and feedback. Run separately from real orders or explicitly labeled shadow workflow with no kitchen duplication. Keep live money in Loyverse. Staff score 1–5 for speed, ease of ordering, search, ticket handling, clarity, comparison with familiar POS; target average >=4/5 and first order within 5 min. Capture failures, adjust and repeat if needed. Release only after all gates and verified evidence, not just an interactive checklist.

Release sign-off record: build/commit, test suite evidence, zero critical/high defects, finance reconciliation, device/printer support matrix, recovery drill results, tax/legal receipt policy, migration/rollback plan, staff training, staging vs production separation, actual owner approval and date. No sign-off has occurred as part of this document.

## 16. Decisions, outstanding risks & handoff / ສະຫຼຸບ

| Item | Status / next action |
|---|---|
| Three roles, named tickets, stations/menu routing | Final product requirements; supersede older prototypes |
| One mobile app, Flutter Web, Rust/PostgreSQL/SQLite | Selected engineering architecture; benchmark and toolchain verification pending |
| Design system | Tokens, components and screens specified; actual fonts, accessibility, golden and device QA pending |
| Printer DPDA M804 | Exact interface/firmware/iPhone compatibility unverified; FND-04 release blocker or approved alternative |
| Tax, receipt legal rules and retention | Owner/accounting/legal verification needed; synthetic tax examples not local law |
| Auth/passkey/recovery implementation | Select vetted Rust-compatible library, threat model and test during CORE-02 |
| Hosting region/cost | Measure actual Lao latency, quotes, uptime and recovery; no provider selected |
| LAN/offline settlement | Deferred V2; V1 drafts only; paper fallback with reconciliation |
| Database DDL and OpenAPI | Logical schema and endpoint contracts complete as design baseline; full executable migration/spec and integration tests pending |
| Branding, SaaS pricing/billing | Default visual direction selected; final brand/logo and commercial pricing later |
| Actual catalog | 157 items is a test target from earlier planning; actual verified import file not embedded |
| Existing prototype | Source gallery existed; not compiled/tested here; interactive chat demos not production components |
| Development progress | Design roadmap 16/16 first-pass consolidated; 32 tasks not verified; no production software, deployment, or actual test results claimed |

**ຂັ້ນຕໍ່ໄປ:** ນຳໄຟລ໌ Markdown ນີ້ໄປໄວ້ໃນ Repository ແລະໃຫ້ Codex ອ່ານທັງໝົດ. ເລີ່ມ FND-01 ກ່ອນ, ກວດຜົນຈິງ ແລ້ວຈຶ່ງໄປ Design System Gallery, Local Speed Prototype ແລະທົດສອບ Printer. ບໍ່ຄວນເລີ່ມຂຽນທຸກ Module ພ້ອມກັນ.

### Reference map

Prior design material: POS Rust/Flutter Blueprint v0.1 (26 Dec 2026), POS Blueprint v0.2 and v0.3, Component Gallery source prototype, and subsequent design discussions covering screens, tickets, KDS, printer, authentication, Back Office, Owner Dashboard, business rules, database, API and testing. This v1.0 reconciles those drafts and is the canonical design baseline. Reference links below are implementation reading resources retained from earlier discussions or stable official documentation entry points; not a new audit of current versions or compliance.

- Loyverse help center (workflow inspiration only): https://help.loyverse.com/
- Loyverse offline workflow: https://help.loyverse.com/help/offline-work-of-pos
- Flutter offline-first architecture: https://docs.flutter.dev/app-architecture/design-patterns/offline-first
- Flutter adaptive design: https://docs.flutter.dev/ui/adaptive-responsive
- PostgreSQL row security: https://www.postgresql.org/docs/current/ddl-rowsecurity.html
- PostgreSQL constraints: https://www.postgresql.org/docs/current/ddl-constraints.html
- PostgreSQL explicit locking: https://www.postgresql.org/docs/current/explicit-locking.html
- OpenAPI 3.1 specification: https://spec.openapis.org/oas/v3.1.0
- Axum documentation: https://docs.rs/axum/
- OWASP authentication and password storage guidance: https://cheatsheetseries.owasp.org/
- WCAG 2.2: https://www.w3.org/TR/WCAG22/

**End of Master Blueprint v1.0 — design handoff, not production certification.**
