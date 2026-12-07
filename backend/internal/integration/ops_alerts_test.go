//go:build integration

package integration

import (
	"context"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/travel-super-app/backend/internal/finance/booking"
)

type opsView map[string]map[string]any

func fetchOps(t *testing.T, token string) (int, opsView) {
	t.Helper()
	r := call(t, "GET", "/api/v1/admin/ops/alerts", token, nil)
	if r.Status != 200 {
		return r.Status, nil
	}
	v := opsView{}
	for _, a := range r.data()["alerts"].([]any) {
		m := a.(map[string]any)
		v[m["code"].(string)] = m
	}
	return 200, v
}

func hasItem(a map[string]any, key, want string) bool {
	for _, it := range a["items"].([]any) {
		if it.(map[string]any)[key] == want {
			return true
		}
	}
	return false
}

func TestOpsAlertsShowWhatNeedsAHumanAndOnlyToFinanceAndAuditors(t *testing.T) {
	allowAutoRefundsUpTo(t, "3000.00")
	i := newInventory(t, 10, "1000.00")
	u := newUser(t)

	// a late payment: the hold expired and was released, then the money arrived
	late := idem(t, "POST", "/api/v1/bookings", u.Token, "ops-l-"+uuid.NewString(), i.body(1, "")).data()["id"].(string)
	in := idem(t, "POST", "/api/v1/payments/intents", u.Token, "ops-li-"+uuid.NewString(), map[string]any{"booking_id": late, "method": "CARD"})
	ref := in.data()["payment_reference"].(string)
	amount := in.data()["amount"].(string)
	mustOK(t, "late window", "UPDATE bookings SET expires_at = DATE_SUB(UTC_TIMESTAMP(6), INTERVAL 1 MINUTE) WHERE id = ?", late)
	if _, err := booking.NewService(db).ExpireHolds(context.Background()); err != nil {
		t.Fatal(err)
	}
	if r := sendWebhook(t, webhookBody("ops-late-"+uuid.NewString(), "CHARGE_SUCCEEDED", ref, amount, time.Now()), ""); r.data()["result"] != "APPLIED" {
		t.Fatalf("late webhook: %v", r.Body)
	}
	latePayment := col(t, "SELECT id FROM payments WHERE provider_reference = ?", ref)

	// a booking whose hold the worker did not release (created after the ExpireHolds run above, which would release it)
	stale := idem(t, "POST", "/api/v1/bookings", u.Token, "ops-h-"+uuid.NewString(), i.body(1, "")).data()["id"].(string)
	mustOK(t, "hold expired 20 minutes ago", "UPDATE bookings SET expires_at = DATE_SUB(UTC_TIMESTAMP(6), INTERVAL 20 MINUTE) WHERE id = ?", stale)
	fresh := idem(t, "POST", "/api/v1/bookings", u.Token, "ops-f-"+uuid.NewString(), i.body(1, "")).data()["id"].(string)

	// a verified but replayed webhook (stored as REJECTED_REPLAY); a bad signature is NOT stored
	if r := sendWebhook(t, webhookBody("ops-old-"+uuid.NewString(), "CHARGE_SUCCEEDED", ref, amount, time.Now().Add(-time.Hour)), ""); r.Status != 400 {
		t.Fatalf("replay: %d", r.Status)
	}

	// PSP refunds through the Stripe sandbox: one stuck for 4 days, one failed
	e := newStripeEnv(t)
	owner := newUser(t)
	sbid, _, _ := e.paidViaStripe(newInventory(t, 5, "1000.00"), owner, 1)
	stuck := e.do("POST", "/api/v1/refunds", owner.Token, map[string]any{"booking_id": sbid, "method": "ORIGINAL_METHOD"}, nil).data()["id"].(string)
	mustOK(t, "pending for 4 days", "UPDATE refund_transactions SET created_at = DATE_SUB(UTC_TIMESTAMP(6), INTERVAL 4 DAY) WHERE refund_request_id = ?", stuck)
	owner2 := newUser(t)
	fbid, _, _ := e.paidViaStripe(newInventory(t, 5, "1000.00"), owner2, 1)
	failed := e.do("POST", "/api/v1/refunds", owner2.Token, map[string]any{"booking_id": fbid, "method": "ORIGINAL_METHOD"}, nil).data()["id"].(string)
	psp := col(t, "SELECT psp_reference FROM refund_transactions WHERE refund_request_id = ?", failed)
	if w := e.webhook(refundEventJSON(psp, "failed", "refund.failed", "100000")); w.data()["result"] != "APPLIED" {
		t.Fatalf("refund failed webhook: %v", w.Body)
	}

	// who may look
	for _, role := range []string{"", "STAFF", "BOOKING_OFFICER"} {
		var tok string
		if role == "" {
			tok = newUser(t).Token
		} else {
			tok = newUser(t, role).Token
		}
		if st, _ := fetchOps(t, tok); st != 403 {
			t.Errorf("role %q = %d, want 403", role, st)
		}
	}
	for _, role := range []string{"REFUND_OFFICER", "FINANCE_MANAGER", "AUDITOR"} {
		if st, _ := fetchOps(t, newUser(t, role).Token); st != 200 {
			t.Errorf("role %s = %d, want 200", role, st)
		}
	}

	_, v := fetchOps(t, newUser(t, "FINANCE_MANAGER").Token)
	for _, code := range []string{"LATE_PAYMENT_NOT_REFUNDED", "REFUND_STUCK_AT_PSP", "REFUND_FAILED_AWAITING_RETRY", "WEBHOOKS_REJECTED_24H", "HOLDS_NOT_RELEASED"} {
		a := v[code]
		if a == nil || a["count"].(float64) < 1 || a["action"] == "" {
			t.Fatalf("%s missing or empty: %v", code, a)
		}
	}
	if !hasItem(v["HOLDS_NOT_RELEASED"], "booking_id", stale) || hasItem(v["HOLDS_NOT_RELEASED"], "booking_id", fresh) {
		t.Error("only holds past expiry + grace are listed")
	}
	if !hasItem(v["LATE_PAYMENT_NOT_REFUNDED"], "payment_id", latePayment) {
		t.Error("late payment not listed")
	}
	if !hasItem(v["REFUND_STUCK_AT_PSP"], "refund_id", stuck) || hasItem(v["REFUND_STUCK_AT_PSP"], "refund_id", failed) {
		t.Error("stuck refund listing")
	}
	if !hasItem(v["REFUND_FAILED_AWAITING_RETRY"], "refund_id", failed) {
		t.Error("failed refund not listed")
	}
	if !hasItem(v["WEBHOOKS_REJECTED_24H"], "result", "REJECTED_REPLAY") {
		t.Error("replayed webhook not listed")
	}
	// money stays exact: decimal strings, never floats
	for _, it := range v["REFUND_STUCK_AT_PSP"]["items"].([]any) {
		if _, ok := it.(map[string]any)["amount"].(string); !ok {
			t.Fatal("amounts must be decimal strings")
		}
	}

	// once refunded in full, the late payment leaves the list
	mustOK(t, "refunded", "UPDATE payments SET refunded_amount = captured_amount WHERE id = ?", latePayment)
	_, v = fetchOps(t, newUser(t, "AUDITOR").Token)
	if hasItem(v["LATE_PAYMENT_NOT_REFUNDED"], "payment_id", latePayment) {
		t.Error("a refunded late payment must not be listed")
	}
}
