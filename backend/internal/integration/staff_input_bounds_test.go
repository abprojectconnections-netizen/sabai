//go:build integration

package integration

import (
	"strings"
	"testing"

	"github.com/google/uuid"
)

func TestTicketAssignmentOnlyToTicketHandlersAndNotWhenClosed(t *testing.T) {
	customer, staff, officer := newUser(t), newUser(t, "STAFF"), newUser(t, "BOOKING_OFFICER")
	created := call(t, "POST", "/api/v1/support/tickets", customer.Token, ticketBody("ทดสอบการมอบหมาย"))
	if created.Status != 201 {
		t.Fatalf("create: %d %v", created.Status, created.Body)
	}
	assign := "/api/v1/portal/tickets/" + created.data()["id"].(string) + "/assign"
	for name, id := range map[string]string{"a customer": customer.ID, "an unknown id": uuid.NewString(), "a long string": strings.Repeat("x", 80), "an auditor": newUser(t, "AUDITOR").ID} {
		if r := call(t, "PATCH", assign, staff.Token, map[string]string{"staff_user_id": id}); r.Status != 400 {
			t.Errorf("assign to %s = %d, want 400", name, r.Status)
		}
	}
	if col(t, "SELECT COALESCE(assigned_staff_id, '') FROM support_tickets WHERE id = ?", created.data()["id"]) != "" {
		t.Fatal("a refused assignment changed the ticket")
	}
	if r := call(t, "PATCH", assign, staff.Token, map[string]string{"staff_user_id": officer.ID}); r.Status != 200 {
		t.Fatalf("assign to a booking officer (support.manage) = %d %v", r.Status, r.Body)
	}
	mustOK(t, "close", "UPDATE support_tickets SET status = 'CLOSED' WHERE id = ?", created.data()["id"])
	if r := call(t, "PATCH", assign, staff.Token, map[string]string{"staff_user_id": staff.ID}); r.Status != 409 {
		t.Errorf("assigning a closed ticket = %d, want 409", r.Status)
	}
	if st := col(t, "SELECT status FROM support_tickets WHERE id = ?", created.data()["id"]); st != "CLOSED" {
		t.Errorf("closed ticket reopened as %s", st)
	}
}

func TestStaffTextInputsAreBounded(t *testing.T) {
	staff, admin := newUser(t, "STAFF"), newUser(t, "ADMIN")
	i := newInventory(t, 5, "1000.00")
	bid, _ := paid(t, i, newUser(t), 1, "")
	for name, body := range map[string]map[string]string{
		"reason 101":       {"booking_id": bid, "reason": strings.Repeat("ร", 101)},
		"description 5001": {"booking_id": bid, "reason": "NO_SHOW", "description": strings.Repeat("ร", 5001)},
		"blank reason":     {"booking_id": bid, "reason": "   "},
	} {
		if r := call(t, "POST", "/api/v1/portal/disputes", staff.Token, body); r.Status != 400 {
			t.Errorf("dispute %s = %d, want 400", name, r.Status)
		}
	}
	if r := call(t, "POST", "/api/v1/portal/disputes", staff.Token, map[string]string{"booking_id": bid, "reason": strings.Repeat("ร", 100)}); r.Status != 201 {
		t.Errorf("100-char reason = %d, want 201", r.Status)
	}
	target := newUser(t)
	if r := call(t, "POST", "/api/v1/admin/role-requests", admin.Token, map[string]string{"user_id": target.ID, "role": "STAFF", "reason": strings.Repeat("ร", 501)}); r.Status != 400 {
		t.Errorf("role request with a 501-char reason = %d, want 400", r.Status)
	}
}

func TestBookingReviewsAreFirstHand(t *testing.T) {
	i := newInventory(t, 5, "1000.00")
	alice, bob := newUser(t), newUser(t)
	bid, _ := paid(t, i, alice, 1, "")
	review := func(u user, id string) int {
		return call(t, "POST", "/api/v1/reviews", u.Token, map[string]any{"subject_type": "BOOKING", "subject_id": id, "rating": 1, "body": "แย่มาก"}).Status
	}
	if s := review(bob, bid); s != 404 {
		t.Errorf("reviewing someone else's booking = %d, want 404", s)
	}
	if s := review(bob, uuid.NewString()); s != 404 {
		t.Errorf("reviewing a booking that does not exist = %d, want 404", s)
	}
	unpaid := idem(t, "POST", "/api/v1/bookings", alice.Token, "rv-"+uuid.NewString(), i.body(1, ""))
	if s := review(alice, unpaid.data()["id"].(string)); s != 400 {
		t.Errorf("reviewing an unpaid booking = %d, want 400", s)
	}
	if s := review(alice, bid); s != 201 {
		t.Errorf("reviewing my paid booking = %d, want 201", s)
	}
	if n := col(t, "SELECT COUNT(*) FROM reviews WHERE subject_type = 'BOOKING' AND subject_id = ?", bid); n != "1" {
		t.Errorf("reviews on the booking = %s, want 1 (only the owner's)", n)
	}
}

func TestRegistrationInputsAreBoundedAndTrimmed(t *testing.T) {
	email := "trim-" + uuid.NewString()[:8] + "@example.com"
	for name, body := range map[string]map[string]string{
		"73-byte password":       {"email": "x" + email, "password": strings.Repeat("p", 73)},
		"25 Thai chars password": {"email": "x" + email, "password": strings.Repeat("ก", 25)},
		"101-char display name":  {"email": "x" + email, "password": "password-123", "display_name": strings.Repeat("ช", 101)},
		"255-char email":         {"email": strings.Repeat("a", 243) + "@example.com", "password": "password-123"},
	} {
		if r := call(t, "POST", "/api/v1/auth/register", "", body); r.Status != 400 {
			t.Errorf("%s = %d, want 400", name, r.Status)
		}
	}
	if n := col(t, "SELECT COUNT(*) FROM users WHERE email = ?", "x"+email); n != "0" {
		t.Fatalf("a refused registration created %s users", n)
	}
	if r := call(t, "POST", "/api/v1/auth/register", "", map[string]string{"email": "  " + email + " ", "password": strings.Repeat("ก", 24), "display_name": " ทดสอบ "}); r.Status != 201 {
		t.Fatalf("72-byte Thai password = %d %v", r.Status, r.Body)
	}
	if got := col(t, "SELECT email FROM users WHERE email = ?", email); got != email {
		t.Errorf("stored email = %q, want trimmed", got)
	}
	if r := call(t, "POST", "/api/v1/auth/login", "", map[string]string{"email": " " + email, "password": strings.Repeat("ก", 24)}); r.Status != 200 {
		t.Errorf("login with surrounding spaces = %d, want 200", r.Status)
	}
}
