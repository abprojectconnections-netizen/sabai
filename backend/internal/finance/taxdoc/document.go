package taxdoc

import (
	"bytes"
	"context"
	"database/sql"
	"embed"
	"errors"
	"fmt"
	"html/template"
	"strings"
	"time"

	"github.com/travel-super-app/backend/internal/finance/money"
)

type Item struct {
	Description string `json:"description"`
	Quantity    string `json:"quantity"`
	UnitPrice   string `json:"unit_price"`
	Taxable     string `json:"taxable_amount"`
	VAT         string `json:"vat_amount"`
	VATRate     string `json:"vat_rate"`
}

type Party struct {
	Name    string `json:"name"`
	TaxID   string `json:"tax_id"`
	Branch  string `json:"branch_code"`
	Address string `json:"address"`
}

// Document is an issued tax document with its parties as printed. Tax IDs are only filled by Load(…, true).
type Document struct {
	ID                string    `json:"id"`
	Type              string    `json:"document_type"`
	Number            string    `json:"document_no"`
	Status            string    `json:"status"`
	IssuedAt          time.Time `json:"issued_at"`
	IssueDate         string    `json:"issue_date"` // Bangkok calendar date printed on the document
	Issuer            Party     `json:"issuer"`
	Recipient         Party     `json:"recipient"`
	Taxable           string    `json:"taxable_amount"`
	VAT               string    `json:"vat_amount"`
	Total             string    `json:"total_amount"`
	Currency          string    `json:"currency_code"`
	SettlementBatchID string    `json:"settlement_batch_id"`
	PartnerID         string    `json:"partner_id"`
	Items             []Item    `json:"items"`
}

// Load reads a commission invoice. With taxIDs it decrypts both tax IDs (needs the field encryption key); without,
// they are shown as their last four digits only.
func (s *Service) Load(ctx context.Context, id string, taxIDs bool) (Document, error) {
	var d Document
	var issued string
	var issuerTax, recipientTax []byte
	err := s.db.QueryRowContext(ctx, `SELECT t.id, t.document_type, t.document_no, t.status, DATE_FORMAT(t.issued_at, '%Y-%m-%d %H:%i:%s.%f'),
		p.issuer_name, p.issuer_tax_id_enc, p.issuer_branch, p.issuer_address,
		t.recipient_name, p.recipient_tax_id_enc, t.recipient_branch, t.recipient_address,
		CAST(t.taxable_amount AS CHAR), CAST(t.vat_amount AS CHAR), CAST(t.total_amount AS CHAR), t.currency_code, t.settlement_batch_id, b.partner_id
		FROM tax_documents t JOIN tax_document_parties p ON p.tax_document_id = t.id JOIN partner_settlement_batches b ON b.id = t.settlement_batch_id
		WHERE t.id = ? AND t.document_type = 'COMMISSION_INVOICE'`, id).Scan(&d.ID, &d.Type, &d.Number, &d.Status, &issued,
		&d.Issuer.Name, &issuerTax, &d.Issuer.Branch, &d.Issuer.Address, &d.Recipient.Name, &recipientTax, &d.Recipient.Branch, &d.Recipient.Address,
		&d.Taxable, &d.VAT, &d.Total, &d.Currency, &d.SettlementBatchID, &d.PartnerID)
	if errors.Is(err, sql.ErrNoRows) {
		return d, ErrNotFound
	}
	if err != nil {
		return d, err
	}
	if d.IssuedAt, err = time.Parse("2006-01-02 15:04:05.000000", issued); err != nil {
		return d, err
	}
	d.IssueDate = d.IssuedAt.In(Bangkok).Format("2006-01-02")
	for _, x := range []struct {
		enc []byte
		dst *string
	}{{issuerTax, &d.Issuer.TaxID}, {recipientTax, &d.Recipient.TaxID}} {
		plain, err := s.keys.Decrypt(x.enc)
		switch {
		case err == nil && taxIDs:
			*x.dst = plain
		case err == nil:
			*x.dst = "*********" + plain[len(plain)-4:]
		case taxIDs:
			return d, err
		default:
			*x.dst = "(hidden)"
		}
	}
	rows, err := s.db.QueryContext(ctx, `SELECT i.description, CAST(i.quantity AS CHAR), CAST(i.unit_price AS CHAR), CAST(i.taxable_amount AS CHAR),
		CAST(i.vat_amount AS CHAR), COALESCE(CAST(r.rate AS CHAR), '') FROM tax_document_items i LEFT JOIN tax_rates r ON r.id = i.tax_rate_id
		WHERE i.tax_document_id = ? ORDER BY i.created_at, i.id`, id)
	if err != nil {
		return d, err
	}
	defer rows.Close()
	d.Items = []Item{}
	for rows.Next() {
		var it Item
		if err := rows.Scan(&it.Description, &it.Quantity, &it.UnitPrice, &it.Taxable, &it.VAT, &it.VATRate); err != nil {
			return d, err
		}
		d.Items = append(d.Items, it)
	}
	return d, rows.Err()
}

// CommissionInvoiceOf returns the id and number of a batch's commission invoice ("" when none was issued).
func (s *Service) CommissionInvoiceOf(ctx context.Context, batchID string) (id, number string, err error) {
	err = s.db.QueryRowContext(ctx, "SELECT id, document_no FROM tax_documents WHERE commission_batch_key = ?", batchID).Scan(&id, &number)
	if errors.Is(err, sql.ErrNoRows) {
		return "", "", nil
	}
	return id, number, err
}

//go:embed invoice.html
var templates embed.FS

var page = template.Must(template.New("invoice.html").Funcs(template.FuncMap{
	"branch": func(code string) string {
		if code == "00000" {
			return "สำนักงานใหญ่"
		}
		return "สาขาที่ " + code
	},
	"percent": func(rate string) string { // "0.070000" -> "7", "0.125000" -> "12.5"
		r, err := money.ParseRate(rate)
		if err != nil {
			return rate
		}
		return strings.TrimSuffix(strings.TrimRight(fmt.Sprintf("%d.%04d", r/10000, r%10000), "0"), ".")
	},
}).ParseFS(templates, "invoice.html"))

// RenderHTML prints the document as a self-contained HTML page (print or save as PDF from the browser).
func RenderHTML(d Document) ([]byte, error) {
	var b bytes.Buffer
	err := page.Execute(&b, d)
	return b.Bytes(), err
}
