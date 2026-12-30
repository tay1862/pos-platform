# FIN-02 checkout and atomic settlement

Base: `47aceb424f4613d93c970b7529b104c35d29099b`. Target: `fin/fin-02` into the combined development rehearsal branch. Independent review is required. Physical and deployment gates remain open.

## Contract and state

- `POST /v1/tickets/{id}/checkout` freezes the authoritative FIN-01 quote at the expected OPEN ticket version, using the OPS-02 per-unit allocations wherever they exist. A scoped active register and its specific open shift are required. Native staff must use their device's assigned register and hold the current amount-bounded `payment.collect` grant. The checkout ID is supplied by the client so recovery works even when the create response is lost.
- `GET /v1/checkouts/{id}` recovers the checkout, frozen quote and any committed payment/receipt IDs. The collector and authorized Owner can recover the checkout. Other staff cannot use its ID as authority. A different command body under an already committed ID conflicts.
- The proposed ten-minute checkout window is enforced using the server clock. Elapsed time alone never releases a ticket or establishes that no money changed hands. Cancel/expire requires explicit confirmation that no funds were collected. The collector can mark uncertainty as REVIEW; only the recent-MFA Owner can resolve it with recorded no-funds confirmation or settle the full verified amount already received. REVIEW is never silently changed back to collectible. The UI must recover after response loss or report uncertainty instead of collecting again.
- Commit uses the frozen quote, requires explicit confirmation, verifies each applied amount against FIN-01, and accepts cash, manually verified transfer or exact mixed tenders. Partial/deposit and over-transfer are rejected. A legitimate zero-total ticket requires explicit recent-MFA Owner authorization and zero tenders. No bank calls or claims about bank confirmation beyond the recorded human verification.
- Ticket, checkout, register, shift and receipt series are locked in that order. The payment, tenders, applied cash movement, receipt/lines, numbering, CLOSED ticket, audit, command result, scoped events, outbox and print intent commit together. Production jobs retain their state and identity. A redacted ticket event carries the state to ticket-authorized readers. The payment event is restricted to receipt-authorized members. Receipt detail is available by immutable ID.
- Active receipt routes get a durable PENDING job referencing the immutable receipt. With no active route, a distinct `receipt_print` outbox consumer retains the routing intent. Actual dispatch and route recovery belong to the printing work. An eventual device transport failure cannot reverse an already committed sale.

Migration 027 adds scoped register/shift and checkout version fields, freezes the fiscal quote, and protects retained attempts from edits and deletes. It preserves existing rows. A retained checkout without the typed FIN-02 context cannot be settled through the new API. No policy for live tax, legal receipt numbering or transfer providers is selected. FIN-03 owns the shift lifecycle, cash reconciliation and refunds.

## Validation

Pending final locally executed and hosted evidence.
