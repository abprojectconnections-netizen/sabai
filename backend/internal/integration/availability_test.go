//go:build integration

package integration

import (
	"testing"
	"time"

	"github.com/google/uuid"
)

func availPath(item, query string) string {
	p := "/api/v1/catalog/items/" + item + "/availability"
	if query != "" {
		p += "?" + query
	}
	return p
}

func TestAvailabilityListsRemainingUnitsPerDayAndCountsHolds(t *testing.T) {
	i := newInventory(t, 5, "1500.00") // day +30
	day2 := time.Now().UTC().AddDate(0, 0, 31).Format("2006-01-02")
	day3 := time.Now().UTC().AddDate(0, 0, 32).Format("2006-01-02")
	past := time.Now().UTC().AddDate(0, 0, -2).Format("2006-01-02")
	mustOK(t, "day2 sold out", "INSERT INTO inventory_availability (id, created_at, updated_at, inventory_item_id, service_date, quantity_total, quantity_sold, base_price) VALUES (?, "+now+", "+now+", ?, ?, 2, 2, 1600.00)", uuid.NewString(), i.item, day2)
	mustOK(t, "day3", "INSERT INTO inventory_availability (id, created_at, updated_at, inventory_item_id, service_date, quantity_total, base_price) VALUES (?, "+now+", "+now+", ?, ?, 4, 1700.00)", uuid.NewString(), i.item, day3)
	mustOK(t, "past day", "INSERT INTO inventory_availability (id, created_at, updated_at, inventory_item_id, service_date, quantity_total, base_price) VALUES (?, "+now+", "+now+", ?, ?, 9, 100.00)", uuid.NewString(), i.item, past)

	// an unpaid booking holds 2 units: they must already be gone from `remaining`
	u := newUser(t)
	if r := idem(t, "POST", "/api/v1/bookings", u.Token, "av-"+uuid.NewString(), i.body(2, "")); r.Status != 201 {
		t.Fatalf("booking: %d %v", r.Status, r.Body)
	}

	r := call(t, "GET", availPath(i.item, "from="+past+"&to="+day3), "", nil) // public: no token
	if r.Status != 200 {
		t.Fatalf("availability: %d %v", r.Status, r.Body)
	}
	d := r.data()
	days, _ := d["days"].([]any)
	if d["title"] != "DAY-TOUR" || d["category"] != "TOUR" || len(days) != 3 {
		t.Fatalf("expected 3 future days (past clipped): %v", r.Body)
	}
	want := []struct {
		date      string
		remaining float64
		available bool
		price     string
	}{{i.date, 3, true, "1500.00"}, {day2, 0, false, "1600.00"}, {day3, 4, true, "1700.00"}}
	for n, w := range want {
		m := days[n].(map[string]any)
		if m["date"] != w.date || m["remaining"] != w.remaining || m["available"] != w.available || m["price"] != w.price || m["currency"] != "THB" {
			t.Fatalf("day %d: got %v, want %+v", n, m, w)
		}
	}
	if d["from"] == past {
		t.Fatal("from must be clipped to today")
	}

	// the window can be narrowed to one day
	one := call(t, "GET", availPath(i.item, "from="+day3+"&to="+day3), "", nil)
	if got, _ := one.data()["days"].([]any); one.Status != 200 || len(got) != 1 {
		t.Fatalf("single day: %v", one.Body)
	}
}

func TestAvailabilityRejectsBadInputAndHidesUnbookableItems(t *testing.T) {
	i := newInventory(t, 3, "1000.00")
	for _, q := range []string{"from=2026-13-01", "to=yesterday", "from=2030-01-10&to=2030-01-01", "from=2030-01-01&to=2030-03-15"} {
		if r := call(t, "GET", availPath(i.item, q), "", nil); r.Status != 400 {
			t.Fatalf("%q = %d, want 400", q, r.Status)
		}
	}
	if r := call(t, "GET", availPath("not-a-uuid", ""), "", nil); r.Status != 400 {
		t.Fatalf("bad id = %d", r.Status)
	}
	if r := call(t, "GET", availPath(uuid.NewString(), ""), "", nil); r.Status != 404 {
		t.Fatalf("unknown item = %d", r.Status)
	}
	paused := newInventory(t, 3, "1000.00")
	mustOK(t, "pause", "UPDATE inventory_items SET status = 'PAUSED' WHERE id = ?", paused.item)
	pending := newInventory(t, 3, "1000.00")
	mustOK(t, "partner pending", "UPDATE partners SET status = 'PENDING' WHERE id = ?", pending.partner)
	for name, it := range map[string]inv{"paused item": paused, "unapproved partner": pending} {
		if r := call(t, "GET", availPath(it.item, ""), "", nil); r.Status != 404 {
			t.Fatalf("%s = %d, want 404", name, r.Status)
		}
	}
}

func TestBookingRefusesItemsOfAPartnerThatIsNotApproved(t *testing.T) {
	i := newInventory(t, 3, "1000.00")
	mustOK(t, "suspend", "UPDATE partners SET status = 'SUSPENDED' WHERE id = ?", i.partner)
	u := newUser(t)
	r := idem(t, "POST", "/api/v1/bookings", u.Token, "np-"+uuid.NewString(), i.body(1, ""))
	if r.Status != 400 {
		t.Fatalf("booking from a suspended partner = %d %v, want 400", r.Status, r.Body)
	}
	var sold int
	if err := db.QueryRow("SELECT quantity_sold FROM inventory_availability WHERE id = ?", i.avail).Scan(&sold); err != nil || sold != 0 {
		t.Fatalf("stock must be untouched: sold=%d err=%v", sold, err)
	}
}
