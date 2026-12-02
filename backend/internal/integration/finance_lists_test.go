//go:build integration

package integration

import (
	"fmt"
	"reflect"
	"testing"
	"time"
)

// findRow pages through a finance list until the row with id appears.
func findRow(t *testing.T, path, token, id string) map[string]any {
	t.Helper()
	for offset := 0; offset < 5000; offset += 100 {
		r := call(t, "GET", fmt.Sprintf("%s&limit=100&offset=%d", path, offset), token, nil)
		if r.Status != 200 {
			t.Fatalf("GET %s = %d %v", path, r.Status, r.Body)
		}
		items, _ := r.data()["items"].([]any)
		for _, it := range items {
			if m := it.(map[string]any); m["id"] == id {
				return m
			}
		}
		if len(items) < 100 {
			break
		}
	}
	t.Fatalf("%s not found in %s", id, path)
	return nil
}

func actionsOf(row map[string]any) []string {
	out := []string{}
	for _, a := range row["actions"].([]any) {
		out = append(out, a.(string))
	}
	return out
}

func TestFinanceListsPermissionsPerRole(t *testing.T) {
	who := map[string]user{
		"customer": newUser(t), "staff": newUser(t, "STAFF"), "booking": newUser(t, "BOOKING_OFFICER"),
		"refund": newUser(t, "REFUND_OFFICER"), "finance": newUser(t, "FINANCE_MANAGER"), "cfo": newUser(t, "CFO_CEO"),
		"admin": newUser(t, "SYSTEM_ADMIN"), "auditor": newUser(t, "AUDITOR"),
	}
	want := map[string]map[string]int{
		"/api/v1/portal/refunds":     {"customer": 403, "staff": 403, "booking": 403, "refund": 200, "finance": 200, "cfo": 200, "admin": 403, "auditor": 403},
		"/api/v1/portal/settlements": {"customer": 403, "staff": 403, "booking": 403, "refund": 403, "finance": 200, "cfo": 403, "admin": 403, "auditor": 403},
	}
	for path, m := range want {
		if r := call(t, "GET", path, "", nil); r.Status != 401 {
			t.Errorf("anonymous %s = %d", path, r.Status)
		}
		for name, status := range m {
			if r := call(t, "GET", path, who[name].Token, nil); r.Status != status {
				t.Errorf("%s GET %s = %d, want %d", name, path, r.Status, status)
			}
		}
	}
	if r := call(t, "GET", "/api/v1/portal/refunds?status=bad-status!", who["finance"].Token, nil); r.Status != 400 {
		t.Errorf("invalid status filter = %d", r.Status)
	}
}

func TestRefundQueueShowsOnlyWhatTheCallerMayDo(t *testing.T) {
	i := newInventory(t, 20, "1000.00")
	customer := newUser(t)
	bid, _ := paid(t, i, customer, 6, "") // 6,000: above an officer's 5,000, within a manager's 50,000
	r := refundReq(t, customer, bid, "ORIGINAL_METHOD")
	id := r.data()["id"].(string)
	officer, manager, cfo := newUser(t, "REFUND_OFFICER"), newUser(t, "FINANCE_MANAGER"), newUser(t, "CFO_CEO")
	const q = "/api/v1/portal/refunds?status=UNDER_REVIEW"

	row := findRow(t, q, officer.Token, id)
	if got := actionsOf(row); !reflect.DeepEqual(got, []string{"reject"}) {
		t.Errorf("officer above their limit: actions %v, want [reject]", got)
	}
	if row["requested_amount"] != "6000.00" || row["booking_id"] != bid || row["requested_by_email"] == "" {
		t.Errorf("row content: %v", row)
	}
	if got := actionsOf(findRow(t, q, manager.Token, id)); !reflect.DeepEqual(got, []string{"approve", "reject"}) {
		t.Errorf("manager: actions %v", got)
	}
	limits := map[string]any{}
	for name, u := range map[string]user{"officer": officer, "manager": manager, "cfo": cfo} {
		limits[name] = call(t, "GET", q, u.Token, nil).data()["approval_limit"]
	}
	if limits["officer"] != "5000.00" || limits["manager"] != "50000.00" || limits["cfo"] != "" {
		t.Errorf("approval limits = %v", limits)
	}

	// an officer never gets actions on their own refund, even within their limit
	self := newUser(t, "REFUND_OFFICER")
	own, _ := paid(t, i, self, 4, "")
	ownID := refundReq(t, self, own, "ORIGINAL_METHOD").data()["id"].(string)
	if got := actionsOf(findRow(t, q, self.Token, ownID)); len(got) != 0 {
		t.Errorf("own refund: actions %v, want none", got)
	}

	// the actions are what the endpoints accept
	if x := call(t, "POST", "/api/v1/portal/refunds/"+id+"/approve", officer.Token, map[string]string{"reason": "ok"}); x.Status != 403 {
		t.Errorf("officer approve beyond the limit = %d", x.Status)
	}
	if x := call(t, "POST", "/api/v1/portal/refunds/"+id+"/approve", manager.Token, map[string]string{"reason": "ok"}); x.Status != 200 {
		t.Fatalf("manager approve: %d %v", x.Status, x.Body)
	}
	if got := actionsOf(findRow(t, "/api/v1/portal/refunds?status=COMPLETED", manager.Token, id)); len(got) != 0 {
		t.Errorf("a completed refund offers %v", got)
	}
}

func TestSettlementListEnforcesSeparationOfDutiesInActions(t *testing.T) {
	i := newInventory(t, 5, "10000.00")
	b, _ := paid(t, i, newUser(t), 1, "")
	mustOK(t, "service happened 30 days ago", "UPDATE booking_items SET service_date = DATE_SUB(CURDATE(), INTERVAL 30 DAY) WHERE booking_id = ?", b)
	maker, checker, approver := newUser(t, "FINANCE_MANAGER"), newUser(t, "FINANCE_MANAGER"), newUser(t, "FINANCE_MANAGER")
	from, to := time.Now().UTC().AddDate(0, 0, -40).Format("2006-01-02"), time.Now().UTC().Format("2006-01-02")
	built := call(t, "POST", "/api/v1/portal/settlements/build", maker.Token, map[string]string{"partner_id": i.partner, "period_from": from, "period_to": to})
	if built.Status != 201 {
		t.Fatalf("build: %d %v", built.Status, built.Body)
	}
	id := built.data()["id"].(string)
	const q = "/api/v1/portal/settlements?status="

	row := findRow(t, q+"CALCULATED", maker.Token, id)
	if got := actionsOf(row); !reflect.DeepEqual(got, []string{"review"}) || row["net_amount"] != "9500.00" || row["partner_name"] == "" {
		t.Errorf("calculated batch: actions %v, row %v", got, row)
	}
	if x := call(t, "POST", "/api/v1/portal/settlements/"+id+"/review", checker.Token, nil); x.Status != 200 {
		t.Fatalf("review: %v", x.Body)
	}
	for name, u := range map[string]user{"creator": maker, "reviewer": checker} {
		if got := actionsOf(findRow(t, q+"UNDER_REVIEW", u.Token, id)); len(got) != 0 {
			t.Errorf("the %s may not approve: actions %v", name, got)
		}
	}
	if got := actionsOf(findRow(t, q+"UNDER_REVIEW", approver.Token, id)); !reflect.DeepEqual(got, []string{"approve"}) {
		t.Errorf("a third person: actions %v", got)
	}
	if x := call(t, "POST", "/api/v1/portal/settlements/"+id+"/approve", approver.Token, nil); x.Status != 200 {
		t.Fatalf("approve: %v", x.Body)
	}
	if got := actionsOf(findRow(t, q+"APPROVED", approver.Token, id)); !reflect.DeepEqual(got, []string{"payout"}) {
		t.Errorf("approved batch: actions %v", got)
	}
}
