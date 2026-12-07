# 0005 — Refund when a partner cannot serve a paid booking

Status: **APPROVED with the proposed defaults A–G (owner, 2026-12-07)** — implemented in migration 000022,
`refund.CreateForPartnerDecline`, `POST /portal/disputes/{id}/refund` and the staff dispute card.

## Problem

Since PR #32 a partner can say it cannot serve a paid booking (`POST /partner/{pid}/bookings/{bid}/decline`). That opens a
dispute with reason `PARTNER_DECLINED` and moves no money. Since PR #33 staff see these in their own queue.

What is missing is the refund itself. Today a refund can only be created by **the customer who booked**
(`refund.Create`), and the amount follows **the booking's cancellation terms** (`terms_json`: full refund inside the free
window, `refund_percent_after_deadline` after it). That is right when the customer cancels, and wrong when the partner
cancels: a customer whose trip is cancelled two days before the service date by the partner would only get the
"after deadline" percentage, or nothing, and has to ask for it themselves.

## Proposal

Staff open the refund **from the dispute**, for the **full remaining captured amount**, and it goes through the **same
approval and execution path** as every other refund.

```
partner: decline (reason)                      [exists, #32]
   -> dispute PARTNER_DECLINED, OPEN           [exists]
staff: POST /portal/disputes/{id}/refund       [new]
   -> refund_request UNDER_REVIEW, 100% of captured - already refunded, reason PARTNER_UNABLE_TO_SERVE
approver (limit covers the amount, not the requester): approve   [exists: Decide]
   -> execute: PSP refund, booking CANCELLED, history row          [exists: execute]
   -> dispute RESOLVED with the refund id; customer notified        [new, same transaction as the decision/execution]
settlement: commission reversal if the booking was already settled  [exists: reversalCandidates]
```

### Rules (proposed defaults — each is a decision below)

1. **Amount**: 100% of `captured_amount - refunded_amount`, ignoring the cancellation terms, because the customer did not
   cancel. Computed on the server from the payment row, never sent by the client.
2. **Never auto-approved**, whatever the amount: a person with a limit that covers it approves (existing
   `approval_limits`: refund officer ≤ 5,000; finance manager ≤ 50,000; above that two approvers including CFO).
3. **Separation of duties stays**: the staff member who opens it is recorded as `requested_by` and cannot approve it
   (existing `ErrSelfApproval`). The partner can never open, approve or see the refund amount beyond what the booking
   list already shows.
4. **Method**: `ORIGINAL_METHOD` only. Wallet credit needs the customer's own consent (open decision #3 in 0004), and staff
   must not choose it for them.
5. **Who may open it**: a new permission `refund.initiate`, granted to `STAFF` and `BOOKING_OFFICER`. Opening is not
   approving: neither role has `refund.approve`.
6. **Preconditions** (each a 409 otherwise): the dispute is `PARTNER_DECLINED` and `OPEN`/`IN_REVIEW`; the booking is
   `PAID` or `CONFIRMED`; no other refund for the booking is open; something is left to refund.
7. **Idempotent**: `Idempotency-Key` required, same as customer refunds.
8. **Audit**: `refund.requested` with `origin = PARTNER_DECLINED`, the dispute id and the 100% basis; the dispute gets the
   refund id in its resolution when the refund completes (or `REJECTED` notes if an approver rejects it, and the dispute
   stays open).
9. **Who pays**: the partner is not paid for a booking it did not serve. If the booking was not settled yet it is simply
   left out (fully refunded bookings are not settled). If it was settled already, the existing reversal returns the base
   and the commission at the original rate in the next batch (open decision #10 in 0004 applies unchanged).
   **No penalty fee** on the partner in this version: that needs its own ledger entry and contract terms.
10. **Customer notification**: "ร้านแจ้งว่าให้บริการไม่ได้ เราคืนเงินเต็มจำนวนให้แล้ว" when the refund completes — not
    before, so the app never promises money that an approver may still reject.

### What changes in code (after approval)

| Area | Change | Size |
|------|--------|------|
| `refund` | `CreateForPartnerDecline(staffID, disputeID, idemKey)`: rules 1, 2, 4, 6, 7, 8; reuses the insert and audit of `Create` | ~80 lines |
| `refund.execute` | after a completed refund whose origin is a dispute: dispute `RESOLVED` + customer notification, in the same transaction | ~20 lines |
| `portal` | `POST /portal/disputes/{id}/refund` behind `refund.initiate` | ~40 lines |
| migration | additive: `refund_requests.dispute_id CHAR(36) NULL` + FK + index (traceability); seed `refund.initiate` for STAFF and BOOKING_OFFICER; new reason code | 1 up + 1 down |
| app | staff dispute card: "คืนเงินเต็มจำนวน" button for PARTNER_DECLINED + PAID, with a confirm dialog showing the amount | small |
| tests | integration: full amount ignoring terms, never auto, requester cannot approve, partner/customer cannot call it, 409 preconditions, idempotency, dispute resolved and customer notified only after completion, settled booking reversed in the next batch; migration up/down | — |

## Decisions needed

| # | Question | Proposed default |
|---|----------|------------------|
| A | Full refund regardless of the booking's cancellation terms when the partner cannot serve? | Yes, 100% of what is left |
| B | Who may **open** it (not approve)? | STAFF and BOOKING_OFFICER (`refund.initiate`) |
| C | May it ever be auto-approved (e.g. ≤ 3,000)? | No, always a person |
| D | Wallet credit as an option? | No, original method only |
| E | Partner penalty or fee for declining? | None in this version |
| F | Customer notification wording and timing | Thai text above, sent when the refund completes |
| G | Keep the dispute open if an approver rejects the refund? | Yes, with the rejection note |

Reply with the answers (or "use the defaults") and the implementation follows as one PR, with the migration and its
rollback, tested against MySQL in CI, and not merged until you approve it.

## Follow-up (2026-12-07)

When a refund opened from a `PARTNER_DECLINED` dispute completes, the seats it releases are **not** put back on sale:
for each day of the booking (today or later) the remaining sales are closed (`quantity_total = quantity_sold`, so other
customers' bookings are untouched) and the closing is in the financial audit log
(`availability.closed_after_partner_decline`). The partner reopens a day itself from the partner portal.
