//go:build integration

package integration

import (
	"testing"
	"time"

	"github.com/google/uuid"
)

func productOf(t *testing.T, i inv) string {
	t.Helper()
	var sp string
	if err := db.QueryRow("SELECT supplier_product_id FROM inventory_items WHERE id = ?", i.item).Scan(&sp); err != nil {
		t.Fatal(err)
	}
	return sp
}

func TestPartnerEditsAvailabilityPerRole(t *testing.T) {
	i, owner, admin, finance := partnerWithTeam(t)
	prod := productOf(t, i)
	list := "/api/v1/partner/" + i.partner + "/products/" + prod + "/availability?days=90"
	patch := "/api/v1/partner/" + i.partner + "/availability/" + i.avail

	r := call(t, "GET", list, admin.Token, nil)
	items, _ := r.data()["items"].([]any)
	if r.Status != 200 || len(items) != 1 {
		t.Fatalf("availability list = %d %v", r.Status, r.Body)
	}
	if row := items[0].(map[string]any); row["id"] != i.avail || row["quantity_total"] != float64(10) || row["base_price"] != "1500.00" || row["editable"] != true {
		t.Errorf("row = %v", row)
	}

	// finance member cannot manage; another partner's owner gets 404 (not revealed)
	if r := call(t, "PATCH", patch, finance.Token, map[string]any{"quantity_total": 5}); r.Status != 403 {
		t.Errorf("finance PATCH = %d, want 403", r.Status)
	}
	other, otherOwner, _, _ := partnerWithTeam(t)
	if r := call(t, "PATCH", patch, otherOwner.Token, map[string]any{"quantity_total": 5}); r.Status != 404 {
		t.Errorf("other owner PATCH = %d, want 404", r.Status)
	}
	if r := call(t, "GET", list, otherOwner.Token, nil); r.Status != 404 {
		t.Errorf("other owner GET = %d, want 404", r.Status)
	}
	// nor through their own partner id
	if r := call(t, "PATCH", "/api/v1/partner/"+other.partner+"/availability/"+i.avail, otherOwner.Token, map[string]any{"quantity_total": 5}); r.Status != 404 {
		t.Errorf("other owner via own pid = %d, want 404", r.Status)
	}
	if r := call(t, "GET", "/api/v1/partner/"+other.partner+"/products/"+prod+"/availability", otherOwner.Token, nil); r.Status != 404 {
		t.Errorf("other owner list via own pid = %d, want 404", r.Status)
	}

	// validation
	for _, body := range []map[string]any{{}, {"quantity_total": -1}, {"quantity_total": 100001}, {"base_price": "-1"}, {"base_price": "12.345"}, {"base_price": 100}} {
		if r := call(t, "PATCH", patch, owner.Token, body); r.Status != 400 {
			t.Errorf("PATCH %v = %d, want 400", body, r.Status)
		}
	}

	// sell 3, then capacity cannot go below 3
	customer := newUser(t)
	paid(t, i, customer, 3, "")
	if r := call(t, "PATCH", patch, admin.Token, map[string]any{"quantity_total": 2}); r.Status != 409 {
		t.Errorf("below sold = %d, want 409", r.Status)
	}
	r = call(t, "PATCH", patch, admin.Token, map[string]any{"quantity_total": 3, "base_price": "1450.50"})
	if r.Status != 200 || r.data()["quantity_total"] != float64(3) || r.data()["quantity_sold"] != float64(3) || r.data()["base_price"] != "1450.50" {
		t.Fatalf("PATCH = %d %v", r.Status, r.Body)
	}
	var n int
	if err := db.QueryRow("SELECT COUNT(*) FROM audit_logs WHERE action = 'partner.availability.updated' AND subject_id = ? AND actor_user_id = ?", i.avail, admin.ID).Scan(&n); err != nil || n != 1 {
		t.Errorf("audit rows = %d (%v), want 1", n, err)
	}
	// products list reflects the new price
	prods, _ := call(t, "GET", "/api/v1/partner/"+i.partner+"/products", owner.Token, nil).data()["items"].([]any)
	if len(prods) != 1 || prods[0].(map[string]any)["price_from"] != "1450.50" {
		t.Errorf("products after edit = %v", prods)
	}

	// past days are history: listed as not editable, and PATCH is refused
	past := uuid.NewString()
	yesterday := time.Now().UTC().AddDate(0, 0, -1).Format("2006-01-02")
	mustOK(t, "past day", "INSERT INTO inventory_availability (id, created_at, updated_at, inventory_item_id, service_date, quantity_total, base_price) VALUES (?, UTC_TIMESTAMP(6), UTC_TIMESTAMP(6), ?, ?, 4, '900.00')", past, i.item, yesterday)
	if r := call(t, "PATCH", "/api/v1/partner/"+i.partner+"/availability/"+past, owner.Token, map[string]any{"quantity_total": 8}); r.Status != 409 {
		t.Errorf("past day PATCH = %d, want 409", r.Status)
	}
	r = call(t, "GET", "/api/v1/partner/"+i.partner+"/products/"+prod+"/availability?from="+yesterday+"&days=1", owner.Token, nil)
	if items, _ := r.data()["items"].([]any); len(items) != 1 || items[0].(map[string]any)["editable"] != false {
		t.Errorf("past day row = %v", r.Body)
	}
	if r := call(t, "GET", list[:len(list)-len("?days=90")]+"?days=91", owner.Token, nil); r.Status != 400 {
		t.Errorf("days=91 = %d, want 400", r.Status)
	}
	if r := call(t, "GET", "/api/v1/partner/"+i.partner+"/products/"+uuid.NewString()+"/availability", owner.Token, nil); r.Status != 404 {
		t.Errorf("unknown product = %d, want 404", r.Status)
	}
}

func TestPartnerOpensDaysAndPausesItem(t *testing.T) {
	i, owner, admin, finance := partnerWithTeam(t)
	prod := productOf(t, i)
	base := "/api/v1/partner/" + i.partner
	day := func(n int) string { return time.Now().UTC().AddDate(0, 0, n).Format("2006-01-02") }
	open := func(u user, item, from, to string, qty int, price string) resp {
		return call(t, "POST", base+"/products/"+prod+"/availability", u.Token,
			map[string]any{"inventory_item_id": item, "from": from, "to": to, "quantity_total": qty, "base_price": price})
	}

	// the list names the product's items so a client can open days for a product that has none yet
	r := call(t, "GET", base+"/products/"+prod+"/availability", owner.Token, nil)
	if its, _ := r.data()["inventory_items"].([]any); len(its) != 1 || its[0].(map[string]any)["id"] != i.item || its[0].(map[string]any)["status"] != "ACTIVE" {
		t.Fatalf("inventory_items = %v", r.Body)
	}

	// days 28..32: day 30 already exists (newInventory) and keeps its capacity and price
	r = open(admin, i.item, day(28), day(32), 7, "1200.00")
	if r.Status != 201 || r.data()["created"] != float64(4) || r.data()["skipped"] != float64(1) {
		t.Fatalf("open days = %d %v", r.Status, r.Body)
	}
	var qty int
	var price string
	if err := db.QueryRow("SELECT quantity_total, CAST(base_price AS CHAR) FROM inventory_availability WHERE id = ?", i.avail).Scan(&qty, &price); err != nil || qty != 10 || price != "1500.00" {
		t.Errorf("existing day changed: %d %s %v", qty, price, err)
	}
	if err := db.QueryRow("SELECT quantity_total, CAST(base_price AS CHAR) FROM inventory_availability WHERE inventory_item_id = ? AND service_date = ?", i.item, day(31)).Scan(&qty, &price); err != nil || qty != 7 || price != "1200.00" {
		t.Errorf("new day = %d %s %v", qty, price, err)
	}
	// again: nothing new
	if r := open(owner, i.item, day(28), day(32), 7, "1200.00"); r.data()["created"] != float64(0) || r.data()["skipped"] != float64(5) {
		t.Errorf("reopen = %v", r.Body)
	}
	var n int
	db.QueryRow("SELECT COUNT(*) FROM audit_logs WHERE action = 'partner.availability.created' AND subject_id = ?", i.item).Scan(&n)
	if n != 2 {
		t.Errorf("open-days audit rows = %d, want 2", n)
	}

	// validation and scope
	for name, r := range map[string]resp{
		"past from":     open(owner, i.item, day(-1), day(2), 5, "100"),
		"to before":     open(owner, i.item, day(5), day(4), 5, "100"),
		"over 90 days":  open(owner, i.item, day(1), day(91), 5, "100"),
		"bad price":     open(owner, i.item, day(1), day(2), 5, "1.001"),
		"bad qty":       open(owner, i.item, day(1), day(2), -1, "100"),
		"missing price": call(t, "POST", base+"/products/"+prod+"/availability", owner.Token, map[string]any{"inventory_item_id": i.item, "from": day(1), "to": day(2), "quantity_total": 5}),
	} {
		if r.Status != 400 {
			t.Errorf("%s = %d, want 400", name, r.Status)
		}
	}
	if r := open(finance, i.item, day(1), day(2), 5, "100"); r.Status != 403 {
		t.Errorf("finance open = %d, want 403", r.Status)
	}
	other, otherOwner, _, _ := partnerWithTeam(t)
	if r := open(owner, other.item, day(1), day(2), 5, "100"); r.Status != 404 {
		t.Errorf("another partner's item = %d, want 404", r.Status)
	}
	if r := call(t, "POST", "/api/v1/partner/"+other.partner+"/products/"+prod+"/availability", otherOwner.Token,
		map[string]any{"inventory_item_id": i.item, "from": day(1), "to": day(2), "quantity_total": 5, "base_price": "100"}); r.Status != 404 {
		t.Errorf("other owner via own pid = %d, want 404", r.Status)
	}

	// pause: the catalogue and new bookings stop, resume brings them back
	item := base + "/inventory-items/" + i.item
	if r := call(t, "PATCH", item, finance.Token, map[string]any{"status": "PAUSED"}); r.Status != 403 {
		t.Errorf("finance pause = %d, want 403", r.Status)
	}
	if r := call(t, "PATCH", "/api/v1/partner/"+other.partner+"/inventory-items/"+i.item, otherOwner.Token, map[string]any{"status": "PAUSED"}); r.Status != 404 {
		t.Errorf("other owner pause = %d, want 404", r.Status)
	}
	for _, bad := range []map[string]any{{}, {"status": "RETIRED"}, {"status": "paused"}} {
		if r := call(t, "PATCH", item, owner.Token, bad); r.Status != 400 {
			t.Errorf("status %v = %d, want 400", bad, r.Status)
		}
	}
	if r := call(t, "PATCH", item, admin.Token, map[string]any{"status": "PAUSED"}); r.Status != 200 || r.data()["status"] != "PAUSED" {
		t.Fatalf("pause = %d %v", r.Status, r.Body)
	}
	customer := newUser(t)
	if r := idem(t, "POST", "/api/v1/bookings", customer.Token, "pz-"+uuid.NewString(), i.body(1, "")); r.Status != 409 {
		t.Errorf("booking a paused item = %d %v, want 409 (unavailable)", r.Status, r.Body)
	}
	if r := call(t, "PATCH", item, owner.Token, map[string]any{"status": "PAUSED"}); r.Status != 200 {
		t.Errorf("pause again = %d", r.Status)
	}
	if r := call(t, "PATCH", item, owner.Token, map[string]any{"status": "ACTIVE"}); r.Status != 200 || r.data()["status"] != "ACTIVE" {
		t.Errorf("resume = %d %v", r.Status, r.Body)
	}
	if r := idem(t, "POST", "/api/v1/bookings", customer.Token, "rs-"+uuid.NewString(), i.body(1, "")); r.Status != 201 {
		t.Errorf("booking after resume = %d %v, want 201", r.Status, r.Body)
	}
	db.QueryRow("SELECT COUNT(*) FROM audit_logs WHERE action = 'partner.inventory_item.status_changed' AND subject_id = ?", i.item).Scan(&n)
	if n != 2 {
		t.Errorf("status audit rows = %d, want 2 (a no-op is not audited)", n)
	}
	mustOK(t, "retire", "UPDATE inventory_items SET status = 'RETIRED' WHERE id = ?", i.item)
	if r := call(t, "PATCH", item, owner.Token, map[string]any{"status": "ACTIVE"}); r.Status != 409 {
		t.Errorf("resume retired = %d, want 409", r.Status)
	}
}
