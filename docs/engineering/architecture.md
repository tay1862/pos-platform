# Engineering architecture

The [Master Blueprint](../blueprint/POS_Master_Blueprint_v1.0.md) defines the approved stack and implementation order. The [ADR register](../adr/README.md) records the binding decisions. The descriptions below give the intended boundaries for work in this repository.

| Path | Boundary |
|---|---|
| `apps/mobile` | One Flutter app with Owner, Staff and Kitchen workspaces. Local interaction and reads use SQLite/Drift through the shared packages. |
| `apps/backoffice` | Flutter Web owner administration with a separately buildable static output. |
| `packages/` | Shared design and localization, typed client domain, API client, Drift local store, sync engine and native printing adapters. |
| `server/crates/api` | Axum HTTP parsing, authentication and transport responses. |
| `server/crates/application` | Scoped authorization, use cases, transaction orchestration. |
| `server/crates/domain` | Product invariants, state transitions and checked integer money. |
| `server/crates/infrastructure` | SQLx/PostgreSQL persistence and other transport adapters. |
| `server/crates/worker` | Asynchronous delivery from the committed event stream and outbox, including notification and report projection work. |
| `server/migrations` | Versioned SQLx product migrations beginning in CORE-01. |
| `contracts/` | Implemented OpenAPI 3.1 operations and versioned event schemas, traced to Blueprint §12. |
| `deploy/` | Local PostgreSQL Compose configuration now. Linux VPS packaging, Caddy and monitoring are governed by the later staging and release gates. |

The server is a Rust/Tokio modular monolith. PostgreSQL is authoritative for ticket and payment commits. Client reads use a scoped SQLite/Drift cache. Clients persist drafts and commands before submission and present confirmed server state separately. Server handlers validate identity and scope before use-case logic. The transaction commits canonical state, protected history, a deduplicated command result, a transactional store cursor and outbox intent. WSS is a hint to use REST replay. Snapshots and cursors must share a consistent PostgreSQL snapshot and be installed atomically on the client.

Use authenticated tenant/store/station scope, composite keys, RLS and a separate least-privileged runtime role when the corresponding tasks add protected data. Kitchen receives production data scoped to its stations. Keep committed receipt, tender and audit records immutable. Preserve stable units, money allocation, production job IDs and local drafts through recovery. Private media uses scoped S3-compatible storage. Clients communicate with the API over HTTPS/WSS in deployed environments. PostgreSQL stays on a private network.

The application and worker crates, client packages, product migration directory and production infrastructure paths mark the approved module boundaries. FND-01 implements the two operational probes and a local connectivity role only. Neither probe exposes business data. The event schema is declarative. Event publication and consumption arrive with OPS-03 and OPS-04.

Read Blueprint §§11–13 for authoritative consistency, data, recovery and infrastructure contracts and §15 for verification. Further changes follow the [backlog](../backlog.md). Use synthetic data in development, staging and the pilot. Owner approval is required for production release.
