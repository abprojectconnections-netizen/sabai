-- Owner decisions of 2026-12-07 (design 0004 rows 1, 2, 3, 5, 6, 9, 11, 14, 16). Data and one additive column only.
-- Times: the new rules apply from 2026-12-07 00:00 Asia/Bangkok (= 2026-12-06 17:00 UTC), the day they were made, before any live sale.

-- Row 5: approval matrix APPROVED, with no automatic approval (AUTO tier = 0: every refund needs a person).
-- The other tiers keep the proposed amounts. New versions; version 1 stays as history.
INSERT INTO approval_limits (id, created_at, role_code, max_amount, currency_code, effective_from, version, status) VALUES
  (UUID(), UTC_TIMESTAMP(6), 'AUTO',            0.00,     'THB', '2026-12-06 17:00:00', 2, 'APPROVED'),
  (UUID(), UTC_TIMESTAMP(6), 'REFUND_OFFICER',  5000.00,  'THB', '2026-12-06 17:00:00', 2, 'APPROVED'),
  (UUID(), UTC_TIMESTAMP(6), 'FINANCE_MANAGER', 50000.00, 'THB', '2026-12-06 17:00:00', 2, 'APPROVED'),
  (UUID(), UTC_TIMESTAMP(6), 'CFO_CEO',         NULL,     'THB', '2026-12-06 17:00:00', 2, 'APPROVED');

-- Row 9: default commission 10% for bookings paid from 2026-12-07 (Bangkok). Version 1 (5%) stays ACTIVE for bookings paid
-- before then: the settlement picks the policy in force when the booking was paid, never the one in force at settlement.
UPDATE commission_policies SET effective_to = '2026-12-06 17:00:00.000000'
  WHERE scope = 'DEFAULT' AND policy_version = 1 AND effective_to IS NULL;
INSERT INTO commission_policies (id, created_at, scope, commission_type, rate, effective_from, policy_version, supersedes_id, status, approved_at)
SELECT UUID(), UTC_TIMESTAMP(6), 'DEFAULT', 'PERCENT', 0.100000, '2026-12-06 17:00:00.000000', 2, v1.id, 'ACTIVE', UTC_TIMESTAMP(6)
  FROM (SELECT id FROM commission_policies WHERE scope = 'DEFAULT' AND policy_version = 1) v1;

-- Row 2: prices are VAT-inclusive; VAT 7% (6.3% + local tax) by Royal Decree No. 807, 2026-10-01 to 2027-09-30.
-- A later extension or change is a new row; dates outside every row have no rate (tax documents refuse to compute).
INSERT INTO tax_rates (id, created_at, tax_code, rate, effective_from, effective_to, category_scope) VALUES
  (UUID(), UTC_TIMESTAMP(6), 'VAT', 0.070000, '2026-10-01', '2027-09-30', NULL);

-- Row 11: partners are paid once a month (one batch per calendar month). WEEKLY stays possible per contract.
ALTER TABLE partner_contracts
  ADD COLUMN settlement_frequency VARCHAR(10) NOT NULL DEFAULT 'MONTHLY' AFTER settlement_weekday,
  ADD CONSTRAINT ck_partner_contracts_frequency CHECK (settlement_frequency IN ('WEEKLY','MONTHLY'));
