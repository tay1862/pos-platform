# OPS-03 production jobs and notification outbox

This implementation follows Blueprint §§7 and 12 and ADR-06, ADR-08 and ADR-13. [Master Blueprint](../blueprint/POS_Master_Blueprint_v1.0.md)

## Unit identity and station scope

A confirmed round creates one primary job per routed order unit. It keeps the resolved station and snapshots the active station’s target duration. Explicit counter-only units create zero jobs. The round, units, job history, audit, stream entries, outbox and command receipt commit together. A repeated command reads its stored receipt under the existing actor and payload checks. Receipts stored before OPS-03 decode with a job count of zero. Existing units are preserved and require an explicit operational decision before any historical production is queued.

The station inbox joins a job to its stable unit, original round and current ticket. The projection includes only operational fields, including modifier names, timestamps and the station target snapshot. It includes outstanding work on a CLOSED ticket and offers a separate completed-history query. Owner can read any station in the selected store. Kitchen can read only active stations to which the current membership is assigned. Authorized Staff gets the job ID, version and status from the ticket view for handoff. Station updates and membership replacement require Owner authority and an expected version. An assignment change advances the affected Kitchen permission epoch. Archive requires all outstanding work to be resolved.

## Transaction order

Order commands keep their existing command and ticket locks and take shared station locks in station UUID order before inserting jobs. Production commands take the command lock, shared station locks in station UUID order, then job locks in job UUID order. CORE-03 approvals use the same job UUID lock order and keep their unit-ordered payloads. Validate every requested version and transition before changing the selection. Station configuration uses an exclusive station lock. Assignment writes serialize within the tenant before their station lock because assignment triggers can update shared membership rows. Commands reserve stream cursors after their business rows. OPS-02 must lock job rows in the same order when moving or cancelling units before allocating a stream cursor.

Start records the initial preparation timestamp. Recall requires an audited reason, preserves the initial start, and clears the current readiness timestamp. The next Ready sets a new readiness timestamp. Production history retains the earlier Ready and Recall. Report projections will define how to count recall cycles and elapsed time.

## Committed stream and notification worker

Production events carry station ID, allowed roles and the relevant operational capabilities. Replay needs to evaluate the current store, Staff `ticket.read_all` or the Kitchen `production.read` and station assignment before delivering payloads. Owner may see all within scope. Station and production payloads use explicit allowlists. A rename adds a label event per affected station while keeping existing job and original round IDs.

The ticket receipt’s `event_cursor` refers to its own ticket event. The production events in that same transaction occupy subsequent cursors. A replay consumer advances its checkpoint through authorized replay pages.

The worker reuses the restricted `pos_worker` database grants. It sets PostgreSQL scope from server-side store configuration, claims due committed rows with `SKIP LOCKED`, and issues a four-field PostgreSQL notification with tenant, store, event ID and cursor. Notification and the PUBLISHED update commit together. On error the transaction rolls back and the worker retries pending rows. PostgreSQL listeners can miss hints during a disconnect, so the committed event stream remains the replay source. [Local worker runbook](../runbooks/local-development.md#production-outbox)
