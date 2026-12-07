-- Design 0005 (decisions A-G answered "use the proposed defaults", 2026-12-07): staff open a full refund from a
-- PARTNER_DECLINED dispute. Additive only.
-- dispute_id ties such a refund to the dispute it settles (NULL for customer-requested refunds); at most one live link
-- is enforced in code (one open refund per booking), the FK and index are for traceability and lookups.
ALTER TABLE refund_requests
  ADD COLUMN dispute_id CHAR(36) NULL,
  ADD INDEX idx_refund_requests_dispute (dispute_id),
  ADD CONSTRAINT fk_refund_requests_dispute FOREIGN KEY (dispute_id) REFERENCES disputes(id);

-- Opening such a refund is not approving it: neither role below has refund.approve.
INSERT INTO permissions (id, created_at, updated_at, code, name, description) VALUES
  (UUID(), UTC_TIMESTAMP(6), UTC_TIMESTAMP(6), 'refund.initiate', 'Open a full refund for a booking the partner cannot serve',
   'Creates a refund request for approval; never approves or pays it');
INSERT INTO role_permissions (id, created_at, updated_at, role_id, permission_id)
SELECT UUID(), UTC_TIMESTAMP(6), UTC_TIMESTAMP(6), r.id, p.id FROM roles r JOIN permissions p ON p.code = 'refund.initiate'
WHERE r.code IN ('STAFF', 'BOOKING_OFFICER');
