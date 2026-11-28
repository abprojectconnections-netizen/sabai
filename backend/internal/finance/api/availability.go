package api

import (
	"database/sql"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/travel-super-app/backend/internal/platform/apiresponse"
)

// MaxAvailabilityDays bounds one availability request (inclusive range), so a calendar view stays one cheap indexed scan.
const MaxAvailabilityDays = 62

// DefaultAvailabilityDays is the window returned when the client gives no `to`.
const DefaultAvailabilityDays = 30

// itemAvailability lists, per service date, how many units of one bookable item are left and at what price.
// Public and read-only. Units held by unpaid bookings are already counted in quantity_sold, so `remaining` is
// what POST /bookings can still take; it is a snapshot, and the booking request remains the only authority.
// Sold-out days are returned with remaining 0 so a calendar can show them as full. Past dates are never returned.
func itemAvailability(db *sql.DB, now func() time.Time) gin.HandlerFunc {
	return func(c *gin.Context) {
		id := c.Param("id")
		if _, err := uuid.Parse(id); err != nil {
			apiresponse.BadRequest(c, "id must be a UUID")
			return
		}
		today := now().UTC().Truncate(24 * time.Hour)
		from, to := today, time.Time{}
		if s := c.Query("from"); s != "" {
			d, err := time.Parse("2006-01-02", s)
			if err != nil {
				apiresponse.BadRequest(c, "from must be YYYY-MM-DD")
				return
			}
			if d.After(from) {
				from = d
			}
		}
		if s := c.Query("to"); s != "" {
			d, err := time.Parse("2006-01-02", s)
			if err != nil {
				apiresponse.BadRequest(c, "to must be YYYY-MM-DD")
				return
			}
			to = d
		} else {
			to = from.AddDate(0, 0, DefaultAvailabilityDays-1)
		}
		if to.Before(from) {
			apiresponse.BadRequest(c, "to must not be before from (or today)")
			return
		}
		if int(to.Sub(from).Hours()/24)+1 > MaxAvailabilityDays {
			apiresponse.BadRequest(c, "the range can cover at most 62 days")
			return
		}

		ctx := c.Request.Context()
		var title, category string
		err := db.QueryRowContext(ctx, `SELECT COALESCE(sp.title, i.sku), sp.category
			FROM inventory_items i
			JOIN supplier_products sp ON sp.id = i.supplier_product_id
			JOIN partners p ON p.id = sp.partner_id AND p.status = 'APPROVED'
			WHERE i.id = ? AND i.status = 'ACTIVE'`, id).Scan(&title, &category)
		if err == sql.ErrNoRows {
			apiresponse.NotFound(c, "item not found or not bookable")
			return
		} else if err != nil {
			apiresponse.Internal(c)
			return
		}

		rows, err := db.QueryContext(ctx, `SELECT service_date, quantity_total - quantity_sold, base_price, currency_code
			FROM inventory_availability
			WHERE inventory_item_id = ? AND service_date BETWEEN ? AND ?
			ORDER BY service_date`, id, from.Format("2006-01-02"), to.Format("2006-01-02"))
		if err != nil {
			apiresponse.Internal(c)
			return
		}
		defer rows.Close()
		days := []gin.H{}
		for rows.Next() {
			var day time.Time
			var remaining int
			var price, currency string
			if err := rows.Scan(&day, &remaining, &price, &currency); err != nil {
				apiresponse.Internal(c)
				return
			}
			days = append(days, gin.H{"date": day.Format("2006-01-02"), "remaining": remaining, "available": remaining > 0, "price": price, "currency": currency})
		}
		if rows.Err() != nil {
			apiresponse.Internal(c)
			return
		}
		apiresponse.OK(c, gin.H{"item_id": id, "title": title, "category": category,
			"from": from.Format("2006-01-02"), "to": to.Format("2006-01-02"), "days": days})
	}
}
