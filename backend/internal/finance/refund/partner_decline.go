package refund

// Refund for a booking the partner cannot serve (design 0005; decisions A-G = the proposed defaults, 2026-12-07).
//
//	A  100% of what is left of the captured payment, whatever the booking's cancellation terms say
//	B  opened by staff holding refund.initiate (STAFF, BOOKING_OFFICER), who can never approve it (requested_by)
//	C  never auto-approved: always UNDER_REVIEW, then the usual Decide with approval_limits
//	D  ORIGINAL_METHOD only: wallet credit needs the customer's own consent
//	E  no partner penalty: the partner is not paid (or the existing reversal runs if already settled)
//	   (follow-up, 2026-12-07: the released seats are not put back on sale; the partner reopens the day itself)
//	F  the customer is told when the money has gone back (complete), never before
//	G  a rejected refund leaves the dispute open; staff may open another one

import (
	"context"
	"database/sql"
	"errors"
	"time"

	"github.com/google/uuid"

	"github.com/travel-super-app/backend/internal/finance/faudit"
	"github.com/travel-super-app/backend/internal/finance/money"
	"github.com/travel-super-app/backend/internal/finance/txopt"
)

const (
	ReasonPartnerUnable = "PARTNER_UNABLE_TO_SERVE"
	disputePartnerDecl  = "PARTNER_DECLINED"
)

var ErrDisputeNotEligible = errors.New("only an open PARTNER_DECLINED dispute can open this refund")

// CreateForPartnerDecline opens a full refund for the booking of an open PARTNER_DECLINED dispute.
func (s *Service) CreateForPartnerDecline(ctx context.Context, staffID, disputeID, idemKey, requestID string) (Request, error) {
	if err := s.cfg.Check(ctx, s.db); err != nil {
		return Request{}, err
	}
	if idemKey == "" || len(idemKey) > 100 {
		return Request{}, ErrIdempotencyKey
	}
	tx, err := s.db.BeginTx(ctx, txopt.Financial)
	if err != nil {
		return Request{}, err
	}
	defer tx.Rollback()

	// the same key from the same person returns the first result (retries are safe)
	var prev Request
	var calc sql.NullString
	if err := tx.QueryRowContext(ctx, "SELECT id, status, calculated_amount, auto_eligible FROM refund_requests WHERE idempotency_key = ? AND requested_by = ?", idemKey, staffID).
		Scan(&prev.ID, &prev.Status, &calc, &prev.Auto); err == nil {
		prev.Calculated, _ = money.Parse(calc.String)
		return prev, nil
	} else if !errors.Is(err, sql.ErrNoRows) {
		return Request{}, err
	}

	var bookingID, reason, dstatus string
	err = tx.QueryRowContext(ctx, "SELECT booking_id, reason, status FROM disputes WHERE id = ? AND deleted_at IS NULL FOR UPDATE", disputeID).Scan(&bookingID, &reason, &dstatus)
	if errors.Is(err, sql.ErrNoRows) {
		return Request{}, ErrNotFound
	} else if err != nil {
		return Request{}, err
	}
	if reason != disputePartnerDecl || (dstatus != "OPEN" && dstatus != "IN_REVIEW") {
		return Request{}, ErrDisputeNotEligible
	}
	var bstatus string
	var partnerRisk sql.NullString
	if err := tx.QueryRowContext(ctx, "SELECT b.status, p.risk_level FROM bookings b LEFT JOIN partners p ON p.id = b.partner_id WHERE b.id = ? FOR UPDATE", bookingID).
		Scan(&bstatus, &partnerRisk); err != nil {
		return Request{}, err
	}
	if bstatus != "PAID" && bstatus != "CONFIRMED" {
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
	if err := tx.QueryRowContext(ctx, "SELECT id, captured_amount, refunded_amount FROM payments WHERE booking_id = ? AND status = 'SUCCEEDED' ORDER BY leg_no LIMIT 1 FOR UPDATE", bookingID).
		Scan(&paymentID, &captured, &refunded); err != nil {
		return Request{}, ErrNotRefundable
	}
	cap, _ := money.Parse(captured)
	ref, _ := money.Parse(refunded)
	calculated := cap - ref // A: everything that is left, from the server's own payment row
	if calculated <= 0 {
		return Request{}, ErrNothingDue
	}
	now := s.now().UTC()
	id := uuid.NewString()
	if _, err := tx.ExecContext(ctx, `INSERT INTO refund_requests (id, created_at, updated_at, booking_id, payment_id, requested_by, reason_code, requested_amount, calculated_amount, approved_amount, currency_code, method, status, risk_flag, auto_eligible, idempotency_key, dispute_id)
		VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, NULL, 'THB', 'ORIGINAL_METHOD', 'UNDER_REVIEW', ?, FALSE, ?, ?)`,
		id, now, now, bookingID, paymentID, staffID, ReasonPartnerUnable, calculated.String(), calculated.String(), partnerRisk.String == "HIGH", idemKey, disputeID); err != nil {
		return Request{}, err
	}
	if _, err := tx.ExecContext(ctx, "UPDATE disputes SET status = 'IN_REVIEW', updated_at = ? WHERE id = ? AND status = 'OPEN'", now, disputeID); err != nil {
		return Request{}, err
	}
	if err := faudit.Append(ctx, tx, faudit.Entry{ActorUserID: staffID, ActorType: "STAFF", EntityType: "refund_request", EntityID: id, Action: "refund.requested",
		Changes: map[string]any{"calculated": calculated.String(), "method": "ORIGINAL_METHOD", "auto_approved": false, "origin": disputePartnerDecl,
			"dispute_id": disputeID, "basis": "100% of captured minus already refunded (partner cannot serve)"}, RequestID: requestID}); err != nil {
		return Request{}, err
	}
	return Request{ID: id, Status: "UNDER_REVIEW", Calculated: calculated}, tx.Commit()
}

// settleDispute runs inside complete(): when a refund opened from a dispute has reached the customer, the dispute is
// resolved with the refund id and the customer is told (F). Refunds without a dispute are untouched.
func settleDispute(ctx context.Context, tx *sql.Tx, refundID string, amount money.Amount, now time.Time) error {
	var disputeID, customer, code sql.NullString
	err := tx.QueryRowContext(ctx, `SELECT r.dispute_id, b.user_id, b.booking_code FROM refund_requests r JOIN bookings b ON b.id = r.booking_id WHERE r.id = ?`, refundID).
		Scan(&disputeID, &customer, &code)
	if err != nil {
		return err
	}
	if !disputeID.Valid {
		return nil
	}
	if _, err := tx.ExecContext(ctx, `UPDATE disputes SET status = 'RESOLVED', resolution = ?, resolved_at = ?, updated_at = ? WHERE id = ? AND status IN ('OPEN','IN_REVIEW')`,
		"Full refund "+amount.String()+" THB completed (refund "+refundID+")", now, now, disputeID.String); err != nil {
		return err
	}
	// The partner said it cannot serve this booking, so the seats the refund just released are not put back on sale:
	// (complete has just marked the booking's holds RELEASED) remaining sales for those days are closed (quantity_total = quantity_sold; other customers' bookings are kept).
	// The partner reopens a day itself with PATCH /partner/{pid}/availability/{aid} once it can serve again.
	res, err := tx.ExecContext(ctx, `UPDATE inventory_availability a JOIN inventory_holds h ON h.inventory_item_id = a.inventory_item_id AND h.service_date = a.service_date
		JOIN refund_requests r ON r.booking_id = h.booking_id
		SET a.quantity_total = a.quantity_sold, a.updated_at = ?
		WHERE r.id = ? AND h.status IN ('CONSUMED','RELEASED') AND a.quantity_total > a.quantity_sold AND a.service_date >= UTC_DATE()`, now, refundID)
	if err != nil {
		return err
	}
	closed, _ := res.RowsAffected()
	if err := faudit.Append(ctx, tx, faudit.Entry{ActorType: "SYSTEM", EntityType: "dispute", EntityID: disputeID.String, Action: "availability.closed_after_partner_decline",
		Changes: map[string]any{"refund_id": refundID, "days_closed": closed}}); err != nil {
		return err
	}
	_, err = tx.ExecContext(ctx, "INSERT INTO notifications (id, created_at, updated_at, user_id, type, title, body) VALUES (?, ?, ?, ?, ?, ?, ?)",
		uuid.NewString(), now, now, customer.String, "REFUND_PARTNER_DECLINED", "คืนเงินเต็มจำนวนแล้ว",
		"ร้านแจ้งว่าให้บริการไม่ได้ เราคืนเงินเต็มจำนวนให้แล้ว (การจอง "+code.String+", "+amount.String()+" บาท)")
	return err
}
