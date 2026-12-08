// Package taxdoc keeps the tax identity of Sabai and of its partners (legal entities) and issues Sabai's commission
// tax invoices to partners (design 0006; owner decision 2026-12-07: agent model, prices include VAT 7%).
//
// Legal entities: a finance manager records them; a different person verifies them. Any change to a verified entity
// sends it back to UNVERIFIED. Tax IDs are stored encrypted (fieldcrypt) and only the last four digits are shown.
package taxdoc

import (
	"context"
	"database/sql"
	"errors"
	"regexp"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/google/uuid"
	"github.com/travel-super-app/backend/internal/finance/faudit"
	"github.com/travel-super-app/backend/internal/finance/txopt"
	"github.com/travel-super-app/backend/internal/platform/fieldcrypt"
)

var (
	ErrNotFound    = errors.New("not found")
	ErrInvalid     = errors.New("invalid input")
	ErrSoD         = errors.New("the person who last changed this legal entity cannot verify it")
	ErrNotVerified = errors.New("legal entity is not waiting for verification")
)

// Bangkok is the time zone of tax-document dates and numbering years.
var Bangkok = time.FixedZone("ICT", 7*3600)

type Service struct {
	db   *sql.DB
	keys *fieldcrypt.Keyring
}

func NewService(db *sql.DB, keys *fieldcrypt.Keyring) *Service { return &Service{db: db, keys: keys} }

type EntityInput struct {
	LegalName        string `json:"legal_name"`
	TaxID            string `json:"tax_id"`
	BranchCode       string `json:"branch_code"` // 5 digits; "00000" = head office (default)
	Address          string `json:"registered_address"`
	VATRegistered    bool   `json:"vat_registered"`
	VATEffectiveFrom string `json:"vat_effective_from"` // YYYY-MM-DD, required when VAT-registered
}

type Entity struct {
	ID                 string  `json:"id"`
	EntityType         string  `json:"entity_type"`
	LegalName          string  `json:"legal_name"`
	TaxIDLast4         *string `json:"tax_id_last4"`
	BranchCode         *string `json:"branch_code"`
	Address            *string `json:"registered_address"`
	VATRegistered      bool    `json:"vat_registered"`
	VATEffectiveFrom   *string `json:"vat_effective_from"`
	VerificationStatus string  `json:"verification_status"`
	UpdatedBy          *string `json:"updated_by"`
	VerifiedBy         *string `json:"verified_by"`
}

var (
	thirteen = regexp.MustCompile(`^[0-9]{13}$`)
	branch   = regexp.MustCompile(`^[0-9]{5}$`)
)

// ValidTaxID checks a Thai 13-digit tax identification number and its check digit.
func ValidTaxID(s string) bool {
	if !thirteen.MatchString(s) {
		return false
	}
	sum := 0
	for i := 0; i < 12; i++ {
		sum += int(s[i]-'0') * (13 - i)
	}
	return (11-sum%11)%10 == int(s[12]-'0')
}

// Normalize trims the input and checks it; the returned message is safe to show.
func (in *EntityInput) Normalize() (string, bool) {
	in.LegalName = strings.TrimSpace(in.LegalName)
	in.TaxID = strings.NewReplacer("-", "", " ", "").Replace(in.TaxID)
	in.BranchCode = strings.TrimSpace(in.BranchCode)
	in.Address = strings.TrimSpace(in.Address)
	in.VATEffectiveFrom = strings.TrimSpace(in.VATEffectiveFrom)
	if in.BranchCode == "" {
		in.BranchCode = "00000"
	}
	switch {
	case in.LegalName == "" || utf8.RuneCountInString(in.LegalName) > 255:
		return "legal_name is required (at most 255 characters)", false
	case !ValidTaxID(in.TaxID):
		return "tax_id must be a valid 13-digit Thai tax ID", false
	case !branch.MatchString(in.BranchCode):
		return "branch_code must be 5 digits (00000 = head office)", false
	case in.Address == "" || utf8.RuneCountInString(in.Address) > 1000:
		return "registered_address is required (at most 1000 characters)", false
	}
	if in.VATRegistered {
		if _, err := time.Parse("2006-01-02", in.VATEffectiveFrom); err != nil {
			return "vat_effective_from (YYYY-MM-DD) is required for a VAT-registered entity", false
		}
	} else if in.VATEffectiveFrom != "" {
		return "vat_effective_from is only for a VAT-registered entity", false
	}
	return "", true
}

const entityCols = `id, entity_type, legal_name, tax_id_last4, branch_code, registered_address, vat_registered,
	DATE_FORMAT(vat_effective_from, '%Y-%m-%d'), verification_status, updated_by, verified_by`

type rowScanner interface{ Scan(...any) error }

func scanEntity(r rowScanner) (Entity, error) {
	var e Entity
	err := r.Scan(&e.ID, &e.EntityType, &e.LegalName, &e.TaxIDLast4, &e.BranchCode, &e.Address, &e.VATRegistered, &e.VATEffectiveFrom,
		&e.VerificationStatus, &e.UpdatedBy, &e.VerifiedBy)
	if errors.Is(err, sql.ErrNoRows) {
		return e, ErrNotFound
	}
	return e, err
}

func (s *Service) Get(ctx context.Context, id string) (Entity, error) {
	return scanEntity(s.db.QueryRowContext(ctx, "SELECT "+entityCols+" FROM legal_entities WHERE id = ?", id))
}

// Platform returns Sabai's own legal entity (ErrNotFound until it is recorded).
func (s *Service) Platform(ctx context.Context) (Entity, error) {
	return scanEntity(s.db.QueryRowContext(ctx, "SELECT "+entityCols+" FROM legal_entities WHERE entity_type = 'PLATFORM'"))
}

// OfPartner returns the legal entity linked to a partner (ErrNotFound when the partner or the link is missing).
func (s *Service) OfPartner(ctx context.Context, partnerID string) (Entity, error) {
	return scanEntity(s.db.QueryRowContext(ctx, "SELECT "+entityCols+" FROM legal_entities WHERE id = (SELECT legal_entity_id FROM partners WHERE id = ? AND deleted_at IS NULL)", partnerID))
}

// SetPlatform records or changes Sabai's legal entity.
func (s *Service) SetPlatform(ctx context.Context, actorID string, in EntityInput) (Entity, error) {
	return s.set(ctx, actorID, "PLATFORM", "", in)
}

// SetPartner records or changes a partner's legal entity and links it to the partner.
func (s *Service) SetPartner(ctx context.Context, actorID, partnerID string, in EntityInput) (Entity, error) {
	return s.set(ctx, actorID, "PARTNER", partnerID, in)
}

func (s *Service) set(ctx context.Context, actorID, kind, partnerID string, in EntityInput) (Entity, error) {
	if _, ok := in.Normalize(); !ok {
		return Entity{}, ErrInvalid
	}
	tx, err := s.db.BeginTx(ctx, txopt.Financial)
	if err != nil {
		return Entity{}, err
	}
	defer tx.Rollback()
	var id sql.NullString
	if kind == "PLATFORM" {
		err = tx.QueryRowContext(ctx, "SELECT id FROM legal_entities WHERE entity_type = 'PLATFORM' FOR UPDATE").Scan(&id)
	} else {
		err = tx.QueryRowContext(ctx, "SELECT legal_entity_id FROM partners WHERE id = ? AND deleted_at IS NULL FOR UPDATE", partnerID).Scan(&id)
		if errors.Is(err, sql.ErrNoRows) {
			return Entity{}, ErrNotFound
		}
	}
	if err != nil && !errors.Is(err, sql.ErrNoRows) {
		return Entity{}, err
	}
	var from any
	if in.VATRegistered {
		from = in.VATEffectiveFrom
	}
	now := time.Now().UTC()
	action := "legal_entity.updated"
	if id.Valid {
		var cur Entity
		var enc []byte
		if err := tx.QueryRowContext(ctx, "SELECT legal_name, branch_code, registered_address, vat_registered, DATE_FORMAT(vat_effective_from, '%Y-%m-%d'), tax_id_enc FROM legal_entities WHERE id = ? FOR UPDATE", id.String).
			Scan(&cur.LegalName, &cur.BranchCode, &cur.Address, &cur.VATRegistered, &cur.VATEffectiveFrom, &enc); err != nil {
			return Entity{}, err
		}
		same := cur.LegalName == in.LegalName && deref(cur.BranchCode) == in.BranchCode && deref(cur.Address) == in.Address &&
			cur.VATRegistered == in.VATRegistered && deref(cur.VATEffectiveFrom) == in.VATEffectiveFrom
		if same && enc == nil {
			same = false // recorded outside this service: store the tax ID now
		} else if same {
			old, err := s.keys.Decrypt(enc)
			if err != nil {
				return Entity{}, err
			}
			same = old == in.TaxID
		}
		if same { // nothing changed: keep the verification
			if err := tx.Commit(); err != nil {
				return Entity{}, err
			}
			return s.Get(ctx, id.String)
		}
	} else {
		id = sql.NullString{String: uuid.NewString(), Valid: true}
		action = "legal_entity.created"
		if _, err := tx.ExecContext(ctx, "INSERT INTO legal_entities (id, created_at, entity_type, legal_name) VALUES (?, ?, ?, ?)", id.String, now, kind, in.LegalName); err != nil {
			return Entity{}, err
		}
		if kind == "PARTNER" {
			if _, err := tx.ExecContext(ctx, "UPDATE partners SET legal_entity_id = ?, updated_at = ? WHERE id = ?", id.String, now, partnerID); err != nil {
				return Entity{}, err
			}
		}
	}
	enc, err := s.keys.Encrypt(in.TaxID)
	if err != nil {
		return Entity{}, err
	}
	// Any change needs a fresh verification by someone else.
	if _, err := tx.ExecContext(ctx, `UPDATE legal_entities SET legal_name = ?, tax_id_enc = ?, tax_id_last4 = ?, branch_code = ?, registered_address = ?,
		vat_registered = ?, vat_effective_from = ?, verification_status = 'UNVERIFIED', verified_by = NULL, verified_at = NULL, updated_at = ?, updated_by = ? WHERE id = ?`,
		in.LegalName, enc, in.TaxID[9:], in.BranchCode, in.Address, in.VATRegistered, from, now, actorID, id.String); err != nil {
		return Entity{}, err
	}
	if err := faudit.Append(ctx, tx, faudit.Entry{ActorUserID: actorID, ActorType: "STAFF", EntityType: "legal_entity", EntityID: id.String, Action: action,
		Changes: map[string]any{"entity_type": kind, "partner_id": partnerID, "legal_name": in.LegalName, "tax_id_last4": in.TaxID[9:], "branch_code": in.BranchCode,
			"vat_registered": in.VATRegistered, "vat_effective_from": in.VATEffectiveFrom, "verification_status": "UNVERIFIED"}}); err != nil {
		return Entity{}, err
	}
	if err := tx.Commit(); err != nil {
		return Entity{}, err
	}
	return s.Get(ctx, id.String)
}

// Verify marks an entity as checked against its registration documents, by someone other than its last editor.
func (s *Service) Verify(ctx context.Context, actorID, id string) (Entity, error) {
	tx, err := s.db.BeginTx(ctx, txopt.Financial)
	if err != nil {
		return Entity{}, err
	}
	defer tx.Rollback()
	var status string
	var editor sql.NullString
	var enc []byte
	err = tx.QueryRowContext(ctx, "SELECT verification_status, updated_by, tax_id_enc FROM legal_entities WHERE id = ? FOR UPDATE", id).Scan(&status, &editor, &enc)
	if errors.Is(err, sql.ErrNoRows) {
		return Entity{}, ErrNotFound
	}
	if err != nil {
		return Entity{}, err
	}
	// Only entities recorded through this service (editor and encrypted tax ID present) can be verified.
	if status != "UNVERIFIED" || !editor.Valid || enc == nil {
		return Entity{}, ErrNotVerified
	}
	if editor.String == actorID {
		return Entity{}, ErrSoD
	}
	now := time.Now().UTC()
	if _, err := tx.ExecContext(ctx, "UPDATE legal_entities SET verification_status = 'VERIFIED', verified_by = ?, verified_at = ?, updated_at = ? WHERE id = ?", actorID, now, now, id); err != nil {
		return Entity{}, err
	}
	if err := faudit.Append(ctx, tx, faudit.Entry{ActorUserID: actorID, ActorType: "STAFF", EntityType: "legal_entity", EntityID: id, Action: "legal_entity.verified",
		Changes: map[string]any{"from": "UNVERIFIED", "to": "VERIFIED"}}); err != nil {
		return Entity{}, err
	}
	if err := tx.Commit(); err != nil {
		return Entity{}, err
	}
	return s.Get(ctx, id)
}

func deref(p *string) string {
	if p == nil {
		return ""
	}
	return *p
}
