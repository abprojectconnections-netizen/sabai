package partnerportal

import (
	"context"
	"database/sql"
	"log"
	"time"

	"github.com/google/uuid"
)

// NotifyNewPaidBooking returns the payment service's after-commit hook: when a charge is applied and its booking is
// now PAID, every person who can act on that partner's bookings (the owner and PARTNER_ADMIN members) gets an in-app
// notification. Best effort: it runs after the payment transaction has committed, so a failure here is logged and
// never affects the payment. Customer data is not included (booking code and service date only).
func NotifyNewPaidBooking(db *sql.DB) func(ctx context.Context, provider, paymentReference string) {
	return func(ctx context.Context, provider, paymentReference string) {
		ctx, cancel := context.WithTimeout(context.WithoutCancel(ctx), 5*time.Second)
		defer cancel()
		if err := notifyNewPaidBooking(ctx, db, provider, paymentReference); err != nil {
			log.Printf("partner new-booking notification skipped for payment %s/%s: %v", provider, paymentReference, err)
		}
	}
}

func notifyNewPaidBooking(ctx context.Context, db *sql.DB, provider, reference string) error {
	var bookingID, code, status string
	var partnerID sql.NullString
	var serviceDate sql.NullString
	err := db.QueryRowContext(ctx, `SELECT b.id, b.booking_code, b.status, b.partner_id,
		(SELECT DATE_FORMAT(MIN(bi.service_date), '%Y-%m-%d') FROM booking_items bi WHERE bi.booking_id = b.id AND bi.deleted_at IS NULL)
		FROM payments p JOIN bookings b ON b.id = p.booking_id WHERE p.provider = ? AND p.provider_reference = ?`, provider, reference).
		Scan(&bookingID, &code, &status, &partnerID, &serviceDate)
	if err == sql.ErrNoRows {
		return nil
	}
	if err != nil {
		return err
	}
	if status != "PAID" || !partnerID.Valid {
		return nil // e.g. the hold had expired and the booking did not become PAID: nothing for the partner to do
	}
	rows, err := db.QueryContext(ctx, `
		SELECT p.owner_user_id FROM partners p WHERE p.id = ? AND p.deleted_at IS NULL AND p.owner_user_id IS NOT NULL
		UNION
		SELECT pu.user_id FROM partner_users pu WHERE pu.partner_id = ? AND pu.partner_role = 'PARTNER_ADMIN' AND pu.deleted_at IS NULL`,
		partnerID.String, partnerID.String)
	if err != nil {
		return err
	}
	var people []string
	for rows.Next() {
		var id string
		if err := rows.Scan(&id); err != nil {
			rows.Close()
			return err
		}
		people = append(people, id)
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return err
	}
	body := "การจอง " + code + " ชำระเงินแล้ว"
	if serviceDate.Valid {
		body += " วันใช้บริการ " + serviceDate.String
	}
	body += " — ยืนยันหรือแจ้งให้บริการไม่ได้ในหน้าร้านของฉัน"
	now := time.Now().UTC()
	for _, uid := range people {
		if _, err := db.ExecContext(ctx, "INSERT INTO notifications (id, created_at, updated_at, user_id, type, title, body) VALUES (?, ?, ?, ?, ?, ?, ?)",
			uuid.NewString(), now, now, uid, "PARTNER_NEW_BOOKING", "มีการจองใหม่ที่ชำระแล้ว", body); err != nil {
			return err
		}
	}
	return nil
}
