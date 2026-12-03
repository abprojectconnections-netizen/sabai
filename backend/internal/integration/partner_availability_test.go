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
