package admin

import (
	"context"
	"database/sql"
	"strconv"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/travel-super-app/backend/internal/platform/apiresponse"
)

// Thresholds of the operations alerts (same as backend/docs/operations-runbook.md, section 2).
const (
	opsItemLimit        = 20
	opsLatePaymentDays  = 30               // late payments older than this are out of scope of the alert
	opsRefundStuckAfter = 72 * time.Hour   // a PSP refund still PENDING after this needs a human
	opsHoldGrace        = 10 * time.Minute // the worker runs every minute; beyond this it is not running
	opsWebhookWindow    = 24 * time.Hour
)

type opsItem map[string]any

type opsAlert struct {
	Code     string    `json:"code"`
	Severity string    `json:"severity"` // high | medium
	Count    int       `json:"count"`
	Items    []opsItem `json:"items"`
	Action   string    `json:"action"` // what staff should do, in Thai
}

// opsAlerts lists the operational problems that need a human (read-only). Items carry ids, amounts and times only: no
// customer names, e-mails or payment details. Every alert is always present (count 0 when clear) so a client can show
// a stable list. Thresholds and queries match the operations runbook.
func opsAlerts(db *sql.DB, now func() time.Time) gin.HandlerFunc {
	return func(c *gin.Context) {
		ctx := c.Request.Context()
		t := now().UTC()
		var alerts []opsAlert
		add := func(a opsAlert, err error) bool {
			if err != nil {
				apiresponse.Internal(c)
				return false
			}
			if a.Items == nil {
				a.Items = []opsItem{}
			}
			alerts = append(alerts, a)
			return true
		}

		// 1. Money received after the booking expired, not refunded yet.
		a, err := opsQuery(ctx, db, opsAlert{Code: "LATE_PAYMENT_NOT_REFUNDED", Severity: "high",
			Action: "ลูกค้าชำระเงินหลังการจองหมดอายุ การจองไม่ถูกเปิดใหม่ ต้องคืนเงินให้ลูกค้า"},
			`SELECT p.id, p.booking_id, p.captured_amount, p.refunded_amount, a.occurred_at
			 FROM financial_audit_logs a JOIN payments p ON p.id = a.entity_id
			 WHERE a.action = 'payment.late_success' AND a.occurred_at >= ? AND p.refunded_amount < p.captured_amount
			 ORDER BY a.occurred_at`, []any{t.Add(-opsLatePaymentDays * 24 * time.Hour)},
			[]string{"payment_id", "booking_id", "captured_amount", "refunded_amount", "at"})
		if !add(a, err) {
			return
		}
		// 2. PSP refunds still pending after 3 days.
		a, err = opsQuery(ctx, db, opsAlert{Code: "REFUND_STUCK_AT_PSP", Severity: "medium",
			Action: "ตรวจสถานะการคืนเงินในระบบผู้ให้บริการชำระเงิน (psp_reference) หากสำเร็จหรือล้มเหลวแล้ว ให้ส่ง webhook ซ้ำจากระบบผู้ให้บริการ ห้ามแก้ฐานข้อมูลโดยตรง"},
			`SELECT r.id, r.booking_id, t.amount, t.psp_reference, t.created_at
			 FROM refund_requests r JOIN refund_transactions t ON t.refund_request_id = r.id AND t.status = 'PROCESSING'
			 WHERE r.status = 'PROCESSING' AND r.psp_refund_status = 'PENDING' AND t.created_at < ?
			 ORDER BY t.created_at`, []any{t.Add(-opsRefundStuckAfter)},
			[]string{"refund_id", "booking_id", "amount", "psp_reference", "since"})
		if !add(a, err) {
			return
		}
		// 3. PSP reported a refund as failed: approved, waiting for a staff retry.
		a, err = opsQuery(ctx, db, opsAlert{Code: "REFUND_FAILED_AWAITING_RETRY", Severity: "high",
			Action: "การคืนเงินล้มเหลวที่ผู้ให้บริการชำระเงิน แก้สาเหตุแล้วกดคืนเงินอีกครั้ง (POST /portal/refunds/{id}/execute)"},
			`SELECT id, booking_id, approved_amount, updated_at FROM refund_requests
			 WHERE status = 'APPROVED' AND psp_refund_status = 'FAILED' ORDER BY updated_at`, nil,
			[]string{"refund_id", "booking_id", "amount", "since"})
		if !add(a, err) {
			return
		}
		// 4. Verified webhooks rejected in the last 24 h (replayed or unknown payment/refund). Bad SIGNATURES are never
		// stored (anyone could flood the table): they are counted in the payment_webhooks_total metric and the logs only.
		a, err = opsQuery(ctx, db, opsAlert{Code: "WEBHOOKS_REJECTED_24H", Severity: "high",
			Action: "webhook ที่ลายเซ็นถูกต้องแต่ถูกปฏิเสธ (ส่งซ้ำนอกเวลา หรือไม่รู้จักรายการ) ตรวจนาฬิกาเซิร์ฟเวอร์และสภาพแวดล้อมที่ส่งมา ดู runbook หัวข้อ 6 (ลายเซ็นผิดดูได้จาก metrics เท่านั้น)"},
			`SELECT provider, processing_result, COUNT(*), MAX(received_at) FROM payment_webhook_events
			 WHERE received_at >= ? AND processing_result LIKE 'REJECTED%'
			 GROUP BY provider, processing_result ORDER BY provider, processing_result`, []any{t.Add(-opsWebhookWindow)},
			[]string{"provider", "result", "events", "last_at"})
		if !add(a, err) {
			return
		}
		// count = rejected events, not groups
		last := &alerts[len(alerts)-1]
		last.Count = 0
		for _, it := range last.Items {
			switch n := it["events"].(type) { // int64 (binary protocol) or string (text protocol)
			case int64:
				last.Count += int(n)
			case string:
				if v, err := strconv.Atoi(n); err == nil {
					last.Count += v
				}
			}
		}
		// 5. Unpaid bookings past their hold: the worker should already have released them.
		a, err = opsQuery(ctx, db, opsAlert{Code: "HOLDS_NOT_RELEASED", Severity: "medium",
			Action: "ตัวงานเบื้องหลัง (worker) อาจไม่ทำงาน ตรวจสอบและสั่งรันใหม่ ที่ว่างถูกกันไว้เกินเวลา"},
			`SELECT id, booking_code, expires_at FROM bookings
			 WHERE status = 'PENDING_PAYMENT' AND deleted_at IS NULL AND expires_at < ? ORDER BY expires_at`, []any{t.Add(-opsHoldGrace)},
			[]string{"booking_id", "booking_code", "expired_at"})
		if !add(a, err) {
			return
		}
		open := 0
		for _, al := range alerts {
			if al.Count > 0 {
				open++
			}
		}
		apiresponse.OK(c, gin.H{"generated_at": t, "open": open, "alerts": alerts})
	}
}

// opsQuery runs q, keeps the first opsItemLimit rows as items (named by cols) and counts all rows.
func opsQuery(ctx context.Context, db *sql.DB, a opsAlert, q string, args []any, cols []string) (opsAlert, error) {
	rows, err := db.QueryContext(ctx, q, args...)
	if err != nil {
		return a, err
	}
	defer rows.Close()
	for rows.Next() {
		vals := make([]any, len(cols))
		ptrs := make([]any, len(cols))
		for i := range vals {
			ptrs[i] = &vals[i]
		}
		if err := rows.Scan(ptrs...); err != nil {
			return a, err
		}
		a.Count++
		if len(a.Items) >= opsItemLimit {
			continue
		}
		it := opsItem{}
		for i, col := range cols {
			switch v := vals[i].(type) {
			case []byte:
				it[col] = string(v) // DECIMAL and CHAR arrive as bytes: keep exact strings (money is never a float)
			default:
				it[col] = v
			}
		}
		a.Items = append(a.Items, it)
	}
	return a, rows.Err()
}
