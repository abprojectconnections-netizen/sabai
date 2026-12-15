UPDATE retention_policies
   SET min_retention_years = NULL, legal_basis = NULL, status = 'PENDING_LEGAL_REVIEW'
 WHERE data_class IN ('PAYMENT','REFUND','SETTLEMENT','WALLET_LEDGER','AUDIT')
   AND legal_basis LIKE 'Owner decision 2026-12-15%';
