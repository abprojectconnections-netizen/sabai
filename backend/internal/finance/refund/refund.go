// Package refund implements the hybrid refund workflow: small, policy-clear, low-risk refunds are approved automatically;
// others need a human approver whose limit covers the amount and who is not the requester (Section 8.6; amounts are an internal PROPOSAL).
package refund

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"github.com/travel-super-app/backend/internal/finance/txopt"
	"sort"
	"time"

	"github.com/google/uuid"
	"github.com/travel-super-app/backend/internal/finance/faudit"
	"github.com/travel-super-app/backend/internal/finance/money"
	"github.com/travel-super-app/backend/internal/finance/payment"
	"github.com/travel-super-app/backend/internal/finance/safety"
	"github.com/travel-super-app/backend/internal/finance/wallet"
	"github.com/travel-super-app/backend/internal/platform/dberr"
)

var (
	ErrNotFound        = errors.New("not found")
	ErrNotRefundable   = errors.New("booking is not refundable")
	ErrNothingDue      = errors.New("no refund is due under the cancellation policy")
	ErrBadMethod       = errors.New("method must be ORIGINAL_METHOD or SABAI_WALLET")
	ErrLimit           = errors.New("amount exceeds the approver's limit")
	ErrSelfApproval    = errors.New("the requester cannot approve their own refund")
	ErrAlreadyDecided  = errors.New("you have already decided on this refund")
	ErrWrongState      = errors.New("refund is not in a state that allows this")
	ErrConsentRequired = errors.New("wallet refund requires the customer's recorded consent")
	ErrConsentWording  = errors.New("consent wording is not legally approved or does not match")
	ErrIdempotencyKey  = errors.New("Idempotency-Key header is required (max 100 characters)")
)

// AutoLimit is the refund size up to which a clear, low-risk customer cancellation is approved automatically (approval_limits AUTO tier; 0 since the owner decision of 2026-12-07, i.e. off).
type Service struct {
	db       *sql.DB
	provider payment.Provider
	cfg      safety.Config
	now      func() time.Time
}

func NewService(db *sql.DB, p payment.Provider, cfg safety.Config) *Service {
	return &Service{db: db, provider: p, cfg: cfg, now: time.Now}
}

type Request struct {
	ID, Status string
	Calculated money.Amount
	Auto       bool
}

type terms struct {
	FreeHours int `json:"free_cancellation_hours_before_service"`
	AfterPct  int `json:"refund_percent_after_deadline"`
}

func limits(ctx context.Context, q interface {
	QueryContext(ctx context.Context, query string, args ...any) (*sql.Rows, error)
}) (map[string]*money.Amount, error) {
	rows, err := q.QueryContext(ctx, `SELECT l.role_code, l.max_amount FROM approval_limits l
		JOIN (SELECT role_code, MAX(version) v FROM approval_limits WHERE currency_code = 'THB' GROUP BY role_code) m ON m.role_code = l.role_code AND m.v = l.version WHERE l.currency_code = 'THB'`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := map[string]*money.Amount{}
	for rows.Next() {
		var role string
		var max sql.NullString
		if err := rows.Scan(&role, &max); err != nil {
			return nil, err
		}
		if max.Valid {
			a, _ := money.Parse(max.String)
			out[role] = &a
		} else {
			out[role] = nil
		}
	}
	return out, rows.Err()
}

// Create computes the refundable amount from the booking's own price snapshot (never from the client) and opens a request.
func (s *Service) Create(ctx context.Context, userID, bookingID, reason, method, idemKey, requestID string) (Request, error) {
	if err := s.cfg.Check(ctx, s.db); err != nil {
		return Request{}, err
	}
	if method != "ORIGINAL_METHOD" && method != "SABAI_WALLET" {
		return Request{}, ErrBadMethod
	}
	if idemKey == "" || len(idemKey) > 100 { // refund_requests.idempotency_key is VARCHAR(100)
		return Request{}, ErrIdempotencyKey
	}
	tx, err := s.db.BeginTx(ctx, txopt.Financial)
	if err != nil {
		return Request{}, err
	}
	defer tx.Rollback()
	var prev Request
	var calc sql.NullString
	if err := tx.QueryRowContext(ctx, "SELECT id, status, calculated_amount, auto_eligible FROM refund_requests WHERE idempotency_key = ? AND requested_by = ?", idemKey, userID).Scan(&prev.ID, &prev.Status, &calc, &prev.Auto); err == nil {
		prev.Calculated, _ = money.Parse(calc.String)
		return prev, nil
	} else if err != sql.ErrNoRows {
		return Request{}, err
	}
	var owner, status, terms_ string
	var partnerRisk sql.NullString
	err = tx.QueryRowContext(ctx, `SELECT b.user_id, b.status, s.terms_json, p.risk_level FROM bookings b JOIN booking_price_snapshots s ON s.id = b.price_snapshot_id LEFT JOIN partners p ON p.id = b.partner_id WHERE b.id = ? FOR UPDATE`, bookingID).Scan(&owner, &status, &terms_, &partnerRisk)
	if err == sql.ErrNoRows || (err == nil && owner != userID) {
		return Request{}, ErrNotFound
	} else if err != nil {
		return Request{}, err
	}
	if status != "PAID" && status != "CONFIRMED" {
		return Request{}, ErrNotRefundable
	}
	var open int
	if err := tx.QueryRowContext(ctx, "SELECT COUNT(*) FROM refund_requests WHERE booking_id = ? AND status IN ('REQUESTED','UNDER_REVIEW','APPROVED','PROCESSING')", bookingID).Scan(&open); err != nil {
		return Request{}, err
	}
	if open > 0 {
		return Request{}, ErrWrongState
	}
	var paymentID, captured, refunded string
	if err := tx.QueryRowContext(ctx, "SELECT id, captured_amount, refunded_amount FROM payments WHERE booking_id = ? AND status = 'SUCCEEDED' ORDER BY leg_no LIMIT 1 FOR UPDATE", bookingID).Scan(&paymentID, &captured, &refunded); err != nil {
		return Request{}, ErrNotRefundable
	}
	var firstService time.Time
	if err := tx.QueryRowContext(ctx, "SELECT MIN(service_date) FROM booking_items WHERE booking_id = ?", bookingID).Scan(&firstService); err != nil {
		return Request{}, err
	}
	var t terms
	_ = json.Unmarshal([]byte(terms_), &t)
	cap, _ := money.Parse(captured)
	ref, _ := money.Parse(refunded)
	remaining := cap - ref
	now := s.now().UTC()
	pct := t.AfterPct
	inFreeWindow := now.Before(firstService.Add(-time.Duration(t.FreeHours) * time.Hour))
	if inFreeWindow {
		pct = 100
	}
	calculated := money.Percent(remaining, money.RateMicro(pct*10_000))
	if calculated <= 0 {
		return Request{}, ErrNothingDue
	}
	lim, err := limits(ctx, tx)
	if err != nil {
		return Request{}, err
	}
	autoMax := lim["AUTO"]
	auto := inFreeWindow && reason == "CUSTOMER_CANCELLATION" && partnerRisk.String != "HIGH" && autoMax != nil && calculated <= *autoMax
	st := "UNDER_REVIEW"
	if auto {
		st = "APPROVED"
	}
	id := uuid.NewString()
	var approved any
	if auto {
		approved = calculated.String()
	}
	if _, err := tx.ExecContext(ctx, `INSERT INTO refund_requests (id, created_at, updated_at, booking_id, payment_id, requested_by, reason_code, requested_amount, calculated_amount, approved_amount, currency_code, method, status, risk_flag, auto_eligible, idempotency_key)
		VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'THB', ?, ?, ?, ?, ?)`, id, now, now, bookingID, paymentID, userID, reason, calculated.String(), calculated.String(), approved, method, st, partnerRisk.String == "HIGH", auto, idemKey); err != nil {
		return Request{}, err
	}
	if err := faudit.Append(ctx, tx, faudit.Entry{ActorUserID: userID, ActorType: "USER", EntityType: "refund_request", EntityID: id, Action: "refund.requested",
		Changes: map[string]any{"calculated": calculated.String(), "method": method, "auto_approved": auto, "free_window": inFreeWindow}, RequestID: requestID}); err != nil {
		return Request{}, err
	}
	return Request{ID: id, Status: st, Calculated: calculated, Auto: auto}, tx.Commit()
}

// RecordConsent stores the customer's acceptance of a wallet refund. It only works with wording that legal approved and made effective,
// and the hash the customer saw must match, so a refund can never be forced into the wallet.
func (s *Service) RecordConsent(ctx context.Context, userID, refundID, versionID, shownHash, ip, device string) error {
	tx, err := s.db.BeginTx(ctx, txopt.Financial)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	var bookingID, method, status, owner string
	if err := tx.QueryRowContext(ctx, "SELECT booking_id, method, status, requested_by FROM refund_requests WHERE id = ? FOR UPDATE", refundID).Scan(&bookingID, &method, &status, &owner); err != nil || owner != userID {
		return ErrNotFound
	}
	if method != "SABAI_WALLET" || status == "COMPLETED" || status == "REJECTED" {
		return ErrWrongState
	}
	var hash string
	var legalAt, effective sql.NullTime
	if err := tx.QueryRowContext(ctx, "SELECT text_sha256, legal_approved_at, effective_from FROM consent_versions WHERE id = ? AND consent_type = 'WALLET_REFUND'", versionID).Scan(&hash, &legalAt, &effective); err != nil {
		return ErrConsentWording
	}
	now := s.now().UTC()
	if !legalAt.Valid || !effective.Valid || effective.Time.After(now) || hash != shownHash {
		return ErrConsentWording
	}
	if _, err := tx.ExecContext(ctx, `INSERT INTO wallet_consents (id, created_at, user_id, booking_id, refund_request_id, consent_version_id, text_sha256_shown, presented_at, accepted_at, ip_address, device_info)
		VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, NULLIF(?, ''), NULLIF(?, ''))`, uuid.NewString(), now, userID, bookingID, refundID, versionID, shownHash, now, now, ip, device); err != nil {
		return err
	}
	if err := faudit.Append(ctx, tx, faudit.Entry{ActorUserID: userID, ActorType: "USER", EntityType: "refund_request", EntityID: refundID, Action: "refund.wallet_consent.recorded", Changes: map[string]any{"consent_version_id": versionID}, IP: ip}); err != nil {
		return err
	}
	return tx.Commit()
}

type Approver struct {
	UserID string
	Roles  map[string]bool
}

// bestLimit is the highest limit among the approver's roles (nil = unlimited).
func bestLimit(lim map[string]*money.Amount, roles map[string]bool) (limit *money.Amount, ok bool) {
	for _, r := range []string{"REFUND_OFFICER", "FINANCE_MANAGER", "CFO_CEO"} {
		if !roles[r] {
			continue
		}
		l, exists := lim[r]
		if !exists {
			continue
		}
		if l == nil {
			return nil, true
		}
		if limit == nil || *l > *limit {
			v := *l
			limit = &v
		}
		ok = true
	}
	return limit, ok
}

// TwoApproverThreshold: refunds above this need two distinct approvers (proposal; one must hold CFO_CEO).
const TwoApproverThreshold = money.Amount(5_000_000)

// Decide records one approver's decision. The decision is valid only if the approver's role limit covers the amount.
func (s *Service) Decide(ctx context.Context, a Approver, refundID string, approve bool, reason, requestID string) (string, error) {
	tx, err := s.db.BeginTx(ctx, txopt.Financial)
	if err != nil {
		return "", err
	}
	defer tx.Rollback()
	var status, requester, amt string
	if err := tx.QueryRowContext(ctx, "SELECT status, COALESCE(requested_by,''), calculated_amount FROM refund_requests WHERE id = ? FOR UPDATE", refundID).Scan(&status, &requester, &amt); err != nil {
		return "", ErrNotFound
	}
	if status != "UNDER_REVIEW" && status != "REQUESTED" {
		return "", ErrWrongState
	}
	if requester == a.UserID {
		return "", ErrSelfApproval
	}
	amount, _ := money.Parse(amt)
	lim, err := limits(ctx, tx)
	if err != nil {
		return "", err
	}
	limit, ok := bestLimit(lim, a.Roles)
	if !ok || (limit != nil && amount > *limit) {
		return "", ErrLimit
	}
	role := "REFUND_OFFICER"
	switch {
	case a.Roles["CFO_CEO"]:
		role = "CFO_CEO"
	case a.Roles["FINANCE_MANAGER"]:
		role = "FINANCE_MANAGER"
	}
	decision := "REJECT"
	if approve {
		decision = "APPROVE"
	}
	var limStr any
	if limit != nil {
		limStr = limit.String()
	}
	now := s.now().UTC()
	if _, err := tx.ExecContext(ctx, "INSERT INTO refund_approvals (id, created_at, refund_request_id, approver_user_id, approver_role, decision, limit_at_decision, reason, decided_at) VALUES (?, ?, ?, ?, ?, ?, ?, NULLIF(?, ''), ?)",
		uuid.NewString(), now, refundID, a.UserID, role, decision, limStr, reason, now); err != nil {
		if isDup(err) {
			return "", ErrAlreadyDecided
		}
		return "", err
	}
	next := status
	if !approve {
		next = "REJECTED"
	} else {
		var n, cfo int
		if err := tx.QueryRowContext(ctx, "SELECT COUNT(*), COALESCE(SUM(approver_role = 'CFO_CEO'), 0) FROM refund_approvals WHERE refund_request_id = ? AND decision = 'APPROVE'", refundID).Scan(&n, &cfo); err != nil {
			return "", err
		}
		if amount <= TwoApproverThreshold || (n >= 2 && cfo >= 1) {
			next = "APPROVED"
		}
	}
	if next != status {
		var approved any
		if next == "APPROVED" {
			approved = amount.String()
		}
		if _, err := tx.ExecContext(ctx, "UPDATE refund_requests SET status = ?, approved_amount = ?, updated_at = ? WHERE id = ?", next, approved, now, refundID); err != nil {
			return "", err
		}
	}
	if err := faudit.Append(ctx, tx, faudit.Entry{ActorUserID: a.UserID, ActorType: "STAFF", EntityType: "refund_request", EntityID: refundID, Action: "refund." + decision,
		Changes: map[string]any{"amount": amount.String(), "approver_role": role, "status": next}, Reason: reason, RequestID: requestID}); err != nil {
		return "", err
	}
	return next, tx.Commit()
}

// Execute disburses an APPROVED refund exactly once: one live refund_transaction per request (unique key), the payment's refunded_amount
// can never exceed what was captured (CHECK), a wallet refund needs recorded consent (trigger), and the provider call carries an idempotency key.
func (s *Service) Execute(ctx context.Context, refundID string) error {
	return s.execute(ctx, refundID, nil, "")
}

// ExecuteBy is Execute triggered by a staff member (e.g. retrying a refund the PSP reported as failed). The person is
// recorded in the financial audit log in the same transaction as the payout attempt, and, as for approvals, nobody
// may push a payout for their own booking (ErrSelfApproval). The approved amount was limit-checked at approval time.
func (s *Service) ExecuteBy(ctx context.Context, a Approver, refundID, requestID string) error {
	return s.execute(ctx, refundID, &a, requestID)
}

func (s *Service) execute(ctx context.Context, refundID string, actor *Approver, requestID string) error {
	if err := s.cfg.Check(ctx, s.db); err != nil {
		return err
	}
	tx, err := s.db.BeginTx(ctx, txopt.Financial)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	var status, method, paymentID, bookingID, userID, approved, ref string
	var pspIntent sql.NullString
	if err := tx.QueryRowContext(ctx, `SELECT r.status, r.method, r.payment_id, r.booking_id, b.user_id, r.approved_amount, p.provider_reference, pi.provider_intent_id FROM refund_requests r JOIN bookings b ON b.id = r.booking_id JOIN payments p ON p.id = r.payment_id LEFT JOIN payment_intents pi ON pi.id = p.payment_intent_id WHERE r.id = ? FOR UPDATE`, refundID).
		Scan(&status, &method, &paymentID, &bookingID, &userID, &approved, &ref, &pspIntent); err != nil {
		return ErrNotFound
	}
	if status == "COMPLETED" {
		return nil // already done: idempotent
	}
	if status != "APPROVED" {
		return ErrWrongState
	}
	if actor != nil {
		if actor.UserID == userID {
			return ErrSelfApproval
		}
		roles := make([]string, 0, len(actor.Roles))
		for r := range actor.Roles {
			roles = append(roles, r)
		}
		sort.Strings(roles)
		if err := faudit.Append(ctx, tx, faudit.Entry{ActorUserID: actor.UserID, ActorType: "STAFF", ActorRoles: roles, EntityType: "refund_request", EntityID: refundID,
			Action: "refund.execute.requested", Changes: map[string]any{"amount": approved}, RequestID: requestID}); err != nil {
			return err
		}
	}
	if method == "SABAI_WALLET" {
		var c int
		if err := tx.QueryRowContext(ctx, "SELECT COUNT(*) FROM wallet_consents WHERE refund_request_id = ?", refundID).Scan(&c); err != nil {
			return err
		}
		if c == 0 {
			return ErrConsentRequired
		}
	}
	amount, _ := money.Parse(approved)
	var attempts int
	if err := tx.QueryRowContext(ctx, "SELECT COUNT(*) FROM refund_transactions WHERE refund_request_id = ?", refundID).Scan(&attempts); err != nil {
		return err
	}
	attempt := attempts + 1
	key := fmt.Sprintf("refund:%s:%d", refundID, attempt)
	now := s.now().UTC()
	txID := uuid.NewString()
	var pspRef sql.NullString
	var ledgerID sql.NullString
	pending := false
	if method == "ORIGINAL_METHOD" {
		r, err := s.provider.Refund(ctx, payment.RefundRequest{PaymentReference: ref, ProviderIntentID: pspIntent.String, Amount: amount, Key: key})
		if err != nil {
			return err
		}
		pspRef = sql.NullString{String: r.Reference, Valid: true}
		pending = r.Pending
	} else {
		e, err := wallet.Post(ctx, tx, userID, "REFUND_CREDIT", "REFUND", refundID, amount, key, "")
		if err != nil {
			return err
		}
		ledgerID = sql.NullString{String: e.ID, Valid: true}
	}
	txStatus := "COMPLETED"
	if pending {
		// The PSP accepted the refund but settles it later (Stripe PromptPay): nothing counts as refunded until its webhook.
		txStatus = "PROCESSING"
	}
	if _, err := tx.ExecContext(ctx, `INSERT INTO refund_transactions (id, created_at, updated_at, refund_request_id, attempt_no, destination, amount, currency_code, status, psp_reference, wallet_ledger_entry_id, idempotency_key)
		VALUES (?, ?, ?, ?, ?, ?, ?, 'THB', ?, ?, ?, ?)`, txID, now, now, refundID, attempt, method, amount.String(), txStatus, pspRef, ledgerID, key); err != nil {
		return err
	}
	if pending {
		if _, err := tx.ExecContext(ctx, "UPDATE refund_requests SET status = 'PROCESSING', psp_refund_status = 'PENDING', updated_at = ? WHERE id = ?", now, refundID); err != nil {
			return err
		}
		if err := faudit.Append(ctx, tx, faudit.Entry{ActorType: "SYSTEM", EntityType: "refund_request", EntityID: refundID, Action: "refund.psp_pending",
			Changes: map[string]any{"amount": amount.String(), "attempt": attempt, "psp_reference": pspRef.String}, ReferenceID: key}); err != nil {
			return err
		}
		return tx.Commit()
	}
	if err := s.complete(ctx, tx, refundID, paymentID, bookingID, method, amount, attempt, key, now); err != nil {
		return err
	}
	return tx.Commit()
}

// complete books a refund that has reached the customer: payment refunded amount, request COMPLETED, and when the
// payment is fully refunded the booking is cancelled and its units go back on sale. Runs inside the caller's tx.
func (s *Service) complete(ctx context.Context, tx *sql.Tx, refundID, paymentID, bookingID, method string, amount money.Amount, attempt int, key string, now time.Time) error {
	if _, err := tx.ExecContext(ctx, "UPDATE payments SET refunded_amount = refunded_amount + ?, updated_at = ? WHERE id = ?", amount.String(), now, paymentID); err != nil {
		return err
	}
	if _, err := tx.ExecContext(ctx, "UPDATE refund_requests SET status = 'COMPLETED', psp_refund_status = 'DONE', updated_at = ? WHERE id = ?", now, refundID); err != nil {
		return err
	}
	var fully int
	if err := tx.QueryRowContext(ctx, "SELECT refunded_amount = captured_amount FROM payments WHERE id = ?", paymentID).Scan(&fully); err != nil {
		return err
	}
	if fully == 1 {
		var from string
		if err := tx.QueryRowContext(ctx, "SELECT status FROM bookings WHERE id = ? FOR UPDATE", bookingID).Scan(&from); err != nil {
			return err
		}
		if from == "PAID" || from == "CONFIRMED" {
			if _, err := tx.ExecContext(ctx, "UPDATE bookings SET status = 'CANCELLED', updated_at = ? WHERE id = ?", now, bookingID); err != nil {
				return err
			}
			if _, err := tx.ExecContext(ctx, "INSERT INTO booking_status_histories (id, created_at, booking_id, from_status, to_status, actor_type, reason) VALUES (?, ?, ?, ?, 'CANCELLED', 'SYSTEM', 'fully refunded')", uuid.NewString(), now, bookingID, from); err != nil {
				return err
			}
			// the seats go back on sale
			if _, err := tx.ExecContext(ctx, `UPDATE inventory_availability a JOIN inventory_holds h ON h.inventory_item_id = a.inventory_item_id AND h.service_date = a.service_date
				SET a.quantity_sold = a.quantity_sold - h.quantity, a.updated_at = ? WHERE h.booking_id = ? AND h.status = 'CONSUMED'`, now, bookingID); err != nil {
				return err
			}
			if _, err := tx.ExecContext(ctx, "UPDATE inventory_holds SET status = 'RELEASED', updated_at = ? WHERE booking_id = ? AND status = 'CONSUMED'", now, bookingID); err != nil {
				return err
			}
		}
	}
	if err := settleDispute(ctx, tx, refundID, amount, now); err != nil {
		return err
	}
	if err := faudit.Append(ctx, tx, faudit.Entry{ActorType: "SYSTEM", EntityType: "refund_request", EntityID: refundID, Action: "refund.completed",
		Changes: map[string]any{"amount": amount.String(), "destination": method, "attempt": attempt}, ReferenceID: key}); err != nil {
		return err
	}
	return nil
}

func isDup(err error) bool { return dberr.IsDuplicate(err) }

// ApplyRefundEvent settles a refund the PSP reported as pending (payment.RefundEventHandler). It runs inside the
// webhook's transaction, so the event row and its effect commit together. The refund is found by the PSP refund id.
//   - REFUND_SUCCEEDED: the transaction becomes COMPLETED and the refund is booked (see complete). The amount must match.
//   - REFUND_FAILED: the transaction becomes FAILED and the request goes back to APPROVED (psp_refund_status FAILED), so
//     staff can execute it again; the one-live-disbursement key allows the new attempt only because this one FAILED.
//   - REFUND_PENDING: still in progress, nothing changes.
//
// A refund already final, or one completed synchronously, is ignored as a duplicate.
func (s *Service) ApplyRefundEvent(ctx context.Context, tx *sql.Tx, provider string, ev payment.Event) (payment.WebhookResult, error) {
	if ev.RefundReference == "" {
		return payment.RejectedUnknown, nil
	}
	var txID, refundID, paymentID, bookingID, method, txStatus, amt, key string
	var attempt int
	err := tx.QueryRowContext(ctx, `SELECT t.id, t.refund_request_id, r.payment_id, r.booking_id, t.destination, t.status, t.amount, t.attempt_no, t.idempotency_key
		FROM refund_transactions t JOIN refund_requests r ON r.id = t.refund_request_id JOIN payments p ON p.id = r.payment_id
		WHERE t.psp_reference = ? AND p.provider = ? FOR UPDATE`, ev.RefundReference, provider).
		Scan(&txID, &refundID, &paymentID, &bookingID, &method, &txStatus, &amt, &attempt, &key)
	if err == sql.ErrNoRows {
		return payment.RejectedUnknown, nil
	} else if err != nil {
		return payment.Failed, err
	}
	if txStatus != "PROCESSING" {
		return payment.IgnoredDuplicate, nil
	}
	amount, _ := money.Parse(amt)
	now := s.now().UTC()
	switch ev.Type {
	case "REFUND_PENDING":
		return payment.IgnoredDuplicate, nil
	case "REFUND_SUCCEEDED":
		if ev.Amount != amount {
			// never booked: recorded for staff and reconciliation
			if err := faudit.Append(ctx, tx, faudit.Entry{ActorType: "WEBHOOK", EntityType: "refund_request", EntityID: refundID, Action: "refund.webhook.amount_mismatch",
				Changes: map[string]any{"expected": amount.String(), "reported": ev.Amount.String()}, ReferenceID: ev.ID}); err != nil {
				return payment.Failed, err
			}
			return payment.RejectedUnknown, nil
		}
		if _, err := tx.ExecContext(ctx, "UPDATE refund_transactions SET status = 'COMPLETED', updated_at = ? WHERE id = ?", now, txID); err != nil {
			return payment.Failed, err
		}
		if err := s.complete(ctx, tx, refundID, paymentID, bookingID, method, amount, attempt, key, now); err != nil {
			return payment.Failed, err
		}
		return payment.Applied, nil
	case "REFUND_FAILED":
		if _, err := tx.ExecContext(ctx, "UPDATE refund_transactions SET status = 'FAILED', updated_at = ? WHERE id = ?", now, txID); err != nil {
			return payment.Failed, err
		}
		if _, err := tx.ExecContext(ctx, "UPDATE refund_requests SET status = 'APPROVED', psp_refund_status = 'FAILED', updated_at = ? WHERE id = ?", now, refundID); err != nil {
			return payment.Failed, err
		}
		if err := faudit.Append(ctx, tx, faudit.Entry{ActorType: "WEBHOOK", EntityType: "refund_request", EntityID: refundID, Action: "refund.psp_failed",
			Changes: map[string]any{"amount": amount.String(), "attempt": attempt, "psp_reference": ev.RefundReference}, ReferenceID: ev.ID}); err != nil {
			return payment.Failed, err
		}
		return payment.Applied, nil
	}
	return payment.RejectedUnknown, nil
}

// StatusOf returns a refund request's current status (COMPLETED, or PROCESSING while the PSP settles it, ...).
func (s *Service) StatusOf(ctx context.Context, refundID string) (string, error) {
	var st string
	if err := s.db.QueryRowContext(ctx, "SELECT status FROM refund_requests WHERE id = ?", refundID).Scan(&st); err == sql.ErrNoRows {
		return "", ErrNotFound
	} else if err != nil {
		return "", err
	}
	return st, nil
}

// ApprovalLimit is the largest refund the given roles may approve (nil = no upper limit), and ok=false when none of
// the roles may approve refunds at all. It is what Decide enforces, exposed so a queue can show only decidable rows.
func ApprovalLimit(ctx context.Context, db *sql.DB, roles map[string]bool) (limit *money.Amount, ok bool, err error) {
	lim, err := limits(ctx, db)
	if err != nil {
		return nil, false, err
	}
	limit, ok = bestLimit(lim, roles)
	return limit, ok, nil
}
