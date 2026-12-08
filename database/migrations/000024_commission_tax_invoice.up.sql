-- Commission tax invoices issued by Sabai to partners (design 0006; owner decision 2026-12-07, agent model).
-- Adds who manages and verifies legal entities, a single PLATFORM entity, frozen party details per document and
-- at most one commission invoice per settlement batch.

INSERT INTO permissions (id, created_at, updated_at, code, name, description) VALUES
  (UUID(), UTC_TIMESTAMP(6), UTC_TIMESTAMP(6), 'legal_entity.manage', 'Manage legal entities', 'Record and verify the tax identity of Sabai and of partners'),
  (UUID(), UTC_TIMESTAMP(6), UTC_TIMESTAMP(6), 'tax_document.issue', 'Issue tax documents', 'Issue numbered tax documents such as commission tax invoices');
INSERT INTO role_permissions (id, created_at, updated_at, role_id, permission_id)
SELECT UUID(), UTC_TIMESTAMP(6), UTC_TIMESTAMP(6), r.id, p.id FROM (
  SELECT 'FINANCE_MANAGER' role_code, 'legal_entity.manage' perm UNION ALL SELECT 'FINANCE_MANAGER', 'tax_document.issue'
  UNION ALL SELECT 'CFO_CEO', 'legal_entity.manage' UNION ALL SELECT 'CFO_CEO', 'tax_document.issue'
) m JOIN roles r ON r.code = m.role_code JOIN permissions p ON p.code = m.perm;

-- Who last changed an entity and who verified it (a different person, checked by the application).
-- Only one PLATFORM entity may exist: it is the issuer of Sabai's own tax documents.
ALTER TABLE legal_entities
  ADD COLUMN updated_at DATETIME(6) NULL,
  ADD COLUMN updated_by CHAR(36) NULL,
  ADD COLUMN verified_by CHAR(36) NULL,
  ADD COLUMN verified_at DATETIME(6) NULL,
  ADD COLUMN platform_key TINYINT GENERATED ALWAYS AS (IF(entity_type = 'PLATFORM', 1, NULL)) STORED,
  ADD UNIQUE KEY uq_legal_entities_platform (platform_key),
  ADD CONSTRAINT fk_legal_entities_updated_by FOREIGN KEY (updated_by) REFERENCES users(id),
  ADD CONSTRAINT fk_legal_entities_verified_by FOREIGN KEY (verified_by) REFERENCES users(id);

-- One commission invoice per settlement batch, enforced by the database (idempotent issuing).
ALTER TABLE tax_documents
  ADD COLUMN commission_batch_key CHAR(36) GENERATED ALWAYS AS (IF(document_type = 'COMMISSION_INVOICE', settlement_batch_id, NULL)) STORED,
  ADD UNIQUE KEY uq_tax_documents_commission_batch (commission_batch_key);

-- Party details as printed on the document, frozen at issue (the legal entity may change later).
-- Tax IDs are stored encrypted by the application (AES-256-GCM, FIELD_ENCRYPTION_KEY).
CREATE TABLE tax_document_parties (
  tax_document_id CHAR(36) NOT NULL,
  created_at DATETIME(6) NOT NULL,
  issuer_name VARCHAR(255) NOT NULL,
  issuer_tax_id_enc VARBINARY(512) NOT NULL,
  issuer_branch VARCHAR(10) NOT NULL,
  issuer_address TEXT NOT NULL,
  recipient_entity_id CHAR(36) NOT NULL,
  recipient_tax_id_enc VARBINARY(512) NOT NULL,
  PRIMARY KEY (tax_document_id),
  CONSTRAINT fk_tax_document_parties_doc FOREIGN KEY (tax_document_id) REFERENCES tax_documents(id),
  CONSTRAINT fk_tax_document_parties_recipient FOREIGN KEY (recipient_entity_id) REFERENCES legal_entities(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
CREATE TRIGGER trg_tax_document_parties_nou BEFORE UPDATE ON tax_document_parties FOR EACH ROW
  SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'tax_document_parties is immutable';
CREATE TRIGGER trg_tax_document_parties_nod BEFORE DELETE ON tax_document_parties FOR EACH ROW
  SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'tax_document_parties is immutable';
