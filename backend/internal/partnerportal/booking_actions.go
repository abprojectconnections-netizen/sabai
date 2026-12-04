package partnerportal

// What a partner does with a paid booking of its own product (owner or PARTNER_ADMIN):
//
//	POST /partner/:pid/bookings/:bid/confirm             PAID -> CONFIRMED; the customer gets a notification
//	POST /partner/:pid/bookings/:bid/decline {"reason"}   cannot serve it: opens a dispute (PARTNER_DECLINED) for staff
//
// Declining moves no money and does not change the booking: the refund goes through the existing refund flow, decided
// by people with refund authority (approval limits, separation of duties). A partner can never refund on its own.
// Both actions are audited in the same transaction as the change.

import (
	"database/sql"
	"errors"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"github.com/travel-super-app/backend/internal/audit"
	"github.com/travel-super-app/backend/internal/auth"
	"github.com/travel-super-app/backend/internal/platform/apiresponse"
)

const declineReason = "PARTNER_DECLINED"

var (
	errNotPaid       = errors.New("not paid")
	errDeclined      = errors.New("already declined")
	errNoBookingHere = errors.New("booking not found")
)

// lockOwnBooking locks a booking of this partner that the partner may see; otherwise errNoBookingHere.
func lockOwnBooking(c *gin.Context, tx *sql.Tx) (status, userID, code string, err error) {
	err = tx.QueryRowContext(c.Request.Context(), `SELECT b.status, b.user_id, b.booking_code FROM bookings b
		WHERE b.id = ? AND b.partner_id = ? AND b.deleted_at IS NULL AND `+partnerVisible+` FOR UPDATE`,
		c.Param("bid"), c.Param("pid")).Scan(&status, &userID, &code)
	if errors.Is(err, sql.ErrNoRows) {
		err = errNoBookingHere
	}
	return
}

func openDecline(c *gin.Context, tx *sql.Tx) (bool, error) {
	var n int
	err := tx.QueryRowContext(c.Request.Context(), `SELECT COUNT(*) FROM disputes WHERE booking_id = ? AND reason = ?
		AND status IN ('OPEN','IN_REVIEW') AND deleted_at IS NULL`, c.Param("bid"), declineReason).Scan(&n)
	return n > 0, err
}

func confirmBooking(db *sql.DB) gin.HandlerFunc {
	return func(c *gin.Context) {
		if _, err := scope(c, db, func(m Membership) bool { return m.CanManage }); err != nil {
			return
		}
		p, _ := auth.CurrentPrincipal(c)
		ctx := c.Request.Context()
		err := inTx(ctx, db, func(tx *sql.Tx) error {
			status, customer, code, err := lockOwnBooking(c, tx)
			if err != nil {
				return err
			}
			if status != "PAID" {
				return errNotPaid
			}
			if declined, err := openDecline(c, tx); err != nil {
				return err
			} else if declined {
				return errDeclined
			}
			now := time.Now().UTC()
			if _, err := tx.ExecContext(ctx, "UPDATE bookings SET status = 'CONFIRMED', updated_at = ? WHERE id = ? AND status = 'PAID'", now, c.Param("bid")); err != nil {
				return err
			}
			if _, err := tx.ExecContext(ctx, `INSERT INTO booking_status_histories (id, created_at, booking_id, from_status, to_status, actor_type, actor_id, reason, request_id)
				VALUES (?, ?, ?, 'PAID', 'CONFIRMED', 'SUPPLIER', ?, 'confirmed by partner', NULLIF(?, ''))`, uuid.NewString(), now, c.Param("bid"), p.UserID, c.GetString("request_id")); err != nil {
				return err
			}
			if _, err := tx.ExecContext(ctx, "INSERT INTO notifications (id, created_at, updated_at, user_id, type, title, body) VALUES (?, ?, ?, ?, ?, ?, ?)",
				uuid.NewString(), now, now, customer, "BOOKING_CONFIRMED", "ร้านยืนยันการจองแล้ว", "การจอง "+code+" ได้รับการยืนยันจากผู้ให้บริการแล้ว"); err != nil {
				return err
			}
			return audit.Log(ctx, tx, audit.Entry{ActorUserID: p.UserID, Action: "partner.booking.confirmed", SubjectType: "booking", SubjectID: c.Param("bid"),
				Before: gin.H{"partner_id": c.Param("pid"), "status": "PAID"}, After: gin.H{"status": "CONFIRMED"},
				IPAddress: c.ClientIP(), RequestID: c.GetString("request_id")})
		})
		switch {
		case errors.Is(err, errNoBookingHere):
			apiresponse.NotFound(c, "booking not found")
		case errors.Is(err, errNotPaid):
			apiresponse.Conflict(c, "only a paid booking can be confirmed")
		case errors.Is(err, errDeclined):
			apiresponse.Conflict(c, "this booking was declined and is with the Sabai team")
		case err != nil:
			apiresponse.Internal(c)
		default:
			apiresponse.OK(c, gin.H{"id": c.Param("bid"), "status": "CONFIRMED"})
		}
	}
}

func declineBooking(db *sql.DB) gin.HandlerFunc {
	return func(c *gin.Context) {
		if _, err := scope(c, db, func(m Membership) bool { return m.CanManage }); err != nil {
			return
		}
		var in struct {
			Reason string `json:"reason"`
		}
		_ = c.ShouldBindJSON(&in)
		reason := strings.TrimSpace(in.Reason)
		if n := utf8.RuneCountInString(reason); n < 5 || n > 1000 {
			apiresponse.BadRequest(c, "reason is required (5-1000 characters)")
			return
		}
		p, _ := auth.CurrentPrincipal(c)
		ctx := c.Request.Context()
		id := uuid.NewString()
		err := inTx(ctx, db, func(tx *sql.Tx) error {
			status, _, _, err := lockOwnBooking(c, tx)
			if err != nil {
				return err
			}
			if status != "PAID" {
				return errNotPaid
			}
			if declined, err := openDecline(c, tx); err != nil {
				return err
			} else if declined {
				return errDeclined
			}
			now := time.Now().UTC()
			if _, err := tx.ExecContext(ctx, "INSERT INTO disputes (id, created_at, updated_at, booking_id, opened_by_user_id, reason, description, status) VALUES (?, ?, ?, ?, ?, ?, ?, 'OPEN')",
				id, now, now, c.Param("bid"), p.UserID, declineReason, reason); err != nil {
				return err
			}
			return audit.Log(ctx, tx, audit.Entry{ActorUserID: p.UserID, Action: "partner.booking.declined", SubjectType: "booking", SubjectID: c.Param("bid"),
				Before: gin.H{"partner_id": c.Param("pid"), "status": status}, After: gin.H{"dispute_id": id, "reason": reason},
				IPAddress: c.ClientIP(), RequestID: c.GetString("request_id")})
		})
		switch {
		case errors.Is(err, errNoBookingHere):
			apiresponse.NotFound(c, "booking not found")
		case errors.Is(err, errNotPaid):
			apiresponse.Conflict(c, "only a paid booking can be declined")
		case errors.Is(err, errDeclined):
			apiresponse.Conflict(c, "this booking was already declined")
		case err != nil:
			apiresponse.Internal(c)
		default:
			apiresponse.Created(c, gin.H{"dispute_id": id, "status": "OPEN"})
		}
	}
}
