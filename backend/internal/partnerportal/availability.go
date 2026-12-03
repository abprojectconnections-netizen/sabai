package partnerportal

// Availability: a partner's owner or PARTNER_ADMIN sees and edits capacity and price per day for its own products.
//
//	GET   /partner/:pid/products/:prod/availability?from=YYYY-MM-DD&days=N   (default today, 30 days; at most 90)
//	PATCH /partner/:pid/availability/:aid   {"quantity_total": 12, "base_price": "1450.00"}   (either or both)
//	POST  /partner/:pid/products/:prod/availability   {"inventory_item_id", "from", "to", "quantity_total", "base_price"}
//	      opens new sale days; days that already exist are left as they are (reported as skipped)
//	PATCH /partner/:pid/inventory-items/:iid   {"status": "PAUSED"|"ACTIVE"}   pause or resume selling an item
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
	"github.com/google/uuid"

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
		inv, err := productItems(ctx, db, prod)
		if err != nil {
			apiresponse.Internal(c)
			return
		}
		apiresponse.OK(c, gin.H{"items": items, "inventory_items": inv, "from": from, "days": days})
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

type inventoryItem struct {
	ID     string `json:"id"`
	SKU    string `json:"sku"`
	Status string `json:"status"`
}

func productItems(ctx context.Context, db *sql.DB, prod string) ([]inventoryItem, error) {
	rows, err := db.QueryContext(ctx, "SELECT id, sku, status FROM inventory_items WHERE supplier_product_id = ? ORDER BY sku, id", prod)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []inventoryItem{}
	for rows.Next() {
		var it inventoryItem
		if err := rows.Scan(&it.ID, &it.SKU, &it.Status); err != nil {
			return nil, err
		}
		out = append(out, it)
	}
	return out, rows.Err()
}

type newDays struct {
	InventoryItemID string  `json:"inventory_item_id"`
	From            string  `json:"from"`
	To              string  `json:"to"`
	QuantityTotal   *int    `json:"quantity_total"`
	BasePrice       *string `json:"base_price"`
}

// createAvailability opens sale days [from, to] for one item of the product. Existing days keep their capacity and
// price (they are changed one by one with PATCH, which checks what is sold); only missing days are created.
func createAvailability(db *sql.DB) gin.HandlerFunc {
	return func(c *gin.Context) {
		if _, err := scope(c, db, func(m Membership) bool { return m.CanManage }); err != nil {
			return
		}
		var in newDays
		if err := c.ShouldBindJSON(&in); err != nil || in.InventoryItemID == "" || in.QuantityTotal == nil || in.BasePrice == nil {
			apiresponse.BadRequest(c, "inventory_item_id, from, to, quantity_total and base_price are required")
			return
		}
		from, err1 := time.Parse("2006-01-02", in.From)
		to, err2 := time.Parse("2006-01-02", in.To)
		today := time.Now().UTC().Truncate(24 * time.Hour)
		switch {
		case err1 != nil || err2 != nil:
			apiresponse.BadRequest(c, "from and to must be YYYY-MM-DD")
			return
		case from.Before(today):
			apiresponse.BadRequest(c, "from cannot be in the past")
			return
		case to.Before(from) || to.Sub(from) >= maxDays*24*time.Hour:
			apiresponse.BadRequest(c, "to must be on or after from, at most 90 days in one request")
			return
		case *in.QuantityTotal < 0 || *in.QuantityTotal > maxCapacity:
			apiresponse.BadRequest(c, "quantity_total must be 0-100000")
			return
		case !priceRe.MatchString(*in.BasePrice):
			apiresponse.BadRequest(c, "base_price must be a non-negative amount with at most 2 decimals, e.g. \"1450.00\"")
			return
		}
		p, _ := auth.CurrentPrincipal(c)
		ctx := c.Request.Context()
		created := 0
		total := int(to.Sub(from).Hours()/24) + 1
		err := inTx(ctx, db, func(tx *sql.Tx) error {
			var one int
			err := tx.QueryRowContext(ctx, `SELECT 1 FROM inventory_items i JOIN supplier_products sp ON sp.id = i.supplier_product_id
				WHERE i.id = ? AND sp.id = ? AND sp.partner_id = ? FOR UPDATE`, in.InventoryItemID, c.Param("prod"), c.Param("pid")).Scan(&one)
			if errors.Is(err, sql.ErrNoRows) {
				return errNotThisPart
			}
			if err != nil {
				return err
			}
			now := time.Now().UTC()
			for d := from; !d.After(to); d = d.AddDate(0, 0, 1) {
				res, err := tx.ExecContext(ctx, `INSERT IGNORE INTO inventory_availability
					(id, created_at, updated_at, inventory_item_id, service_date, quantity_total, base_price) VALUES (?, ?, ?, ?, ?, ?, ?)`,
					uuid.NewString(), now, now, in.InventoryItemID, d.Format("2006-01-02"), *in.QuantityTotal, *in.BasePrice)
				if err != nil {
					return err
				}
				n, _ := res.RowsAffected()
				created += int(n)
			}
			return audit.Log(ctx, tx, audit.Entry{ActorUserID: p.UserID, Action: "partner.availability.created",
				SubjectType: "inventory_item", SubjectID: in.InventoryItemID,
				Before: gin.H{"partner_id": c.Param("pid")},
				After: gin.H{"from": in.From, "to": in.To, "quantity_total": *in.QuantityTotal, "base_price": *in.BasePrice,
					"created": created, "skipped": total - created},
				IPAddress: c.ClientIP(), RequestID: c.GetString("request_id")})
		})
		switch {
		case errors.Is(err, errNotThisPart):
			apiresponse.NotFound(c, "inventory item not found")
		case err != nil:
			apiresponse.Internal(c)
		default:
			apiresponse.Created(c, gin.H{"created": created, "skipped": total - created})
		}
	}
}

var errRetired = errors.New("retired")

// setItemStatus pauses or resumes selling one item. A paused item disappears from the catalogue and new bookings are
// refused (booking service checks i.status); bookings already made are not touched. RETIRED is final and not the
// partner's to set or undo.
func setItemStatus(db *sql.DB) gin.HandlerFunc {
	return func(c *gin.Context) {
		if _, err := scope(c, db, func(m Membership) bool { return m.CanManage }); err != nil {
			return
		}
		var in struct {
			Status string `json:"status"`
		}
		if err := c.ShouldBindJSON(&in); err != nil || (in.Status != "ACTIVE" && in.Status != "PAUSED") {
			apiresponse.BadRequest(c, "status must be ACTIVE or PAUSED")
			return
		}
		p, _ := auth.CurrentPrincipal(c)
		ctx := c.Request.Context()
		var out inventoryItem
		err := inTx(ctx, db, func(tx *sql.Tx) error {
			err := tx.QueryRowContext(ctx, `SELECT i.id, i.sku, i.status FROM inventory_items i JOIN supplier_products sp ON sp.id = i.supplier_product_id
				WHERE i.id = ? AND sp.partner_id = ? FOR UPDATE`, c.Param("iid"), c.Param("pid")).Scan(&out.ID, &out.SKU, &out.Status)
			if errors.Is(err, sql.ErrNoRows) {
				return errNotThisPart
			}
			if err != nil {
				return err
			}
			if out.Status == "RETIRED" {
				return errRetired
			}
			if out.Status == in.Status {
				return nil // nothing to change, nothing to audit
			}
			before := out.Status
			if _, err := tx.ExecContext(ctx, "UPDATE inventory_items SET status = ? WHERE id = ?", in.Status, out.ID); err != nil {
				return err
			}
			out.Status = in.Status
			return audit.Log(ctx, tx, audit.Entry{ActorUserID: p.UserID, Action: "partner.inventory_item.status_changed",
				SubjectType: "inventory_item", SubjectID: out.ID,
				Before: gin.H{"partner_id": c.Param("pid"), "status": before}, After: gin.H{"status": in.Status},
				IPAddress: c.ClientIP(), RequestID: c.GetString("request_id")})
		})
		switch {
		case errors.Is(err, errNotThisPart):
			apiresponse.NotFound(c, "inventory item not found")
		case errors.Is(err, errRetired):
			apiresponse.Conflict(c, "a retired item cannot be changed")
		case err != nil:
			apiresponse.Internal(c)
		default:
			apiresponse.OK(c, out)
		}
	}
}
