// Package partnerportal serves a partner's own data to the people who work for that partner: its owner
// (partners.owner_user_id) and its members (partner_users: PARTNER_ADMIN, PARTNER_FINANCE).
//
// Every request is scoped by membership, checked in the database on each call: a partner the caller does not belong to
// answers 404, so other partners' existence is not revealed. Permissions and membership roles must both allow it:
//
//	products, bookings : partner.manage.own  and member role OWNER or PARTNER_ADMIN
//	settlements        : settlement.read.own and member role OWNER or PARTNER_FINANCE
//	availability (read and edit capacity/price per day, see availability.go): as products
//
// Customer data is minimised: a partner sees the customer's first name and what was booked, never e-mail, phone or
// payment details.
package partnerportal

import (
	"database/sql"
	"errors"
	"strings"

	"github.com/gin-gonic/gin"

	"github.com/travel-super-app/backend/internal/auth"
	"github.com/travel-super-app/backend/internal/platform/apiresponse"
	"github.com/travel-super-app/backend/internal/platform/dbtime"
)

const (
	RoleOwner   = "OWNER"
	RoleAdmin   = "PARTNER_ADMIN"
	RoleFinance = "PARTNER_FINANCE"
)

// Membership is one partner the caller works for.
type Membership struct {
	PartnerID  string `json:"partner_id"`
	LegalName  string `json:"legal_name"`
	Status     string `json:"status"`
	MemberRole string `json:"member_role"`
	CanManage  bool   `json:"can_manage"`  // products and bookings
	CanFinance bool   `json:"can_finance"` // settlements
	// Paid bookings waiting for this partner to confirm or decline (only for people who can act on them; 0 otherwise).
	BookingsToConfirm int `json:"bookings_to_confirm"`
}

// toConfirm: paid and not handed to the Sabai team as "cannot serve". The same condition backs ?to_confirm=true.
const toConfirm = `b.status = 'PAID' AND NOT EXISTS (SELECT 1 FROM disputes d WHERE d.booking_id = b.id AND d.reason = '` + declineReason + `'
	AND d.status IN ('OPEN','IN_REVIEW') AND d.deleted_at IS NULL)`

func memberships(c *gin.Context, db *sql.DB, p auth.Principal) ([]Membership, error) {
	rows, err := db.QueryContext(c.Request.Context(), `
		SELECT p.id, p.legal_name, p.status, 'OWNER' FROM partners p WHERE p.owner_user_id = ? AND p.deleted_at IS NULL
		UNION ALL
		SELECT p.id, p.legal_name, p.status, pu.partner_role FROM partner_users pu JOIN partners p ON p.id = pu.partner_id
		WHERE pu.user_id = ? AND pu.deleted_at IS NULL AND p.deleted_at IS NULL AND p.owner_user_id <> ?
		ORDER BY 2, 1`, p.UserID, p.UserID, p.UserID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []Membership{}
	for rows.Next() {
		var m Membership
		if err := rows.Scan(&m.PartnerID, &m.LegalName, &m.Status, &m.MemberRole); err != nil {
			return nil, err
		}
		m.CanManage = p.Permissions["partner.manage.own"] && (m.MemberRole == RoleOwner || m.MemberRole == RoleAdmin)
		m.CanFinance = p.Permissions["settlement.read.own"] && (m.MemberRole == RoleOwner || m.MemberRole == RoleFinance)
		out = append(out, m)
	}
	return out, rows.Err()
}

var errNoAccess = errors.New("no access")

// scope returns the caller's membership of :pid when it grants what the endpoint needs; otherwise it has already
// answered 404 (not a member, or a member whose role does not cover this data).
func scope(c *gin.Context, db *sql.DB, need func(Membership) bool) (Membership, error) {
	p, _ := auth.CurrentPrincipal(c)
	all, err := memberships(c, db, p)
	if err != nil {
		apiresponse.Internal(c)
		return Membership{}, err
	}
	for _, m := range all {
		if m.PartnerID == c.Param("pid") && need(m) {
			return m, nil
		}
	}
	apiresponse.NotFound(c, "partner not found")
	return Membership{}, errNoAccess
}

// RegisterRoutes mounts /partner under the authenticated group.
func RegisterRoutes(secured *gin.RouterGroup, db *sql.DB) {
	g := secured.Group("/partner")
	g.Use(auth.RequirePermission("partner.manage.own", "settlement.read.own"))
	g.GET("/me", func(c *gin.Context) {
		p, _ := auth.CurrentPrincipal(c)
		m, err := memberships(c, db, p)
		if err != nil {
			apiresponse.Internal(c)
			return
		}
		for i := range m {
			if !m[i].CanManage {
				continue
			}
			if err := db.QueryRowContext(c.Request.Context(), "SELECT COUNT(*) FROM bookings b WHERE b.partner_id = ? AND b.deleted_at IS NULL AND "+toConfirm,
				m[i].PartnerID).Scan(&m[i].BookingsToConfirm); err != nil {
				apiresponse.Internal(c)
				return
			}
		}
		apiresponse.OK(c, gin.H{"partners": m})
	})
	g.GET("/:pid/products", auth.RequirePermission("partner.manage.own"), products(db))
	g.GET("/:pid/bookings", auth.RequirePermission("partner.manage.own"), bookings(db))
	g.GET("/:pid/settlements", auth.RequirePermission("settlement.read.own"), settlements(db))
	g.GET("/:pid/products/:prod/availability", auth.RequirePermission("partner.manage.own"), availability(db))
	g.PATCH("/:pid/availability/:aid", auth.RequirePermission("partner.manage.own"), updateAvailability(db))
	g.POST("/:pid/products/:prod/availability", auth.RequirePermission("partner.manage.own"), createAvailability(db))
	g.PATCH("/:pid/inventory-items/:iid", auth.RequirePermission("partner.manage.own"), setItemStatus(db))
	g.POST("/:pid/bookings/:bid/confirm", auth.RequirePermission("partner.manage.own"), confirmBooking(db))
	g.POST("/:pid/bookings/:bid/decline", auth.RequirePermission("partner.manage.own"), declineBooking(db))
}

type product struct {
	ID               string  `json:"id"`
	Title            string  `json:"title"`
	Category         string  `json:"category"`
	ConfirmationMode string  `json:"confirmation_mode"`
	PriceFrom        *string `json:"price_from"`
	Next30Remaining  int     `json:"next_30_days_remaining"`
	Next30Sold       int     `json:"next_30_days_sold"`
}

func products(db *sql.DB) gin.HandlerFunc {
	return func(c *gin.Context) {
		if _, err := scope(c, db, func(m Membership) bool { return m.CanManage }); err != nil {
			return
		}
		limit, offset, ok := apiresponse.Page(c)
		if !ok {
			return
		}
		ctx := c.Request.Context()
		pid := c.Param("pid")
		var total int
		if err := db.QueryRowContext(ctx, "SELECT COUNT(*) FROM supplier_products WHERE partner_id = ?", pid).Scan(&total); err != nil {
			apiresponse.Internal(c)
			return
		}
		rows, err := db.QueryContext(ctx, `SELECT sp.id, COALESCE(sp.title, sp.external_ref), sp.category, sp.confirmation_mode,
			(SELECT CAST(MIN(a.base_price) AS CHAR) FROM inventory_items i JOIN inventory_availability a ON a.inventory_item_id = i.id
			  WHERE i.supplier_product_id = sp.id AND a.service_date >= CURDATE()),
			COALESCE((SELECT SUM(a.quantity_total - a.quantity_sold) FROM inventory_items i JOIN inventory_availability a ON a.inventory_item_id = i.id
			  WHERE i.supplier_product_id = sp.id AND a.service_date BETWEEN CURDATE() AND DATE_ADD(CURDATE(), INTERVAL 30 DAY)), 0),
			COALESCE((SELECT SUM(a.quantity_sold) FROM inventory_items i JOIN inventory_availability a ON a.inventory_item_id = i.id
			  WHERE i.supplier_product_id = sp.id AND a.service_date BETWEEN CURDATE() AND DATE_ADD(CURDATE(), INTERVAL 30 DAY)), 0)
			FROM supplier_products sp WHERE sp.partner_id = ? ORDER BY sp.created_at, sp.id LIMIT ? OFFSET ?`, pid, limit, offset)
		if err != nil {
			apiresponse.Internal(c)
			return
		}
		defer rows.Close()
		items := []product{}
		for rows.Next() {
			var p product
			if err := rows.Scan(&p.ID, &p.Title, &p.Category, &p.ConfirmationMode, &p.PriceFrom, &p.Next30Remaining, &p.Next30Sold); err != nil {
				apiresponse.Internal(c)
				return
			}
			items = append(items, p)
		}
		if rows.Err() != nil {
			apiresponse.Internal(c)
			return
		}
		apiresponse.OK(c, gin.H{"items": items, "total": total, "limit": limit, "offset": offset})
	}
}

type booking struct {
	ID           string  `json:"id"`
	Code         string  `json:"booking_code"`
	Status       string  `json:"status"`
	Title        string  `json:"title"`
	ServiceDate  *string `json:"service_date"`
	Quantity     int     `json:"quantity"`
	Total        string  `json:"total_amount"`
	Currency     string  `json:"currency"`
	CustomerName string  `json:"customer_first_name"`
	CreatedAt    string  `json:"created_at"`
	Declined     bool    `json:"declined"` // the partner said it cannot serve it; the Sabai team is handling it
}

// Bookings a partner sees: money received or later. Unpaid drafts and failed payments are not theirs to act on.
const partnerVisible = "b.status NOT IN ('PENDING','DRAFT','PENDING_PAYMENT','PAYMENT_FAILED')"

func bookings(db *sql.DB) gin.HandlerFunc {
	return func(c *gin.Context) {
		if _, err := scope(c, db, func(m Membership) bool { return m.CanManage }); err != nil {
			return
		}
		limit, offset, ok := apiresponse.Page(c)
		if !ok {
			return
		}
		ctx := c.Request.Context()
		where, args := []string{"b.partner_id = ?", "b.deleted_at IS NULL", partnerVisible}, []any{c.Param("pid")}
		if st := strings.ToUpper(strings.TrimSpace(c.Query("status"))); st != "" {
			if !statusRe(st) {
				apiresponse.BadRequest(c, "status is invalid")
				return
			}
			where, args = append(where, "b.status = ?"), append(args, st)
		}
		if tc := c.Query("to_confirm"); tc != "" {
			if tc != "true" && tc != "false" {
				apiresponse.BadRequest(c, "to_confirm must be true or false")
				return
			}
			if tc == "true" {
				where = append(where, toConfirm)
			}
		}
		cond := strings.Join(where, " AND ")
		var total int
		if err := db.QueryRowContext(ctx, "SELECT COUNT(*) FROM bookings b WHERE "+cond, args...).Scan(&total); err != nil {
			apiresponse.Internal(c)
			return
		}
		rows, err := db.QueryContext(ctx, `SELECT b.id, b.booking_code, b.status,
			COALESCE((SELECT MIN(COALESCE(sp.title, sp.external_ref)) FROM booking_items bi JOIN inventory_items i ON i.id = bi.reference_id
			  JOIN supplier_products sp ON sp.id = i.supplier_product_id WHERE bi.booking_id = b.id AND bi.deleted_at IS NULL), ''),
			(SELECT DATE_FORMAT(MIN(bi.service_date), '%Y-%m-%d') FROM booking_items bi WHERE bi.booking_id = b.id AND bi.deleted_at IS NULL),
			COALESCE((SELECT SUM(bi.quantity) FROM booking_items bi WHERE bi.booking_id = b.id AND bi.deleted_at IS NULL), 0),
			CAST(b.total_amount AS CHAR), b.currency_code,
			COALESCE((SELECT up.first_name FROM user_profiles up WHERE up.user_id = b.user_id LIMIT 1), ''),
			DATE_FORMAT(b.created_at, `+dbtime.SQLDateTime+`),
			EXISTS (SELECT 1 FROM disputes d WHERE d.booking_id = b.id AND d.reason = '`+declineReason+`' AND d.status IN ('OPEN','IN_REVIEW') AND d.deleted_at IS NULL)
			FROM bookings b WHERE `+cond+` ORDER BY b.created_at DESC, b.id DESC LIMIT ? OFFSET ?`, append(append([]any{}, args...), limit, offset)...)
		if err != nil {
			apiresponse.Internal(c)
			return
		}
		defer rows.Close()
		items := []booking{}
		for rows.Next() {
			var b booking
			if err := rows.Scan(&b.ID, &b.Code, &b.Status, &b.Title, &b.ServiceDate, &b.Quantity, &b.Total, &b.Currency, &b.CustomerName, &b.CreatedAt, &b.Declined); err != nil {
				apiresponse.Internal(c)
				return
			}
			items = append(items, b)
		}
		if rows.Err() != nil {
			apiresponse.Internal(c)
			return
		}
		apiresponse.OK(c, gin.H{"items": items, "total": total, "limit": limit, "offset": offset})
	}
}

func statusRe(s string) bool {
	if len(s) == 0 || len(s) > 40 {
		return false
	}
	for _, r := range s {
		if (r < 'A' || r > 'Z') && r != '_' {
			return false
		}
	}
	return true
}

type settlement struct {
	ID         string  `json:"id"`
	PeriodFrom string  `json:"period_from"`
	PeriodTo   string  `json:"period_to"`
	Currency   string  `json:"currency"`
	Gross      string  `json:"gross_sales"`
	Commission string  `json:"commission_total"`
	Fees       string  `json:"fees_total"`
	Refunds    string  `json:"refunds_total"`
	Net        string  `json:"net_amount"`
	Status     string  `json:"status"`
	OnHold     *string `json:"on_hold_reason"`
	PaidAt     *string `json:"paid_at"`
	// Sabai's commission tax invoice for this batch, once issued (print: /partner/:pid/tax-documents/:id/print).
	CommissionInvoiceID *string `json:"commission_invoice_id"`
	CommissionInvoiceNo *string `json:"commission_invoice_no"`
}

func settlements(db *sql.DB) gin.HandlerFunc {
	return func(c *gin.Context) {
		if _, err := scope(c, db, func(m Membership) bool { return m.CanFinance }); err != nil {
			return
		}
		limit, offset, ok := apiresponse.Page(c)
		if !ok {
			return
		}
		ctx := c.Request.Context()
		pid := c.Param("pid")
		var total int
		if err := db.QueryRowContext(ctx, "SELECT COUNT(*) FROM partner_settlement_batches WHERE partner_id = ?", pid).Scan(&total); err != nil {
			apiresponse.Internal(c)
			return
		}
		rows, err := db.QueryContext(ctx, `SELECT s.id, DATE_FORMAT(s.period_from, '%Y-%m-%d'), DATE_FORMAT(s.period_to, '%Y-%m-%d'), s.currency_code,
			CAST(s.gross_sales AS CHAR), CAST(s.commission_total AS CHAR), CAST(s.fees_total AS CHAR), CAST(s.refunds_total AS CHAR),
			CAST(s.net_amount AS CHAR), s.status, s.on_hold_reason,
			(SELECT DATE_FORMAT(MAX(po.updated_at), `+dbtime.SQLDateTime+`) FROM partner_payouts po WHERE po.batch_id = s.id AND po.status = 'PAID'),
			t.id, t.document_no
			FROM partner_settlement_batches s LEFT JOIN tax_documents t ON t.commission_batch_key = s.id WHERE s.partner_id = ? ORDER BY s.period_to DESC, s.id DESC LIMIT ? OFFSET ?`, pid, limit, offset)
		if err != nil {
			apiresponse.Internal(c)
			return
		}
		defer rows.Close()
		items := []settlement{}
		for rows.Next() {
			var s settlement
			if err := rows.Scan(&s.ID, &s.PeriodFrom, &s.PeriodTo, &s.Currency, &s.Gross, &s.Commission, &s.Fees, &s.Refunds, &s.Net, &s.Status, &s.OnHold, &s.PaidAt, &s.CommissionInvoiceID, &s.CommissionInvoiceNo); err != nil {
				apiresponse.Internal(c)
				return
			}
			items = append(items, s)
		}
		if rows.Err() != nil {
			apiresponse.Internal(c)
			return
		}
		apiresponse.OK(c, gin.H{"items": items, "total": total, "limit": limit, "offset": offset})
	}
}
