-- Owner decisions of 2026-12-15 (design 0004 rows 4 and 12). Data only.
-- Row 4: minimum retention for financial records and the audit trail = 5 years, the period the Accounting Act B.E. 2543
-- (s.14, accounting documents) and the Revenue Code (s.87/3, VAT records) set for the records these classes back.
-- CONSENT and PERSONAL_DATA stay PENDING_LEGAL_REVIEW: the PDPA sets no minimum, only "no longer than necessary",
-- so their period needs a lawyer. Row 12 (three different people per settlement) is already enforced; nothing to change.
UPDATE retention_policies
   SET min_retention_years = 5,
       legal_basis = 'Owner decision 2026-12-15 (0004 row 4): Accounting Act B.E. 2543 s.14 / Revenue Code s.87/3, 5 years',
       status = 'APPROVED'
 WHERE data_class IN ('PAYMENT','REFUND','SETTLEMENT','WALLET_LEDGER','AUDIT')
   AND status = 'PENDING_LEGAL_REVIEW';
