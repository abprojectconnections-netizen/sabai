//go:build integration

package integration

import (
	"testing"

	"github.com/google/uuid"
)

// partnerWithTeam: a partner (via newInventory) handed to a PARTNER owner, plus an admin and a finance member.
func partnerWithTeam(t *testing.T) (i inv, owner, admin, finance user) {
	t.Helper()
	i = newInventory(t, 10, "1500.00")
	owner, admin, finance = newUser(t, "PARTNER"), newUser(t, "PARTNER_ADMIN"), newUser(t, "PARTNER_FINANCE")
	mustOK(t, "owner", "UPDATE partners SET owner_user_id = ? WHERE id = ?", owner.ID, i.partner)
	for _, m := range []struct {
		u    user
		role string
	}{{admin, "PARTNER_ADMIN"}, {finance, "PARTNER_FINANCE"}} {
		mustOK(t, "member", "INSERT INTO partner_users (id, created_at, updated_at, partner_id, user_id, partner_role) VALUES (?, UTC_TIMESTAMP(6), UTC_TIMESTAMP(6), ?, ?, ?)",
			uuid.NewString(), i.partner, m.u.ID, m.role)
	}
	return
}

func TestPartnerPortalAccessPerRole(t *testing.T) {
	i, owner, admin, finance := partnerWithTeam(t)
	base := "/api/v1/partner/" + i.partner
	want := map[string]map[string]int{
		"owner":   {"/products": 200, "/bookings": 200, "/settlements": 200},
		"admin":   {"/products": 200, "/bookings": 200, "/settlements": 403}, // PARTNER_ADMIN has no settlement.read.own
		"finance": {"/products": 403, "/bookings": 403, "/settlements": 200}, // PARTNER_FINANCE has no partner.manage.own
	}
	who := map[string]user{"owner": owner, "admin": admin, "finance": finance}
	for name, paths := range want {
		for path, status := range paths {
			if r := call(t, "GET", base+path, who[name].Token, nil); r.Status != status {
				t.Errorf("%s GET %s = %d, want %d", name, path, r.Status, status)
			}
		}
	}

	// another partner's people never see this one (404, its existence is not revealed)
	_, otherOwner, otherAdmin, otherFinance := partnerWithTeam(t)
	for name, u := range map[string]user{"other owner": otherOwner, "other admin": otherAdmin, "other finance": otherFinance} {
		for _, path := range []string{"/products", "/bookings", "/settlements"} {
			if r := call(t, "GET", base+path, u.Token, nil); r.Status != 404 && r.Status != 403 {
				t.Errorf("%s GET %s = %d, want 404/403", name, path, r.Status)
			}
		}
	}
	// a PARTNER-role user who belongs to no partner sees nothing either
	if r := call(t, "GET", base+"/products", newUser(t, "PARTNER").Token, nil); r.Status != 404 {
		t.Errorf("unrelated partner user = %d, want 404", r.Status)
	}
	// customers, staff, finance staff and admins are not partners
	for _, roles := range [][]string{nil, {"STAFF"}, {"FINANCE_MANAGER"}, {"SYSTEM_ADMIN"}, {"AUDITOR"}} {
		if r := call(t, "GET", "/api/v1/partner/me", newUser(t, roles...).Token, nil); r.Status != 403 {
			t.Errorf("%v GET /partner/me = %d, want 403", roles, r.Status)
		}
	}
	if r := call(t, "GET", "/api/v1/partner/me", "", nil); r.Status != 401 {
		t.Errorf("anonymous = %d", r.Status)
	}
}

func TestPartnerSeesOwnBookingsWithMinimalCustomerData(t *testing.T) {
	i, owner, admin, finance := partnerWithTeam(t)
	customer := newUser(t)
	bid, _ := paid(t, i, customer, 2, "")

	me := call(t, "GET", "/api/v1/partner/me", owner.Token, nil)
	parts, _ := me.data()["partners"].([]any)
	if len(parts) != 1 {
		t.Fatalf("owner memberships = %v", me.Body)
	}
	m := parts[0].(map[string]any)
	if m["partner_id"] != i.partner || m["member_role"] != "OWNER" || m["can_manage"] != true || m["can_finance"] != true {
		t.Errorf("owner membership = %v", m)
	}
	am := call(t, "GET", "/api/v1/partner/me", admin.Token, nil).data()["partners"].([]any)[0].(map[string]any)
	fm := call(t, "GET", "/api/v1/partner/me", finance.Token, nil).data()["partners"].([]any)[0].(map[string]any)
	if am["member_role"] != "PARTNER_ADMIN" || am["can_finance"] != false || fm["member_role"] != "PARTNER_FINANCE" || fm["can_manage"] != false {
		t.Errorf("member flags: admin %v finance %v", am, fm)
	}

	r := call(t, "GET", "/api/v1/partner/"+i.partner+"/bookings?limit=100", admin.Token, nil)
	items, _ := r.data()["items"].([]any)
	var row map[string]any
	for _, it := range items {
		if x := it.(map[string]any); x["id"] == bid {
			row = x
		}
	}
	if row == nil {
		t.Fatalf("paid booking %s not listed: %v", bid, r.Body)
	}
	if row["quantity"] != float64(2) || row["total_amount"] != "3000.00" || row["customer_first_name"] != "ทดสอบ" || row["service_date"] != i.date {
		t.Errorf("booking row = %v", row)
	}
	for _, k := range []string{"email", "customer_email", "phone", "user_id", "payment"} {
		if _, ok := row[k]; ok {
			t.Errorf("partner must not receive %q", k)
		}
	}

	p := call(t, "GET", "/api/v1/partner/"+i.partner+"/products", owner.Token, nil)
	prods, _ := p.data()["items"].([]any)
	if len(prods) != 1 {
		t.Fatalf("products = %v", p.Body)
	}
	if pr := prods[0].(map[string]any); pr["price_from"] != "1500.00" || pr["next_30_days_sold"] != float64(2) {
		t.Errorf("product row = %v", pr)
	}
	if r := call(t, "GET", "/api/v1/partner/"+i.partner+"/bookings?status=bad!", admin.Token, nil); r.Status != 400 {
		t.Errorf("invalid status filter = %d", r.Status)
	}
}
