-- Reverts 000024. Refuses (by the existing no-delete triggers) when commission invoices were already issued:
-- issued tax documents are legal records and are never removed by a migration.
DROP TABLE tax_document_parties;
ALTER TABLE tax_documents DROP INDEX uq_tax_documents_commission_batch, DROP COLUMN commission_batch_key;
ALTER TABLE legal_entities
  DROP FOREIGN KEY fk_legal_entities_updated_by,
  DROP FOREIGN KEY fk_legal_entities_verified_by,
  DROP INDEX uq_legal_entities_platform,
  DROP COLUMN platform_key,
  DROP COLUMN verified_at,
  DROP COLUMN verified_by,
  DROP COLUMN updated_by,
  DROP COLUMN updated_at;
DELETE rp FROM role_permissions rp JOIN permissions p ON p.id = rp.permission_id WHERE p.code IN ('legal_entity.manage', 'tax_document.issue');
DELETE FROM permissions WHERE code IN ('legal_entity.manage', 'tax_document.issue');
