//go:build integration

package integration

import (
	"testing"

	"github.com/google/uuid"
)

// Design 0005 with the defaults A-G.
func TestFullRefundWhenThePartnerCannotServe(t *testing.T) {
	i, owner, _, _ := partnerWithTeam(t)
	customer := newUser(t)
	bid, _ := paid(t, i, customer, 2, "") // 3,000.00
	// inside the 48h no-refund window: a customer's own request would be due nothing (TestRefundAfterTheFreeWindowDueNothing)
	mustOK(t, "service is tomorrow", "UPDATE booking_items SET service_date = DATE_ADD(CURDATE(), INTERVAL 1 DAY) WHERE booking_id = ?", bid)
	d := call(t, "POST", "/api/v1/partner/"+i.partner+"/bookings/"+bid+"/decline", owner.Token, map[string]any{"reason": "เรือเสีย ออกทริปไม่ได้"})
	if d.Status != 201 {
		t.Fatalf("decline: %d %v", d.Status, d.Body)
	}
	disputeID := d.data()["dispute_id"].(string)
	open := "/api/v1/portal/disputes/" + disputeID + "/refund"
	staff, officer, manager := newUser(t, "STAFF"), newUser(t, "BOOKING_OFFICER"), newUser(t, "REFUND_OFFICER")

	// B: who may open it
	for name, u := range map[string]user{"the customer": customer, "the partner owner": owner, "a refund officer": manager, "an auditor": newUser(t, "AUDITOR")} {
		if r := idem(t, "POST", open, u.Token, "pd-"+uuid.NewString(), nil); r.Status != 403 {
			t.Errorf("%s opening it = %d, want 403", name, r.Status)
		}
	}
	if r := idem(t, "POST", open, staff.Token, "", nil); r.Status != 400 {
		t.Errorf("no Idempotency-Key = %d, want 400", r.Status)
	}

	// A + C + D: full amount whatever the terms, waiting for a person, original method
	key := "pd-" + uuid.NewString()
	r := idem(t, "POST", open, staff.Token, key, nil)
	if r.Status != 201 || r.data()["status"] != "UNDER_REVIEW" || r.data()["calculated_amount"] != "3000.00" || r.data()["method"] != "ORIGINAL_METHOD" {
		t.Fatalf("open refund = %d %v", r.Status, r.Body)
	}
	refundID := r.data()["id"].(string)
	if again := idem(t, "POST", open, staff.Token, key, nil); again.data()["id"] != refundID {
		t.Errorf("same key returned another refund: %v", again.Body)
	}
	if n := col(t, "SELECT COUNT(*) FROM refund_requests WHERE booking_id = ?", bid); n != "1" {
		t.Errorf("refund rows = %s, want 1", n)
	}
	row := func(q string) string { return col(t, q, refundID) }
	if row("SELECT CONCAT(reason_code, '|', auto_eligible, '|', dispute_id, '|', requested_by) FROM refund_requests WHERE id = ?") != "PARTNER_UNABLE_TO_SERVE|0|"+disputeID+"|"+staff.ID {
		t.Errorf("refund row = %s", row("SELECT CONCAT(reason_code, '|', auto_eligible, '|', dispute_id, '|', requested_by) FROM refund_requests WHERE id = ?"))
	}
	if st := col(t, "SELECT status FROM disputes WHERE id = ?", disputeID); st != "IN_REVIEW" {
		t.Errorf("dispute = %s, want IN_REVIEW", st)
	}
	if got := disputeRefundStatus(t, staff, disputeID); got != "UNDER_REVIEW" {
		t.Errorf("queue refund_status = %q, want UNDER_REVIEW", got)
	}
	// a second one while this is open
	if r := idem(t, "POST", open, officer.Token, "pd-"+uuid.NewString(), nil); r.Status != 409 {
		t.Errorf("second refund while one is open = %d, want 409", r.Status)
	}
	// F: nothing told to the customer yet
	if n := col(t, "SELECT COUNT(*) FROM notifications WHERE user_id = ? AND type = 'REFUND_PARTNER_DECLINED'", customer.ID); n != "0" {
		t.Errorf("customer told before the refund: %s", n)
	}

	// the opener cannot approve, even with an approver role
	both := newUser(t, "STAFF", "REFUND_OFFICER")
	r2 := idem(t, "POST", "/api/v1/portal/disputes/"+disputeID+"/refund", both.Token, "pd-"+uuid.NewString(), nil)
	if r2.Status != 409 {
		t.Errorf("open refund exists, want 409, got %d", r2.Status)
	}
	if x := call(t, "POST", "/api/v1/portal/refunds/"+refundID+"/approve", staff.Token, map[string]string{"reason": "ok"}); x.Status != 403 {
		t.Errorf("opener (no refund.approve) approving = %d, want 403", x.Status)
	}

	// G: a rejection keeps the dispute open; staff may open again
	if x := call(t, "POST", "/api/v1/portal/refunds/"+refundID+"/reject", manager.Token, map[string]string{"reason": "ขอหลักฐานจากร้านก่อน"}); x.Status != 200 || x.data()["status"] != "REJECTED" {
		t.Fatalf("reject = %d %v", x.Status, x.Body)
	}
	if st := col(t, "SELECT status FROM disputes WHERE id = ?", disputeID); st != "IN_REVIEW" {
		t.Errorf("dispute after rejection = %s, want still open (IN_REVIEW)", st)
	}
	if got := disputeRefundStatus(t, staff, disputeID); got != "REJECTED" {
		t.Errorf("queue refund_status after rejection = %q, want REJECTED", got)
	}
	r = idem(t, "POST", open, both.Token, "pd-"+uuid.NewString(), nil)
	if r.Status != 201 {
		t.Fatalf("reopen after rejection = %d %v", r.Status, r.Body)
	}
	second := r.data()["id"].(string)
	if x := call(t, "POST", "/api/v1/portal/refunds/"+second+"/approve", both.Token, map[string]string{"reason": "ok"}); x.Status != 403 {
		t.Errorf("the person who opened it approving = %d, want 403 (separation of duties)", x.Status)
	}

	// approve -> paid back, booking cancelled, dispute resolved, customer told (F)
	if x := call(t, "POST", "/api/v1/portal/refunds/"+second+"/approve", manager.Token, map[string]string{"reason": "ร้านยืนยันว่าให้บริการไม่ได้"}); x.Status != 200 || x.data()["status"] != "COMPLETED" {
		t.Fatalf("approve = %d %v", x.Status, x.Body)
	}
	if got := col(t, "SELECT CONCAT(b.status, '|', CAST(p.refunded_amount AS CHAR)) FROM bookings b JOIN payments p ON p.booking_id = b.id WHERE b.id = ?", bid); got != "CANCELLED|3000.00" {
		t.Errorf("booking/payment = %s, want CANCELLED|3000.00", got)
	}
	if got := col(t, "SELECT status FROM disputes WHERE id = ?", disputeID); got != "RESOLVED" {
		t.Errorf("dispute = %s, want RESOLVED", got)
	}
	if n := col(t, "SELECT COUNT(*) FROM notifications WHERE user_id = ? AND type = 'REFUND_PARTNER_DECLINED'", customer.ID); n != "1" {
		t.Errorf("customer notifications = %s, want 1", n)
	}
	// the seats released by the refund are not put back on sale for that day (follow-up to 0005)
	if got := col(t, "SELECT CONCAT(quantity_total, '|', quantity_sold) FROM inventory_availability WHERE id = ?", i.avail); got != "0|0" {
		t.Errorf("day after the partner-decline refund = %s, want 0|0 (closed)", got)
	}
	if n := col(t, "SELECT COUNT(*) FROM financial_audit_logs WHERE action = 'availability.closed_after_partner_decline' AND entity_id = ?", disputeID); n != "1" {
		t.Errorf("close-day audit rows = %s, want 1", n)
	}
	// the partner can reopen it
	if x := call(t, "PATCH", "/api/v1/partner/"+i.partner+"/availability/"+i.avail, owner.Token, map[string]any{"quantity_total": 6}); x.Status != 200 {
		t.Errorf("partner reopening the day = %d %v", x.Status, x.Body)
	}
	// after completion nothing more can be opened from this dispute
	if r := idem(t, "POST", open, staff.Token, "pd-"+uuid.NewString(), nil); r.Status != 409 {
		t.Errorf("refund from a resolved dispute = %d, want 409", r.Status)
	}
}

func TestPartnerDeclineRefundOnlyFromPartnerDeclinedDisputes(t *testing.T) {
	i := newInventory(t, 5, "1000.00")
	bid, _ := paid(t, i, newUser(t), 1, "")
	staff := newUser(t, "STAFF")
	d := call(t, "POST", "/api/v1/portal/disputes", staff.Token, map[string]string{"booking_id": bid, "reason": "NO_SHOW"})
	if d.Status != 201 {
		t.Fatalf("dispute: %d %v", d.Status, d.Body)
	}
	if r := idem(t, "POST", "/api/v1/portal/disputes/"+d.data()["id"].(string)+"/refund", staff.Token, "pd-"+uuid.NewString(), nil); r.Status != 409 {
		t.Errorf("refund from a NO_SHOW dispute = %d, want 409", r.Status)
	}
	if r := idem(t, "POST", "/api/v1/portal/disputes/"+uuid.NewString()+"/refund", staff.Token, "pd-"+uuid.NewString(), nil); r.Status != 404 {
		t.Errorf("unknown dispute = %d, want 404", r.Status)
	}
}

func disputeRefundStatus(t *testing.T, staff user, disputeID string) any {
	t.Helper()
	items, _ := call(t, "GET", "/api/v1/portal/disputes?reason=PARTNER_DECLINED&limit=100", staff.Token, nil).data()["items"].([]any)
	for _, it := range items {
		if m := it.(map[string]any); m["id"] == disputeID {
			return m["refund_status"]
		}
	}
	t.Fatalf("dispute %s not in the queue", disputeID)
	return nil
}
