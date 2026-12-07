//go:build integration

package integration

import (
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/travel-super-app/backend/internal/finance/payment"
	"github.com/travel-super-app/backend/internal/finance/safety"
	"github.com/travel-super-app/backend/internal/platform/httpapi"
)

// stripeEnv is the real API wired to the Stripe adapter, which talks to a fake Stripe that answers refunds as `pending`
// (as Stripe does for PromptPay) and hands out a new refund id per attempt.
type stripeEnv struct {
	t       *testing.T
	r       *gin.Engine
	mu      sync.Mutex
	refunds []url.Values
}

func newStripeEnv(t *testing.T) *stripeEnv {
	t.Helper()
	e := &stripeEnv{t: t}
	fake := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		b, _ := io.ReadAll(r.Body)
		f, _ := url.ParseQuery(string(b))
		w.Header().Set("Content-Type", "application/json")
		if r.URL.Path == "/v1/refunds" {
			e.mu.Lock()
			e.refunds = append(e.refunds, f)
			n := len(e.refunds)
			e.mu.Unlock()
			_ = json.NewEncoder(w).Encode(map[string]any{"id": "re_" + f.Get("metadata[payment_reference]") + "_" + string(rune('0'+n)), "status": "pending"})
			return
		}
		_ = json.NewEncoder(w).Encode(map[string]any{"id": "pi_" + uuid.NewString(), "status": "requires_action",
			"next_action": map[string]any{"promptpay_display_qr_code": map[string]any{"data": "QR"}}})
	}))
	t.Cleanup(fake.Close)
	e.r = gin.New()
	httpapi.RegisterRoutesWith(e.r, db, secret,
		safety.Config{PaymentProvider: "stripe", PaymentKeyMode: "test", SupplierMode: "mock", Enabled: true, Environment: "dev"},
		payment.Stripe{SecretKey: "sk_test_refunds", WebhookSecret: sandboxWhsec, BaseURL: fake.URL})
	return e
}

func (e *stripeEnv) do(method, path, token string, body any, header map[string]string) resp {
	e.t.Helper()
	var rd io.Reader
	switch b := body.(type) {
	case nil:
	case []byte:
		rd = strings.NewReader(string(b))
	default:
		raw, _ := json.Marshal(b)
		rd = strings.NewReader(string(raw))
	}
	req := httptest.NewRequest(method, path, rd)
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Idempotency-Key", "sr-"+uuid.NewString())
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	for k, v := range header {
		req.Header.Set(k, v)
	}
	w := httptest.NewRecorder()
	e.r.ServeHTTP(w, req)
	out := resp{Status: w.Code}
	_ = json.Unmarshal(w.Body.Bytes(), &out.Body)
	return out
}

func (e *stripeEnv) webhook(event []byte) resp {
	return e.do("POST", "/api/v1/webhooks/payments", "", event, map[string]string{"Stripe-Signature": payment.SignStripeEvent(sandboxWhsec, event, time.Now())})
}

// paidViaStripe books qty units and pays them through a signed payment_intent.succeeded.
func (e *stripeEnv) paidViaStripe(i inv, u user, qty int) (bookingID, ref, total string) {
	e.t.Helper()
	b := e.do("POST", "/api/v1/bookings", u.Token, i.body(qty, ""), nil)
	if b.Status != 201 {
		e.t.Fatalf("booking: %d %v", b.Status, b.Body)
	}
	bookingID = b.data()["id"].(string)
	pi := e.do("POST", "/api/v1/payments/intents", u.Token, map[string]any{"booking_id": bookingID, "method": "PROMPTPAY_QR"}, nil)
	if pi.Status != 201 {
		e.t.Fatalf("intent: %d %v", pi.Status, pi.Body)
	}
	ref, total = pi.data()["payment_reference"].(string), pi.data()["amount"].(string)
	ev := []byte(`{"id":"evt_` + uuid.NewString() + `","type":"payment_intent.succeeded","data":{"object":{"object":"payment_intent","amount_received":` +
		strings.ReplaceAll(total, ".", "") + `,"currency":"thb","metadata":{"payment_reference":"` + ref + `"}}}}`)
	if r := e.webhook(ev); r.data()["result"] != "APPLIED" {
		e.t.Fatalf("payment webhook: %v", r.Body)
	}
	return bookingID, ref, total
}

func refundEventJSON(refundID, status, typ string, satang string) []byte {
	return []byte(`{"id":"evt_` + uuid.NewString() + `","type":"` + typ + `","data":{"object":{"object":"refund","id":"` + refundID +
		`","status":"` + status + `","amount":` + satang + `,"currency":"thb"}}}`)
}

func TestStripePendingRefundIsBookedOnlyWhenTheWebhookSaysSucceeded(t *testing.T) {
	allowAutoRefundsUpTo(t, "3000.00")
	e := newStripeEnv(t)
	i := newInventory(t, 10, "1000.00")
	u := newUser(t)
	bid, ref, _ := e.paidViaStripe(i, u, 2)

	// small refund inside the free window: approved automatically and sent to Stripe, which answers "pending"
	r := e.do("POST", "/api/v1/refunds", u.Token, map[string]any{"booking_id": bid, "method": "ORIGINAL_METHOD", "reason_code": "CUSTOMER_CANCELLATION"}, nil)
	if r.Status != 201 || r.data()["status"] != "PROCESSING" {
		t.Fatalf("a pending PSP refund must be reported as PROCESSING, not COMPLETED: %d %v", r.Status, r.Body)
	}
	refundID := r.data()["id"].(string)
	pspRef := col(t, "SELECT psp_reference FROM refund_transactions WHERE refund_request_id = ?", refundID)
	if col(t, "SELECT status FROM refund_transactions WHERE refund_request_id = ?", refundID) != "PROCESSING" ||
		col(t, "SELECT psp_refund_status FROM refund_requests WHERE id = ?", refundID) != "PENDING" {
		t.Fatal("transaction must be PROCESSING and the PSP status PENDING")
	}
	// nothing counts as refunded yet: money, booking and seats are untouched
	if col(t, "SELECT refunded_amount FROM payments WHERE provider_reference = ?", ref) != "0.00" ||
		col(t, "SELECT status FROM bookings WHERE id = ?", bid) == "CANCELLED" ||
		col(t, "SELECT quantity_sold FROM inventory_availability WHERE id = ?", i.avail) != "2" {
		t.Fatal("a pending refund must not be booked")
	}
	// a second request while one is in flight is refused
	if again := e.do("POST", "/api/v1/refunds", u.Token, map[string]any{"booking_id": bid, "method": "ORIGINAL_METHOD"}, nil); again.Status != 409 {
		t.Fatalf("second refund while processing = %d %v", again.Status, again.Body)
	}

	if w := e.webhook(refundEventJSON(pspRef, "pending", "refund.updated", "200000")); w.data()["result"] != "IGNORED_DUPLICATE" {
		t.Fatalf("still pending: %v", w.Body)
	}
	if w := e.webhook(refundEventJSON(pspRef, "succeeded", "refund.updated", "100")); w.data()["result"] != "REJECTED_UNKNOWN" {
		t.Fatalf("an amount mismatch must never be booked: %v", w.Body)
	}
	if w := e.webhook(refundEventJSON("re_unknown", "succeeded", "refund.updated", "200000")); w.data()["result"] != "REJECTED_UNKNOWN" {
		t.Fatalf("unknown refund id: %v", w.Body)
	}
	if col(t, "SELECT refunded_amount FROM payments WHERE provider_reference = ?", ref) != "0.00" {
		t.Fatal("rejected events must not move money")
	}

	ok := refundEventJSON(pspRef, "succeeded", "refund.updated", "200000")
	if w := e.webhook(ok); w.data()["result"] != "APPLIED" {
		t.Fatalf("succeeded: %v", w.Body)
	}
	if col(t, "SELECT status FROM refund_requests WHERE id = ?", refundID) != "COMPLETED" ||
		col(t, "SELECT psp_refund_status FROM refund_requests WHERE id = ?", refundID) != "DONE" ||
		col(t, "SELECT status FROM refund_transactions WHERE refund_request_id = ?", refundID) != "COMPLETED" ||
		col(t, "SELECT refunded_amount FROM payments WHERE provider_reference = ?", ref) != "2000.00" ||
		col(t, "SELECT status FROM bookings WHERE id = ?", bid) != "CANCELLED" ||
		col(t, "SELECT quantity_sold FROM inventory_availability WHERE id = ?", i.avail) != "0" {
		t.Fatal("after the success webhook the refund is booked, the booking cancelled and the seats released")
	}
	// a later event for the same refund (another delivery id) changes nothing
	if w := e.webhook(refundEventJSON(pspRef, "succeeded", "refund.updated", "200000")); w.data()["result"] != "IGNORED_DUPLICATE" {
		t.Fatalf("after completion: %v", w.Body)
	}
	if col(t, "SELECT refunded_amount FROM payments WHERE provider_reference = ?", ref) != "2000.00" {
		t.Fatal("never refunded twice")
	}
}

func TestStripeFailedRefundCanBeRetriedByStaffWithANewAttempt(t *testing.T) {
	allowAutoRefundsUpTo(t, "3000.00")
	e := newStripeEnv(t)
	i := newInventory(t, 10, "1000.00")
	u := newUser(t)
	bid, ref, _ := e.paidViaStripe(i, u, 1)
	r := e.do("POST", "/api/v1/refunds", u.Token, map[string]any{"booking_id": bid, "method": "ORIGINAL_METHOD"}, nil)
	if r.Status != 201 || r.data()["status"] != "PROCESSING" {
		t.Fatalf("refund: %d %v", r.Status, r.Body)
	}
	refundID := r.data()["id"].(string)
	first := col(t, "SELECT psp_reference FROM refund_transactions WHERE refund_request_id = ? AND attempt_no = 1", refundID)

	if w := e.webhook(refundEventJSON(first, "failed", "refund.failed", "100000")); w.data()["result"] != "APPLIED" {
		t.Fatalf("failed: %v", w.Body)
	}
	if col(t, "SELECT status FROM refund_requests WHERE id = ?", refundID) != "APPROVED" ||
		col(t, "SELECT psp_refund_status FROM refund_requests WHERE id = ?", refundID) != "FAILED" ||
		col(t, "SELECT status FROM refund_transactions WHERE refund_request_id = ? AND attempt_no = 1", refundID) != "FAILED" ||
		col(t, "SELECT refunded_amount FROM payments WHERE provider_reference = ?", ref) != "0.00" {
		t.Fatal("a failed PSP refund goes back to APPROVED without moving money")
	}
	if col(t, "SELECT COUNT(*) FROM financial_audit_logs WHERE entity_id = ? AND action = 'refund.psp_failed'", refundID) != "1" {
		t.Error("the failure must be in the financial audit log for staff")
	}

	// only staff with refund.approve may pay it out again
	if x := e.do("POST", "/api/v1/portal/refunds/"+refundID+"/execute", u.Token, nil, nil); x.Status != 403 {
		t.Fatalf("customer executing = %d", x.Status)
	}
	officer := newUser(t, "REFUND_OFFICER")
	x := e.do("POST", "/api/v1/portal/refunds/"+refundID+"/execute", officer.Token, nil, nil)
	if x.Status != 200 || x.data()["status"] != "PROCESSING" {
		t.Fatalf("retry: %d %v", x.Status, x.Body)
	}
	second := col(t, "SELECT psp_reference FROM refund_transactions WHERE refund_request_id = ? AND attempt_no = 2", refundID)
	e.mu.Lock()
	keys := len(e.refunds)
	e.mu.Unlock()
	if second == first || keys != 2 {
		t.Fatalf("the retry must be a new PSP refund: first=%s second=%s calls=%d", first, second, keys)
	}
	// while the retry is in flight, executing again is refused (no second live disbursement)
	if again := e.do("POST", "/api/v1/portal/refunds/"+refundID+"/execute", officer.Token, nil, nil); again.Status != 409 {
		t.Fatalf("execute while processing = %d %v", again.Status, again.Body)
	}
	if w := e.webhook(refundEventJSON(second, "succeeded", "refund.updated", "100000")); w.data()["result"] != "APPLIED" {
		t.Fatalf("second attempt succeeded: %v", w.Body)
	}
	if col(t, "SELECT refunded_amount FROM payments WHERE provider_reference = ?", ref) != "1000.00" || col(t, "SELECT status FROM refund_requests WHERE id = ?", refundID) != "COMPLETED" {
		t.Fatal("completed by the second attempt")
	}
	// a late event about the failed first attempt changes nothing
	if w := e.webhook(refundEventJSON(first, "succeeded", "refund.updated", "100000")); w.data()["result"] != "IGNORED_DUPLICATE" {
		t.Fatalf("late event for the failed attempt: %v", w.Body)
	}
}

func TestStaffRetryIsAuditedWithThePersonAndNeverForTheirOwnBooking(t *testing.T) {
	allowAutoRefundsUpTo(t, "3000.00")
	e := newStripeEnv(t)
	// an officer who is also the customer of this booking
	insider := newUser(t, "REFUND_OFFICER")
	bid, _, _ := e.paidViaStripe(newInventory(t, 10, "1000.00"), insider, 1)
	r := e.do("POST", "/api/v1/refunds", insider.Token, map[string]any{"booking_id": bid, "method": "ORIGINAL_METHOD"}, nil)
	if r.Status != 201 {
		t.Fatalf("refund: %d %v", r.Status, r.Body)
	}
	refundID := r.data()["id"].(string)
	first := col(t, "SELECT psp_reference FROM refund_transactions WHERE refund_request_id = ?", refundID)
	if w := e.webhook(refundEventJSON(first, "failed", "refund.failed", "100000")); w.data()["result"] != "APPLIED" {
		t.Fatalf("failed: %v", w.Body)
	}
	if x := e.do("POST", "/api/v1/portal/refunds/"+refundID+"/execute", insider.Token, nil, nil); x.Status != 403 {
		t.Fatalf("an officer retrying a payout for their own booking = %d %v, want 403", x.Status, x.Body)
	}
	if col(t, "SELECT COUNT(*) FROM refund_transactions WHERE refund_request_id = ?", refundID) != "1" {
		t.Fatal("no new attempt may start")
	}

	officer := newUser(t, "REFUND_OFFICER")
	if x := e.do("POST", "/api/v1/portal/refunds/"+refundID+"/execute", officer.Token, nil, nil); x.Status != 200 {
		t.Fatalf("retry by another officer: %d %v", x.Status, x.Body)
	}
	if got := col(t, "SELECT actor_user_id FROM financial_audit_logs WHERE entity_id = ? AND action = 'refund.execute.requested'", refundID); got != officer.ID {
		t.Fatalf("the retry must be audited with the person who triggered it, got %q", got)
	}
	if col(t, "SELECT actor_type FROM financial_audit_logs WHERE entity_id = ? AND action = 'refund.execute.requested'", refundID) != "STAFF" {
		t.Fatal("actor type")
	}
}
