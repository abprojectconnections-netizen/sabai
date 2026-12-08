# 0006 — Commission tax invoice from Sabai to partners

Status: **implemented, pending an accountant's confirmation of the assumptions marked ⚠️.** Follows the owner decision of
2026-12-07 (design 0004 rows 1 and 2): agent model, so the partner issues the tax invoice for the service to the customer
and Sabai issues a tax invoice to the partner **for its commission only**.

## What happens

1. Finance records **Sabai's legal entity** once (`PUT /portal/legal-entities/platform`) and each **partner's legal entity**
   (`PUT /portal/partners/{id}/legal-entity`): legal name, 13-digit tax ID (check digit validated), branch (00000 = head
   office), registered address, VAT registration and its effective date.
2. A **different person** verifies each entity against its registration documents (`POST /portal/legal-entities/{id}/verify`).
   Any later change sends the entity back to UNVERIFIED. Saving identical data keeps the verification.
3. After a settlement batch is **PAID**, a finance manager issues the commission tax invoice
   (`POST /portal/settlements/{id}/commission-invoice`, permission `tax_document.issue`). The staff settlement list offers
   the action `commission_invoice` on such rows.
4. Staff and the partner's owner/finance member can open the **printable page** (HTML; print or save as PDF from the
   browser). The partner's settlement list shows the invoice number. From the app, "เปิดใบกำกับภาษี" asks for a
   **5-minute signed link** (`POST …/print-link`) and opens it in the browser, which has no app sign-in: the link works
   for that one document only and anyone holding it can read the full tax IDs until it expires.

## Rules the code enforces

| Rule | Where |
|------|-------|
| Issued only for a PAID batch with a positive commission | `taxdoc.IssueCommissionInvoice` |
| Sabai's entity must be VERIFIED and VAT-registered on the Bangkok issue date; the partner's entity must be VERIFIED | same |
| One invoice per batch; a second call returns the same document | unique key `uq_tax_documents_commission_batch` (migration 000024) |
| Numbers consecutive per issuer and Bangkok calendar year: `CI2026-000001` | `document_sequences` (can only advance by one) |
| VAT = rate × commission / (1 + rate), rounded half away from zero; taxable = commission − VAT (the two add up exactly) | `taxdoc.SplitVAT`, rate from `tax_rates` |
| Party details are frozen at issue; later entity changes do not alter an issued invoice | `tax_document_parties` (no update/delete) |
| Issued documents cannot be changed or deleted; corrections are credit notes | existing triggers (000009) |
| Tax IDs stored encrypted (AES-256-GCM); JSON shows the last four digits; only the printable page shows them in full | `fieldcrypt`, `FIELD_ENCRYPTION_KEYS` |
| Retention: tax documents 5 years | `retention_policies` (already approved) |
| Every create/verify/issue is in the hash-chained financial audit log | `faudit` |

## ⚠️ Assumptions an accountant must confirm before real use

1. **Commission includes VAT.** The batch's commission (e.g. 10% of sales) is treated as VAT-inclusive, so the partner's
   payout does not change: 1,000.00 commission = 934.58 + VAT 65.42. If commission should be VAT-exclusive (VAT added on
   top and deducted from the payout), settlement and the invoice both change.
2. **Tax point = payout.** Sabai collects its commission by deducting it at payout, so the invoice is dated the day it is
   issued after payout. The document is titled "ใบกำกับภาษี" (not also "ใบเสร็จรับเงิน").
3. **Commission reversed by a later refund** is netted into the next batch (design 0004 row 10), which lowers that batch's
   commission. Whether a credit note against the earlier invoice is required instead is open; credit notes are not issued
   yet.
4. **Printed content** follows the full-form tax invoice items (title, issuer name/address/tax ID/branch, buyer
   name/address/tax ID/branch, number, date, description, value, VAT shown separately). e-Tax Invoice submission to the
   Revenue Department is not implemented.

## Not done yet

- Credit notes, e-Tax Invoice, PDF generated on the server (the HTML page is printable to PDF from any browser).
- Sabai's real legal entity data: to be entered by finance in each environment. Production needs its own
  `FIELD_ENCRYPTION_KEYS` from the secret manager; the keys in the local/test examples are for those environments only.
