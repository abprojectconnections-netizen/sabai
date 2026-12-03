package partnerportal

// Availability: a partner's owner or PARTNER_ADMIN sees and edits capacity and price per day for its own products.
//
//	GET   /partner/:pid/products/:prod/availability?from=YYYY-MM-DD&days=N   (default today, 30 days; at most 90)
//	PATCH /partner/:pid/availability/:aid   {"quantity_total": 12, "base_price": "1450.00"}   (either or both)
//
// Rules: only today or later can change (past days are history); capacity can never go below what is already sold
// (409, and the database CHECK enforces it too); a new price applies to new bookings only, because a booking stores
// its own total. Every change is audited in the same transaction as partner.availability.updated with before/after.

import (
	"context"
	"database/sql"
	"errors"
	"regexp"
	"strconv"
	"time"

	"github.com/gin-gonic/gin"

	"github.com/travel-super-app/backend/internal/audit"
	"github.com/travel-super-app/backend/internal/auth"
	"github.com/travel-super-app/backend/internal/platform/apiresponse"
)

const (
	maxDays     = 90
	maxCapacity = 100000
)

var priceRe = regexp.MustCompile(`^[0-9]{1,8}(\.[0-9]{1,2})?$`)

type availabilityRow struct {
	ID              string `json:"id"`
	InventoryItemID string `json:"inventory_item_id"`
	SKU             string `json:"sku"`
	ServiceDate     string `json:"service_date"`
	QuantityTotal   int    `json:"quantity_total"`
	QuantitySold    int    `json:"quantity_sold"`
	BasePrice       string `json:"base_price"`
	Currency        string `json:"currency"`
	Editable        bool   `json:"editable"`
}

const availabilitySelect = `SELECT a.id, i.id, i.sku, DATE_FORMAT(a.service_date, '%Y-%m-%d'), a.quantity_total, a.quantity_sold,
	CAST(a.base_price AS CHAR), a.currency_code, a.service_date >= UTC_DATE()
	FROM inventory_availability a JOIN inventory_items i ON i.id = a.inventory_item_id
	JOIN supplier_products sp ON sp.id = i.supplier_product_id`

func scanAvailability(s interface{ Scan(...any) error }) (availabilityRow, error) {
	var r availabilityRow
	err := s.Scan(&r.ID, &r.InventoryItemID, &r.SKU, &r.ServiceDate, &r.QuantityTotal, &r.QuantitySold, &r.BasePrice, &r.Currency, &r.Editable)
	return r, err
}

func availability(db *sql.DB) gin.HandlerFunc {
	return func(c *gin.Context) {
		if _, err := scope(c, db, func(m Membership) bool { return m.CanManage }); err != nil {
			return
		}
		from := time.Now().UTC().Format("2006-01-02")
		if q := c.Query("from"); q != "" {
			if _, err := time.Parse("2006-01-02", q); err != nil {
				apiresponse.BadRequest(c, "from must be YYYY-MM-DD")
				return
			}
			from = q
		}
		days := 30
		if q := c.Query("days"); q != "" {
			n, err := strconv.Atoi(q)
			if err != nil || n < 1 || n > maxDays {
				apiresponse.BadRequest(c, "days must be 1-90")
				return
			}
			days = n
		}
		ctx := c.Request.Context()
		pid, prod := c.Param("pid"), c.Param("prod")
		var one int
		if err := db.QueryRowContext(ctx, "SELECT 1 FROM supplier_products WHERE id = ? AND partner_id = ?", prod, pid).Scan(&one); err != nil {
			if errors.Is(err, sql.ErrNoRows) {
				apiresponse.NotFound(c, "product not found")
				return
			}
			apiresponse.Internal(c)
			return
		}
		rows, err := db.QueryContext(ctx, availabilitySelect+`
			WHERE sp.id = ? AND sp.partner_id = ? AND a.service_date >= ? AND a.service_date < DATE_ADD(?, INTERVAL ? DAY)
			ORDER BY a.service_date, i.sku, a.id`, prod, pid, from, from, days)
		if err != nil {
			apiresponse.Internal(c)
			return
		}
		defer rows.Close()
		items := []availabilityRow{}
		for rows.Next() {
			r, err := scanAvailability(rows)
			if err != nil {
				apiresponse.Internal(c)
				return
			}
			items = append(items, r)
		}
		if rows.Err() != nil {
			apiresponse.Internal(c)
			return
		}
		apiresponse.OK(c, gin.H{"items": items, "from": from, "days": days})
	}
}

type availabilityPatch struct {
	QuantityTotal *int    `json:"quantity_total"`
	BasePrice     *string `json:"base_price"`
}

var (
	errPastDay     = errors.New("past day")
	errBelowSold   = errors.New("below sold")
	errNotThisPart = errors.New("not this partner")
)

func updateAvailability(db *sql.DB) gin.HandlerFunc {
	return func(c *gin.Context) {
		if _, err := scope(c, db, func(m Membership) bool { return m.CanManage }); err != nil {
			return
		}
		var in availabilityPatch
		if err := c.ShouldBindJSON(&in); err != nil || (in.QuantityTotal == nil && in.BasePrice == nil) {
			apiresponse.BadRequest(c, "send quantity_total and/or base_price")
			return
		}
		if in.QuantityTotal != nil && (*in.QuantityTotal < 0 || *in.QuantityTotal > maxCapacity) {
			apiresponse.BadRequest(c, "quantity_total must be 0-100000")
			return
		}
		if in.BasePrice != nil && !priceRe.MatchString(*in.BasePrice) {
			apiresponse.BadRequest(c, "base_price must be a non-negative amount with at most 2 decimals, e.g. \"1450.00\"")
			return
		}
		p, _ := auth.CurrentPrincipal(c)
		ctx := c.Request.Context()
		var after availabilityRow
		err := inTx(ctx, db, func(tx *sql.Tx) error {
			before, err := scanAvailability(tx.QueryRowContext(ctx, availabilitySelect+` WHERE a.id = ? AND sp.partner_id = ? FOR UPDATE`,
				c.Param("aid"), c.Param("pid")))
			if errors.Is(err, sql.ErrNoRows) {
				return errNotThisPart
			}
			if err != nil {
				return err
			}
			if !before.Editable {
				return errPastDay
			}
			qty, price := before.QuantityTotal, before.BasePrice
			if in.QuantityTotal != nil {
				qty = *in.QuantityTotal
			}
			if in.BasePrice != nil {
				price = *in.BasePrice
			}
			if qty < before.QuantitySold {
				return errBelowSold
			}
			if _, err := tx.ExecContext(ctx, `UPDATE inventory_availability SET quantity_total = ?, base_price = ?, updated_at = ?
				WHERE id = ? AND quantity_sold <= ?`, qty, price, time.Now().UTC(), before.ID, qty); err != nil {
				return err
			}
			if after, err = scanAvailability(tx.QueryRowContext(ctx, availabilitySelect+` WHERE a.id = ?`, before.ID)); err != nil {
				return err
			}
			return audit.Log(ctx, tx, audit.Entry{ActorUserID: p.UserID, Action: "partner.availability.updated",
				SubjectType: "inventory_availability", SubjectID: before.ID,
				Before:    gin.H{"partner_id": c.Param("pid"), "service_date": before.ServiceDate, "quantity_total": before.QuantityTotal, "base_price": before.BasePrice},
				After:     gin.H{"quantity_total": after.QuantityTotal, "base_price": after.BasePrice, "quantity_sold": after.QuantitySold},
				IPAddress: c.ClientIP(), RequestID: c.GetString("request_id")})
		})
		switch {
		case errors.Is(err, errNotThisPart):
			apiresponse.NotFound(c, "availability not found")
		case errors.Is(err, errPastDay):
			apiresponse.Conflict(c, "past days cannot be changed")
		case errors.Is(err, errBelowSold):
			apiresponse.Conflict(c, "quantity_total cannot be lower than the quantity already sold")
		case err != nil:
			apiresponse.Internal(c)
		default:
			apiresponse.OK(c, after)
		}
	}
}

func inTx(ctx context.Context, db *sql.DB, fn func(tx *sql.Tx) error) error {
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if err := fn(tx); err != nil {
		return err
	}
	return tx.Commit()
}
