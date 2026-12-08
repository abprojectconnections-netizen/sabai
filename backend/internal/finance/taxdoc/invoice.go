package taxdoc

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"time"

	"github.com/google/uuid"
	"github.com/travel-super-app/backend/internal/finance/faudit"
	"github.com/travel-super-app/backend/internal/finance/money"
	"github.com/travel-super-app/backend/internal/finance/txopt"
)

var (
	ErrBatchNotFound     = errors.New("settlement batch not found")
	ErrBatchNotPaid      = errors.New("a commission tax invoice is issued once the batch is paid (the commission is collected at payout)")
	ErrNothingToInvoice  = errors.New("this batch has no commission to invoice")
	ErrIssuerNotReady    = errors.New("Sabai's legal entity must be recorded, verified and VAT-registered on the issue date")
	ErrRecipientNotReady = errors.New("the partner's legal entity must be recorded and verified")
	ErrNoVATRate         = errors.New("no VAT rate is in force on the issue date")
)

// SplitVAT splits a VAT-inclusive amount into its taxable value and VAT: vat = round(total*rate/(1+rate)) half away
// from zero, taxable = total - vat, so the two always add up to the amount actually charged.
func SplitVAT(total money.Amount, rate money.RateMicro) (taxable, vat money.Amount) {
	n := int64(total) * int64(rate)
	d := int64(1_000_000) + int64(rate)
	if n >= 0 {
		vat = money.Amount((2*n + d) / (2 * d))
	} else {
		vat = -money.Amount((-2*n + d) / (2 * d))
	}
	return total - vat, vat
}

// IssueCommissionInvoice issues Sabai's tax invoice to the partner for the commission of a paid settlement batch.
// Issuing is idempotent: a second call returns the document already issued (created = false).
//
// Assumption to be confirmed by an accountant (design 0006): the commission in the batch includes VAT, like the
// listed prices, so the partner's payout does not change; VAT is the 7/107 share of it.
func (s *Service) IssueCommissionInvoice(ctx context.Context, actorID, batchID string) (id string, created bool, err error) {
	tx, err := s.db.BeginTx(ctx, txopt.Financial)
	if err != nil {
		return "", false, err
	}
	defer tx.Rollback()
	var status, partnerID, from, to, commission string
	err = tx.QueryRowContext(ctx, `SELECT status, partner_id, DATE_FORMAT(period_from, '%Y-%m-%d'), DATE_FORMAT(period_to, '%Y-%m-%d'), CAST(commission_total AS CHAR)
		FROM partner_settlement_batches WHERE id = ? FOR UPDATE`, batchID).Scan(&status, &partnerID, &from, &to, &commission)
	if errors.Is(err, sql.ErrNoRows) {
		return "", false, ErrBatchNotFound
	}
	if err != nil {
		return "", false, err
	}
	var existing string
	if err := tx.QueryRowContext(ctx, "SELECT id FROM tax_documents WHERE commission_batch_key = ?", batchID).Scan(&existing); err == nil {
		return existing, false, nil
	} else if !errors.Is(err, sql.ErrNoRows) {
		return "", false, err
	}
	if status != "PAID" {
		return "", false, ErrBatchNotPaid
	}
	total, err := money.Parse(commission)
	if err != nil {
		return "", false, err
	}
	if total <= 0 {
		return "", false, ErrNothingToInvoice
	}
	now := time.Now().UTC()
	day := now.In(Bangkok).Format("2006-01-02")

	var issuer, issuerName, issuerBranch, issuerAddress string
	var issuerTax []byte
	err = tx.QueryRowContext(ctx, `SELECT id, legal_name, branch_code, registered_address, tax_id_enc FROM legal_entities
		WHERE entity_type = 'PLATFORM' AND verification_status = 'VERIFIED' AND vat_registered = 1 AND vat_effective_from <= ?
		AND tax_id_enc IS NOT NULL AND branch_code IS NOT NULL AND registered_address IS NOT NULL FOR UPDATE`, day).
		Scan(&issuer, &issuerName, &issuerBranch, &issuerAddress, &issuerTax)
	if errors.Is(err, sql.ErrNoRows) {
		return "", false, ErrIssuerNotReady
	}
	if err != nil {
		return "", false, err
	}
	var recipient, recipientName, recipientBranch, recipientAddress string
	var recipientTax []byte
	err = tx.QueryRowContext(ctx, `SELECT e.id, e.legal_name, e.branch_code, e.registered_address, e.tax_id_enc FROM partners p JOIN legal_entities e ON e.id = p.legal_entity_id
		WHERE p.id = ? AND e.verification_status = 'VERIFIED' AND e.tax_id_enc IS NOT NULL AND e.branch_code IS NOT NULL AND e.registered_address IS NOT NULL`, partnerID).
		Scan(&recipient, &recipientName, &recipientBranch, &recipientAddress, &recipientTax)
	if errors.Is(err, sql.ErrNoRows) {
		return "", false, ErrRecipientNotReady
	}
	if err != nil {
		return "", false, err
	}
	var rateID, rateStr string
	err = tx.QueryRowContext(ctx, `SELECT id, CAST(rate AS CHAR) FROM tax_rates WHERE tax_code = 'VAT' AND category_scope IS NULL
		AND effective_from <= ? AND (effective_to IS NULL OR effective_to >= ?) ORDER BY effective_from DESC LIMIT 1`, day, day).Scan(&rateID, &rateStr)
	if errors.Is(err, sql.ErrNoRows) {
		return "", false, ErrNoVATRate
	}
	if err != nil {
		return "", false, err
	}
	rate, err := money.ParseRate(rateStr)
	if err != nil {
		return "", false, err
	}
	taxable, vat := SplitVAT(total, rate)

	// Gap-free numbering per issuer and Bangkok calendar year: CI2026-000001, CI2026-000002, ...
	series := "CI" + now.In(Bangkok).Format("2006")
	if _, err := tx.ExecContext(ctx, "INSERT IGNORE INTO document_sequences (id, issuer_entity_id, series, last_number, updated_at) VALUES (?, ?, ?, 0, ?)",
		uuid.NewString(), issuer, series, now); err != nil {
		return "", false, err
	}
	var last int64
	if err := tx.QueryRowContext(ctx, "SELECT last_number FROM document_sequences WHERE issuer_entity_id = ? AND series = ? FOR UPDATE", issuer, series).Scan(&last); err != nil {
		return "", false, err
	}
	if _, err := tx.ExecContext(ctx, "UPDATE document_sequences SET last_number = last_number + 1, updated_at = ? WHERE issuer_entity_id = ? AND series = ?", now, issuer, series); err != nil {
		return "", false, err
	}
	number := fmt.Sprintf("%s-%06d", series, last+1)

	id = uuid.NewString()
	if _, err := tx.ExecContext(ctx, `INSERT INTO tax_documents (id, created_at, updated_at, document_type, issuer_entity_id, series, document_no, recipient_name,
		recipient_address, recipient_branch, issued_at, taxable_amount, vat_amount, total_amount, currency_code, settlement_batch_id, status)
		VALUES (?, ?, ?, 'COMMISSION_INVOICE', ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'THB', ?, 'ISSUED')`,
		id, now, now, issuer, series, number, recipientName, recipientAddress, recipientBranch, now, taxable.String(), vat.String(), total.String(), batchID); err != nil {
		return "", false, err
	}
	desc := fmt.Sprintf("ค่าบริการนายหน้า (ค่าคอมมิชชัน) จากการขายผ่าน Sabai งวด %s ถึง %s", from, to)
	if _, err := tx.ExecContext(ctx, `INSERT INTO tax_document_items (id, created_at, tax_document_id, description, quantity, unit_price, tax_rate_id, taxable_amount, vat_amount)
		VALUES (?, ?, ?, ?, 1, ?, ?, ?, ?)`, uuid.NewString(), now, id, desc, taxable.String(), rateID, taxable.String(), vat.String()); err != nil {
		return "", false, err
	}
	if _, err := tx.ExecContext(ctx, `INSERT INTO tax_document_parties (tax_document_id, created_at, issuer_name, issuer_tax_id_enc, issuer_branch, issuer_address, recipient_entity_id, recipient_tax_id_enc)
		VALUES (?, ?, ?, ?, ?, ?, ?, ?)`, id, now, issuerName, issuerTax, issuerBranch, issuerAddress, recipient, recipientTax); err != nil {
		return "", false, err
	}
	if err := faudit.Append(ctx, tx, faudit.Entry{ActorUserID: actorID, ActorType: "STAFF", EntityType: "tax_document", EntityID: id, Action: "tax_document.commission_invoice.issued",
		Changes: map[string]any{"document_no": number, "settlement_batch_id": batchID, "taxable": taxable.String(), "vat": vat.String(), "total": total.String()}, ReferenceID: batchID}); err != nil {
		return "", false, err
	}
	if err := tx.Commit(); err != nil {
		return "", false, err
	}
	return id, true, nil
}
