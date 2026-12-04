//go:build integration

package integration

import (
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
)

func TestPartnerConfirmsOrDeclinesPaidBookings(t *testing.T) {
	i, owner, admin, finance := partnerWithTeam(t)
	customer := newUser(t)
	b1, _ := paid(t, i, customer, 1, "")
	b2, _ := paid(t, i, customer, 1, "")
	base := "/api/v1/partner/" + i.partner + "/bookings/"

	// scope: finance member 403, another partner 404 (both through this pid and their own), anonymous 401
	if r := call(t, "POST", base+b1+"/confirm", finance.Token, nil); r.Status != 403 {
		t.Errorf("finance confirm = %d, want 403", r.Status)
	}
	other, otherOwner, _, _ := partnerWithTeam(t)
	if r := call(t, "POST", base+b1+"/confirm", otherOwner.Token, nil); r.Status != 404 {
		t.Errorf("other owner confirm = %d, want 404", r.Status)
	}
	if r := call(t, "POST", "/api/v1/partner/"+other.partner+"/bookings/"+b1+"/confirm", otherOwner.Token, nil); r.Status != 404 {
		t.Errorf("other owner via own pid = %d, want 404", r.Status)
	}
	if r := call(t, "POST", base+b1+"/confirm", "", nil); r.Status != 401 {
		t.Errorf("anonymous = %d, want 401", r.Status)
	}

	// confirm: PAID -> CONFIRMED, customer notified, audited; again -> 409
	if r := call(t, "POST", base+b1+"/confirm", admin.Token, nil); r.Status != 200 || r.data()["status"] != "CONFIRMED" {
		t.Fatalf("confirm = %d %v", r.Status, r.Body)
	}
	var status string
	var n int
	db.QueryRow("SELECT status FROM bookings WHERE id = ?", b1).Scan(&status)
	if status != "CONFIRMED" {
		t.Errorf("booking status = %s", status)
	}
	db.QueryRow("SELECT COUNT(*) FROM notifications WHERE user_id = ? AND type = 'BOOKING_CONFIRMED'", customer.ID).Scan(&n)
	if n != 1 {
		t.Errorf("customer notifications = %d, want 1", n)
	}
	db.QueryRow("SELECT COUNT(*) FROM audit_logs WHERE action = 'partner.booking.confirmed' AND subject_id = ? AND actor_user_id = ?", b1, admin.ID).Scan(&n)
	if n != 1 {
		t.Errorf("confirm audit rows = %d", n)
	}
	db.QueryRow(`SELECT COUNT(*) FROM booking_status_histories WHERE booking_id = ? AND from_status = 'PAID' AND to_status = 'CONFIRMED'
		AND actor_type = 'SUPPLIER' AND actor_id = ?`, b1, admin.ID).Scan(&n)
	if n != 1 {
		t.Errorf("status history rows = %d, want 1 (SUPPLIER, PAID -> CONFIRMED)", n)
	}
	if r := call(t, "POST", base+b1+"/confirm", owner.Token, nil); r.Status != 409 {
		t.Errorf("confirm twice = %d, want 409", r.Status)
	}
	if r := call(t, "POST", base+b1+"/decline", owner.Token, map[string]any{"reason": "เรือเสีย ให้บริการไม่ได้"}); r.Status != 409 {
		t.Errorf("decline a confirmed booking = %d, want 409", r.Status)
	}

	// decline: reason required; opens a dispute for staff; the booking and money are untouched
	for _, body := range []any{nil, map[string]any{}, map[string]any{"reason": "no"}} {
		if r := call(t, "POST", base+b2+"/decline", owner.Token, body); r.Status != 400 {
			t.Errorf("decline %v = %d, want 400", body, r.Status)
		}
	}
	r := call(t, "POST", base+b2+"/decline", owner.Token, map[string]any{"reason": "เรือเสีย ให้บริการวันนั้นไม่ได้"})
	if r.Status != 201 || r.data()["dispute_id"] == nil {
		t.Fatalf("decline = %d %v", r.Status, r.Body)
	}
	var reason, opener string
	if err := db.QueryRow("SELECT reason, opened_by_user_id, status FROM disputes WHERE id = ?", r.data()["dispute_id"]).Scan(&reason, &opener, &status); err != nil ||
		reason != "PARTNER_DECLINED" || opener != owner.ID || status != "OPEN" {
		t.Errorf("dispute = %s %s %s %v", reason, opener, status, err)
	}
	var refunded string
	db.QueryRow("SELECT b.status, CAST(p.refunded_amount AS CHAR) FROM bookings b JOIN payments p ON p.booking_id = b.id WHERE b.id = ?", b2).Scan(&status, &refunded)
	if status != "PAID" || refunded != "0.00" {
		t.Errorf("declined booking = %s refunded %s, want PAID and nothing refunded", status, refunded)
	}
	if r := call(t, "POST", base+b2+"/decline", admin.Token, map[string]any{"reason": "อีกครั้ง ทดสอบซ้ำ"}); r.Status != 409 {
		t.Errorf("decline twice = %d, want 409", r.Status)
	}
	if r := call(t, "POST", base+b2+"/confirm", admin.Token, nil); r.Status != 409 {
		t.Errorf("confirm a declined booking = %d, want 409", r.Status)
	}

	// the partner's list shows the outcome
	items, _ := call(t, "GET", "/api/v1/partner/"+i.partner+"/bookings?limit=100", owner.Token, nil).data()["items"].([]any)
	seen := map[string]map[string]any{}
	for _, it := range items {
		m := it.(map[string]any)
		seen[m["id"].(string)] = m
	}
	if seen[b1]["status"] != "CONFIRMED" || seen[b1]["declined"] != false || seen[b2]["declined"] != true {
		t.Errorf("list: b1 %v b2 %v", seen[b1], seen[b2])
	}
}

func TestStaffSeesPartnerDeclinedQueue(t *testing.T) {
	i, owner, _, _ := partnerWithTeam(t)
	customer := newUser(t)
	bid, _ := paid(t, i, customer, 2, "")
	if r := call(t, "POST", "/api/v1/partner/"+i.partner+"/bookings/"+bid+"/decline", owner.Token, map[string]any{"reason": "เรือเสีย ให้บริการไม่ได้"}); r.Status != 201 {
		t.Fatalf("decline = %d %v", r.Status, r.Body)
	}
	staff := newUser(t, "STAFF")
	r := call(t, "GET", "/api/v1/portal/disputes?reason=partner_declined&status=OPEN&limit=100", staff.Token, nil)
	items, _ := r.data()["items"].([]any)
	var row map[string]any
	for _, it := range items {
		m := it.(map[string]any)
		if m["reason"] != "PARTNER_DECLINED" {
			t.Errorf("reason filter let through %v", m["reason"])
		}
		if m["booking_id"] == bid {
			row = m
		}
	}
	if row == nil {
		t.Fatalf("declined booking not in the staff queue: %v", r.Body)
	}
	if row["booking_status"] != "PAID" || row["booking_total"] != "3000.00" || row["currency"] != "THB" || row["partner_name"] != "ร้านทดสอบ" ||
		row["description"] != "เรือเสีย ให้บริการไม่ได้" {
		t.Errorf("queue row = %v", row)
	}
	if r := call(t, "GET", "/api/v1/portal/disputes?reason=bad!", staff.Token, nil); r.Status != 400 {
		t.Errorf("invalid reason filter = %d, want 400", r.Status)
	}
}

func TestPartnerSeesHowManyBookingsWaitForConfirmation(t *testing.T) {
	i, owner, admin, finance := partnerWithTeam(t)
	customer := newUser(t)
	toConfirm := func(u user) any {
		parts, _ := call(t, "GET", "/api/v1/partner/me", u.Token, nil).data()["partners"].([]any)
		if len(parts) != 1 {
			t.Fatalf("memberships = %v", parts)
		}
		return parts[0].(map[string]any)["bookings_to_confirm"]
	}
	if n := toConfirm(owner); n != float64(0) {
		t.Errorf("no bookings yet: %v", n)
	}
	b1, _ := paid(t, i, customer, 1, "")
	b2, _ := paid(t, i, customer, 1, "")
	paid(t, i, customer, 1, "")
	if n := toConfirm(admin); n != float64(3) {
		t.Errorf("three paid: %v", n)
	}
	if n := toConfirm(finance); n != float64(0) {
		t.Errorf("finance cannot act on bookings, count = %v", n)
	}
	base := "/api/v1/partner/" + i.partner + "/bookings"
	if r := call(t, "POST", base+"/"+b1+"/confirm", owner.Token, nil); r.Status != 200 {
		t.Fatalf("confirm = %d", r.Status)
	}
	if r := call(t, "POST", base+"/"+b2+"/decline", owner.Token, map[string]any{"reason": "ไม่มีเรือว่างวันนั้น"}); r.Status != 201 {
		t.Fatalf("decline = %d", r.Status)
	}
	if n := toConfirm(owner); n != float64(1) {
		t.Errorf("after confirming one and declining one: %v, want 1", n)
	}
	items, _ := call(t, "GET", base+"?to_confirm=true", owner.Token, nil).data()["items"].([]any)
	if len(items) != 1 {
		t.Fatalf("to_confirm list = %v", items)
	}
	if id := items[0].(map[string]any)["id"]; id == b1 || id == b2 {
		t.Errorf("to_confirm listed %v", id)
	}
	if all, _ := call(t, "GET", base+"?to_confirm=false", owner.Token, nil).data()["items"].([]any); len(all) != 3 {
		t.Errorf("to_confirm=false = %d rows, want all 3", len(all))
	}
	if r := call(t, "GET", base+"?to_confirm=yes", owner.Token, nil); r.Status != 400 {
		t.Errorf("to_confirm=yes = %d, want 400", r.Status)
	}
}

func TestPartnerPeopleAreToldAboutANewPaidBookingOnce(t *testing.T) {
	i, owner, admin, finance := partnerWithTeam(t)
	customer := newUser(t)
	count := func(u user) int {
		var n int
		if err := db.QueryRow("SELECT COUNT(*) FROM notifications WHERE user_id = ? AND type = 'PARTNER_NEW_BOOKING'", u.ID).Scan(&n); err != nil {
			t.Fatal(err)
		}
		return n
	}
	b := idem(t, "POST", "/api/v1/bookings", customer.Token, "nb-"+uuid.NewString(), i.body(1, ""))
	if b.Status != 201 {
		t.Fatalf("booking: %d %v", b.Status, b.Body)
	}
	in := idem(t, "POST", "/api/v1/payments/intents", customer.Token, "ni-"+uuid.NewString(), map[string]any{"booking_id": b.data()["id"], "method": "PROMPTPAY_QR"})
	if in.Status != 201 {
		t.Fatalf("intent: %d %v", in.Status, in.Body)
	}
	if count(owner)+count(admin) != 0 {
		t.Fatal("notified before payment")
	}
	body := webhookBody("nev-"+uuid.NewString(), "CHARGE_SUCCEEDED", in.data()["payment_reference"].(string), in.data()["amount"].(string), time.Now())
	if r := sendWebhook(t, body, ""); r.data()["result"] != "APPLIED" {
		t.Fatalf("webhook: %v", r.Body)
	}
	if count(owner) != 1 || count(admin) != 1 || count(finance) != 0 || count(customer) != 0 {
		t.Errorf("notifications owner %d admin %d finance %d customer %d, want 1/1/0/0", count(owner), count(admin), count(finance), count(customer))
	}
	var text string
	db.QueryRow("SELECT body FROM notifications WHERE user_id = ? AND type = 'PARTNER_NEW_BOOKING'", owner.ID).Scan(&text)
	if !strings.Contains(text, b.data()["booking_code"].(string)) || strings.Contains(text, customer.Email) {
		t.Errorf("notification body = %q", text)
	}
	// the provider retries the same event: nothing new
	sendWebhook(t, body, "")
	if count(owner) != 1 || count(admin) != 1 {
		t.Errorf("after a duplicate event: owner %d admin %d, want 1/1", count(owner), count(admin))
	}
}
