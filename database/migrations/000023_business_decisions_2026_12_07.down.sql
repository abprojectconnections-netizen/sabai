ALTER TABLE partner_contracts DROP CHECK ck_partner_contracts_frequency, DROP COLUMN settlement_frequency;

DELETE FROM tax_rates WHERE tax_code = 'VAT' AND effective_from = '2026-10-01' AND category_scope IS NULL;

DROP TRIGGER trg_commission_policies_nodelete;
DELETE FROM commission_policies WHERE scope = 'DEFAULT' AND policy_version = 2;
CREATE TRIGGER trg_commission_policies_nodelete BEFORE DELETE ON commission_policies FOR EACH ROW SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'commission_policies cannot be deleted';
UPDATE commission_policies SET effective_to = NULL WHERE scope = 'DEFAULT' AND policy_version = 1;

DROP TRIGGER trg_approval_limits_nodelete;
DELETE FROM approval_limits WHERE version = 2 AND effective_from = '2026-12-06 17:00:00';
CREATE TRIGGER trg_approval_limits_nodelete BEFORE DELETE ON approval_limits FOR EACH ROW SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'approval_limits cannot be deleted';
