# Architecture decision register

The fourteen accepted decisions below come from [Master Blueprint §1.3](../blueprint/POS_Master_Blueprint_v1.0.md). The blueprint remains authoritative. Decisions describe the approved design. Task evidence records what has shipped or been tested.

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

## Foundation selections and open decisions

[FND-01 toolchain selections](../engineering/development.md) pin reproducible implementation versions within the approved stack. The local operational probes and the initial event envelope are documented in [contracts](../../contracts/README.md).

Blueprint §2 lists authentication and hosting among foundation decisions. Its specific implementation and evidence requirements govern both choices. The [CORE-02 authentication decision](core-02-owner-auth.md) records the library and threat model required by §§5.2 and 16. Hosting is provider-independent. A region and provider require measured Lao network latency, cost, availability and recovery evidence (§§13 and 16). Tax policy, legal receipt and retention rules, production budget, and printer compatibility or fallback require their respective owner decisions and evidence.

The [CORE-03 authorization decision](core-03-authorization.md) records role enforcement, grant precedence, permission epochs, and last-Owner protection within the approved PostgreSQL architecture.

The [CORE-04 catalog decision](core-04-catalog.md) records branch versions, effective sale facts, scoped configuration and the transactional catalog event.

The [OPS-01 ticket decision](ops-01-tickets.md) records short IDs, duplicate-name advisory guards, atomic round limits, safe stale-version appends, and Kitchen audience exclusion.

The [OPS-03 production decision](ops-03-production.md) records immutable routing identity, scoped station projections, production state changes and the committed notification worker.

The [FIN-01 money decision](fin-01-money.md) records JSON-safe integer LAK bounds, pure `u128` ratio rounding, largest-remainder + ascending-UUID allocations, exclusive/inclusive tax identities, and kip-conserving split/merge/settlement invariants.

The [OPS-02 ticket transfer decision](ops-02-ticket-transfers.md) records stable whole-unit ownership, immutable original financial allocations, and exact conservation before split/merge.

For any approved architecture change, record the ADR, update the Master Blueprint with the owner-approved change, and review task, contract and deployment impact together.
