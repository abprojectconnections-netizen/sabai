package api

import (
	"database/sql"
	"regexp"
	"strings"

	"github.com/gin-gonic/gin"

	"github.com/travel-super-app/backend/internal/auth"
	"github.com/travel-super-app/backend/internal/finance/money"
	"github.com/travel-super-app/backend/internal/finance/refund"
	"github.com/travel-super-app/backend/internal/platform/apiresponse"
	"github.com/travel-super-app/backend/internal/platform/dbtime"
)

// Work queues for the finance screens. Every row carries "actions": what THIS caller may do to it right now, computed
// with the same rules the action endpoints enforce (permission, approval limit, no deciding one's own refund,
// creator/reviewer/approver must differ). The endpoints stay authoritative; actions only decide which buttons to show.

var financeStatus = regexp.MustCompile(`^[A-Z_]{1,30}$`)

type refundRow struct {
	ID              string   `json:"id"`
	BookingID       string   `json:"booking_id"`
	BookingCode     string   `json:"booking_code"`
	Status          string   `json:"status"`
	PSPStatus       *string  `json:"psp_refund_status"`
	Method          string   `json:"method"`
	ReasonCode      string   `json:"reason_code"`
	ReasonText      string   `json:"reason_text"`
	Requested       string   `json:"requested_amount"`
	Calculated      *string  `json:"calculated_amount"`
	Approved        *string  `json:"approved_amount"`
	Currency        string   `json:"currency"`
	Risk            bool     `json:"risk_flag"`
	RequestedByMail string   `json:"requested_by_email"`
	CreatedAt       string   `json:"created_at"`
	Actions         []string `json:"actions"`
	requester       string
}

type settlementRow struct {
	ID          string   `json:"id"`
	PartnerID   string   `json:"partner_id"`
	PartnerName string   `json:"partner_name"`
	PeriodFrom  string   `json:"period_from"`
	PeriodTo    string   `json:"period_to"`
	Currency    string   `json:"currency"`
	Gross       string   `json:"gross_sales"`
	Commission  string   `json:"commission_total"`
	Fees        string   `json:"fees_total"`
	Refunds     string   `json:"refunds_total"`
	Net         string   `json:"net_amount"`
	Status      string   `json:"status"`
	OnHold      *string  `json:"on_hold_reason"`
	CreatedAt   string   `json:"created_at"`
	Actions     []string `json:"actions"`
	createdBy   string
	reviewedBy  string
	// Sabai's commission tax invoice for this batch, once issued (design 0006)
	CommissionInvoiceID *string `json:"commission_invoice_id"`
	CommissionInvoiceNo *string `json:"commission_invoice_no"`
}

func listFilter(c *gin.Context, column string, where *[]string, args *[]any) bool {
	st := strings.ToUpper(strings.TrimSpace(c.Query("status")))
	if st == "" {
		return true
	}
	if !financeStatus.MatchString(st) {
		apiresponse.BadRequest(c, "status is invalid")
		return false
	}
	*where = append(*where, column+" = ?")
	*args = append(*args, st)
	return true
}

// RegisterLists mounts GET /portal/refunds and GET /portal/settlements (portal.read already required on the group).
func RegisterLists(portal *gin.RouterGroup, db *sql.DB) {
	portal.GET("/refunds", auth.RequirePermission("refund.review", "refund.approve"), listRefunds(db))
	portal.GET("/settlements", auth.RequirePermission("settlement.review", "settlement.approve"), listSettlements(db))
}

// listRefunds: ?status, ?limit, ?offset; oldest first so the queue is worked in order. meta.approval_limit is the
// caller's limit ("" = no upper limit, null = may not approve).
func listRefunds(db *sql.DB) gin.HandlerFunc {
	return func(c *gin.Context) {
		limit, offset, ok := apiresponse.Page(c)
		if !ok {
			return
		}
		p, _ := auth.CurrentPrincipal(c)
		ctx := c.Request.Context()
		where, args := []string{"1 = 1"}, []any{}
		if !listFilter(c, "rr.status", &where, &args) {
			return
		}
		cond := strings.Join(where, " AND ")
		var total int
		if err := db.QueryRowContext(ctx, "SELECT COUNT(*) FROM refund_requests rr WHERE "+cond, args...).Scan(&total); err != nil {
			apiresponse.Internal(c)
			return
		}
		rows, err := db.QueryContext(ctx, `SELECT rr.id, rr.booking_id, COALESCE(b.booking_code, ''), rr.status, rr.psp_refund_status, rr.method,
			rr.reason_code, COALESCE(rr.reason_text, ''), CAST(rr.requested_amount AS CHAR), CAST(rr.calculated_amount AS CHAR),
			CAST(rr.approved_amount AS CHAR), rr.currency_code, rr.risk_flag, COALESCE(u.email, ''), COALESCE(rr.requested_by, ''),
			DATE_FORMAT(rr.created_at, `+dbtime.SQLDateTime+`)
			FROM refund_requests rr LEFT JOIN bookings b ON b.id = rr.booking_id LEFT JOIN users u ON u.id = rr.requested_by
			WHERE `+cond+` ORDER BY rr.created_at ASC, rr.id ASC LIMIT ? OFFSET ?`, append(append([]any{}, args...), limit, offset)...)
		if err != nil {
			apiresponse.Internal(c)
			return
		}
		defer rows.Close()
		items := []refundRow{}
		for rows.Next() {
			var r refundRow
			if err := rows.Scan(&r.ID, &r.BookingID, &r.BookingCode, &r.Status, &r.PSPStatus, &r.Method, &r.ReasonCode, &r.ReasonText,
				&r.Requested, &r.Calculated, &r.Approved, &r.Currency, &r.Risk, &r.RequestedByMail, &r.requester, &r.CreatedAt); err != nil {
				apiresponse.Internal(c)
				return
			}
			items = append(items, r)
		}
		if rows.Err() != nil {
			apiresponse.Internal(c)
			return
		}
		var lim *money.Amount
		canApprove := false
		if p.Permissions["refund.approve"] {
			if lim, canApprove, err = refund.ApprovalLimit(ctx, db, p.Roles); err != nil {
				apiresponse.Internal(c)
				return
			}
		}
		for i := range items {
			items[i].Actions = refundActions(items[i], p.UserID, canApprove, lim)
		}
		var meta any // null: the caller cannot approve refunds
		if canApprove {
			meta = ""
			if lim != nil {
				meta = lim.String()
			}
		}
		apiresponse.OK(c, gin.H{"items": items, "total": total, "limit": limit, "offset": offset, "approval_limit": meta})
	}
}

func refundActions(r refundRow, caller string, canApprove bool, lim *money.Amount) []string {
	actions := []string{}
	if !canApprove || r.requester == caller {
		return actions
	}
	switch r.Status {
	case "REQUESTED", "UNDER_REVIEW":
		amt := r.Requested
		if r.Calculated != nil {
			amt = *r.Calculated
		}
		a, err := money.Parse(amt)
		if err == nil && (lim == nil || a <= *lim) {
			actions = append(actions, "approve")
		}
		actions = append(actions, "reject") // rejecting is never limited by amount
	case "APPROVED":
		if r.PSPStatus != nil && *r.PSPStatus == "FAILED" {
			actions = append(actions, "execute")
		}
	}
	return actions
}

// listSettlements: ?status, ?limit, ?offset; newest period first.
func listSettlements(db *sql.DB) gin.HandlerFunc {
	return func(c *gin.Context) {
		limit, offset, ok := apiresponse.Page(c)
		if !ok {
			return
		}
		p, _ := auth.CurrentPrincipal(c)
		ctx := c.Request.Context()
		where, args := []string{"1 = 1"}, []any{}
		if !listFilter(c, "s.status", &where, &args) {
			return
		}
		cond := strings.Join(where, " AND ")
		var total int
		if err := db.QueryRowContext(ctx, "SELECT COUNT(*) FROM partner_settlement_batches s WHERE "+cond, args...).Scan(&total); err != nil {
			apiresponse.Internal(c)
			return
		}
		rows, err := db.QueryContext(ctx, `SELECT s.id, s.partner_id, COALESCE(pt.legal_name, ''), DATE_FORMAT(s.period_from, '%Y-%m-%d'),
			DATE_FORMAT(s.period_to, '%Y-%m-%d'), s.currency_code, CAST(s.gross_sales AS CHAR), CAST(s.commission_total AS CHAR),
			CAST(s.fees_total AS CHAR), CAST(s.refunds_total AS CHAR), CAST(s.net_amount AS CHAR), s.status, s.on_hold_reason,
			COALESCE(s.created_by, ''), COALESCE(s.reviewed_by, ''), DATE_FORMAT(s.created_at, `+dbtime.SQLDateTime+`), t.id, t.document_no
			FROM partner_settlement_batches s LEFT JOIN partners pt ON pt.id = s.partner_id LEFT JOIN tax_documents t ON t.commission_batch_key = s.id
			WHERE `+cond+` ORDER BY s.period_to DESC, s.id DESC LIMIT ? OFFSET ?`, append(append([]any{}, args...), limit, offset)...)
		if err != nil {
			apiresponse.Internal(c)
			return
		}
		defer rows.Close()
		items := []settlementRow{}
		for rows.Next() {
			var r settlementRow
			if err := rows.Scan(&r.ID, &r.PartnerID, &r.PartnerName, &r.PeriodFrom, &r.PeriodTo, &r.Currency, &r.Gross, &r.Commission,
				&r.Fees, &r.Refunds, &r.Net, &r.Status, &r.OnHold, &r.createdBy, &r.reviewedBy, &r.CreatedAt, &r.CommissionInvoiceID, &r.CommissionInvoiceNo); err != nil {
				apiresponse.Internal(c)
				return
			}
			r.Actions = settlementActions(r, p)
			items = append(items, r)
		}
		if rows.Err() != nil {
			apiresponse.Internal(c)
			return
		}
		apiresponse.OK(c, gin.H{"items": items, "total": total, "limit": limit, "offset": offset})
	}
}

func settlementActions(r settlementRow, p auth.Principal) []string {
	actions := []string{}
	switch r.Status {
	case "CALCULATED":
		if p.Permissions["settlement.review"] {
			actions = append(actions, "review")
		}
	case "UNDER_REVIEW":
		// separation of duties: the approver is neither the creator nor the reviewer
		if p.Permissions["settlement.approve"] && p.UserID != r.createdBy && p.UserID != r.reviewedBy {
			actions = append(actions, "approve")
		}
	case "APPROVED", "FAILED":
		if p.Permissions["settlement.approve"] {
			actions = append(actions, "payout")
		}
	case "PAID":
		// Sabai's commission tax invoice (design 0006); once issued the row carries its number instead
		if p.Permissions["tax_document.issue"] && r.CommissionInvoiceID == nil && r.Commission != "0.00" && !strings.HasPrefix(r.Commission, "-") {
			actions = append(actions, "commission_invoice")
		}
	}
	return actions
}
