DELETE FROM role_permissions WHERE permission_id IN (SELECT id FROM permissions WHERE code = 'refund.initiate');
DELETE FROM permissions WHERE code = 'refund.initiate';
ALTER TABLE refund_requests
  DROP FOREIGN KEY fk_refund_requests_dispute,
  DROP INDEX idx_refund_requests_dispute,
  DROP COLUMN dispute_id;
