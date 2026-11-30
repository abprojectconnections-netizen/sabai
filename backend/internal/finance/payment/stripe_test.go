package payment

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
	"time"

	"github.com/travel-super-app/backend/internal/finance/money"
)

const testWhsec = "whsec_test_secret"

type seenReq struct {
	method, path, idem, auth string
	form                     url.Values
}

// fakeStripe answers like Stripe's API for the calls the adapter makes and records what it received.
func fakeStripe(t *testing.T, handler func(r seenReq) (int, any)) (Stripe, *[]seenReq) {
	t.Helper()
	var seen []seenReq
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		b, _ := io.ReadAll(r.Body)
		form, _ := url.ParseQuery(string(b))
		user, _, _ := r.BasicAuth()
		req := seenReq{method: r.Method, path: r.URL.Path, idem: r.Header.Get("Idempotency-Key"), auth: user, form: form}
		seen = append(seen, req)
		status, body := handler(req)
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(status)
		_ = json.NewEncoder(w).Encode(body)
	}))
	t.Cleanup(srv.Close)
	return Stripe{SecretKey: "sk_test_abc", WebhookSecret: testWhsec, BaseURL: srv.URL}, &seen
}

func promptPayIntent(id string) map[string]any {
	return map[string]any{"id": id, "status": "requires_action", "next_action": map[string]any{
		"type": "promptpay_display_qr_code", "promptpay_display_qr_code": map[string]any{"data": "00020101PROMPTPAYQR", "image_url_png": "https://x/qr.png"}}}
}

func TestNewStripeFromEnvRefusesUnsafeConfigurations(t *testing.T) {
	cases := []struct {
		key, whsec, env string
		ok              bool
	}{
		{"sk_test_1", "whsec_1", "dev", true},
		{"rk_test_1", "whsec_1", "beta", true},
		{"sk_live_1", "whsec_1", "prod", true}, // still needs the four go-live approvals at safety.Check
		{"sk_live_1", "whsec_1", "dev", false},
		{"sk_live_1", "whsec_1", "beta", false},
		{"sk_test_1", "whsec_1", "prod", false},
		{"", "whsec_1", "dev", false},
		{"sk_test_1", "", "dev", false},
		{"sk_test_1", "not-a-whsec", "dev", false},
		{"pk_test_1", "whsec_1", "dev", false}, // a publishable key is not a secret key
	}
	for _, c := range cases {
		_, err := NewStripeFromEnv(c.key, c.whsec, c.env)
		if (err == nil) != c.ok {
			t.Errorf("key=%q whsec=%q env=%q: err=%v, want ok=%v", c.key, c.whsec, c.env, err, c.ok)
		}
		if err != nil && strings.Contains(err.Error(), c.key) && c.key != "" {
			t.Errorf("error must not echo the key: %v", err)
		}
	}
}

func TestCreateChargePromptPaySendsServerAmountAndReturnsQR(t *testing.T) {
	s, seen := fakeStripe(t, func(r seenReq) (int, any) { return 200, promptPayIntent("pi_123") })
	res, err := s.CreateCharge(context.Background(), ChargeRequest{Reference: "PAY-1", Amount: 149050, Currency: "THB", Method: "PROMPTPAY_QR", Email: "a@b.co"})
	if err != nil {
		t.Fatal(err)
	}
	if res.ProviderIntentID != "pi_123" || res.QRPayload != "00020101PROMPTPAYQR" {
		t.Fatalf("got %+v", res)
	}
	r := (*seen)[0]
	if r.method != "POST" || r.path != "/v1/payment_intents" || r.auth != "sk_test_abc" || r.idem != "charge:PAY-1" {
		t.Fatalf("request: %+v", r)
	}
	want := map[string]string{"amount": "149050", "currency": "thb", "metadata[payment_reference]": "PAY-1", "payment_method_types[]": "promptpay",
		"payment_method_data[type]": "promptpay", "payment_method_data[billing_details][email]": "a@b.co", "confirm": "true"}
	for k, v := range want {
		if r.form.Get(k) != v {
			t.Errorf("form %s = %q, want %q", k, r.form.Get(k), v)
		}
	}
}

func TestCreateChargeCardIsNotConfirmedServerSide(t *testing.T) {
	s, seen := fakeStripe(t, func(r seenReq) (int, any) {
		return 200, map[string]any{"id": "pi_card", "status": "requires_payment_method", "client_secret": "pi_card_secret_x"}
	})
	res, err := s.CreateCharge(context.Background(), ChargeRequest{Reference: "PAY-2", Amount: 100, Currency: "THB", Method: "CARD"})
	if err != nil || res.ProviderIntentID != "pi_card" || res.QRPayload != "" {
		t.Fatalf("res=%+v err=%v", res, err)
	}
	f := (*seen)[0].form
	if f.Get("payment_method_types[]") != "card" || f.Has("confirm") || f.Has("payment_method_data[type]") {
		t.Fatalf("card intent must not be confirmed or carry card data: %v", f)
	}
}

func TestCreateChargeErrors(t *testing.T) {
	s, _ := fakeStripe(t, func(r seenReq) (int, any) {
		return 402, map[string]any{"error": map[string]any{"type": "card_error", "code": "amount_too_small", "message": "echo sk_test_abc"}}
	})
	_, err := s.CreateCharge(context.Background(), ChargeRequest{Reference: "PAY-3", Amount: 1, Currency: "THB", Method: "PROMPTPAY_QR", Email: "a@b.co"})
	var se *StripeError
	if !errors.As(err, &se) || se.Status != 402 || se.Code != "amount_too_small" || strings.Contains(err.Error(), "sk_test") {
		t.Fatalf("err = %v", err)
	}
	if _, err := s.CreateCharge(context.Background(), ChargeRequest{Reference: "PAY-4", Amount: 1, Currency: "THB", Method: "PROMPTPAY_QR"}); err == nil {
		t.Fatal("PromptPay without e-mail must fail before calling Stripe")
	}
	if _, err := s.CreateCharge(context.Background(), ChargeRequest{Reference: "PAY-5", Amount: 1, Currency: "THB", Method: "CASH"}); !errors.Is(err, ErrBadMethod) {
		t.Fatalf("bad method: %v", err)
	}
	noQR, _ := fakeStripe(t, func(r seenReq) (int, any) { return 200, map[string]any{"id": "pi_x", "status": "requires_action"} })
	if _, err := noQR.CreateCharge(context.Background(), ChargeRequest{Reference: "PAY-6", Amount: 1, Currency: "THB", Method: "PROMPTPAY_QR", Email: "a@b.co"}); err == nil {
		t.Fatal("a PromptPay intent without QR must be an error")
	}
}

func TestQRForAndRefund(t *testing.T) {
	s, seen := fakeStripe(t, func(r seenReq) (int, any) {
		if r.path == "/v1/refunds" {
			status := "pending"
			if r.form.Get("amount") == "100" {
				status = "succeeded"
			}
			return 200, map[string]any{"id": "re_1", "status": status}
		}
		return 200, promptPayIntent("pi_9")
	})
	qr, err := s.QRFor(context.Background(), "pi_9")
	if err != nil || qr != "00020101PROMPTPAYQR" || (*seen)[0].method != "GET" || (*seen)[0].path != "/v1/payment_intents/pi_9" {
		t.Fatalf("qr=%q err=%v seen=%+v", qr, err, (*seen)[0])
	}
	ref, err := s.Refund(context.Background(), RefundRequest{PaymentReference: "PAY-9", ProviderIntentID: "pi_9", Amount: 50000, Key: "refund:r1:1"})
	if err != nil || ref.Reference != "re_1" || !ref.Pending {
		t.Fatalf("a pending Stripe refund must be reported as pending: ref=%+v err=%v", ref, err)
	}
	if done, err := s.Refund(context.Background(), RefundRequest{ProviderIntentID: "pi_9", Amount: 100, Key: "k2"}); err != nil || done.Pending {
		t.Fatalf("a succeeded refund is final: %+v %v", done, err)
	}
	r := (*seen)[1]
	if r.idem != "refund:r1:1" || r.form.Get("payment_intent") != "pi_9" || r.form.Get("amount") != "50000" {
		t.Fatalf("refund request: %+v", r)
	}
	if _, err := s.Refund(context.Background(), RefundRequest{Amount: 1, Key: "k"}); err == nil {
		t.Fatal("refund without provider intent id must fail")
	}
	failed, _ := fakeStripe(t, func(r seenReq) (int, any) { return 200, map[string]any{"id": "re_2", "status": "failed"} })
	if _, err := failed.Refund(context.Background(), RefundRequest{ProviderIntentID: "pi_1", Amount: 1, Key: "k"}); err == nil {
		t.Fatal("a failed refund must be an error")
	}
	if _, err := s.Payout(context.Background(), "acct", 1, "k"); !errors.Is(err, ErrPayoutUnsupported) {
		t.Fatalf("payout: %v", err)
	}
}

func stripeEvent(t *testing.T, typ string, amount int64, ref string) []byte {
	t.Helper()
	b, _ := json.Marshal(map[string]any{"id": "evt_1", "type": typ, "created": 1700000000, "data": map[string]any{"object": map[string]any{
		"object": "payment_intent", "id": "pi_1", "amount_received": amount, "currency": "thb", "metadata": map[string]string{"payment_reference": ref}}}})
	return b
}

func TestVerifyAndParseAcceptsOnlyFreshValidSignatures(t *testing.T) {
	now := time.Date(2026, 11, 29, 9, 0, 0, 0, time.UTC)
	s := Stripe{WebhookSecret: testWhsec, Now: func() time.Time { return now }}
	body := stripeEvent(t, "payment_intent.succeeded", 149050, "PAY-1")

	ev, err := s.VerifyAndParse(SignStripeEvent(testWhsec, body, now.Add(-time.Minute)), body)
	if err != nil {
		t.Fatal(err)
	}
	if ev.ID != "evt_1" || ev.Type != "CHARGE_SUCCEEDED" || ev.Amount != money.Amount(149050) || ev.Currency != "THB" || ev.PaymentReference != "PAY-1" {
		t.Fatalf("event = %+v", ev)
	}
	// replay protection uses the signature time, so Stripe's later retries (old `created`, fresh signature) still pass
	if !ev.Timestamp.Equal(now.Add(-time.Minute)) {
		t.Fatalf("timestamp = %v, want the signature time", ev.Timestamp)
	}

	// a second v1 (secret rotation) is accepted when one of them matches
	good := SignStripeEvent(testWhsec, body, now)
	ts := strings.Split(good, ",")[0]
	if _, err := s.VerifyAndParse(ts+",v1=deadbeef,"+strings.Split(good, ",")[1], body); err != nil {
		t.Fatalf("rotation: %v", err)
	}

	bad := map[string]string{
		"empty":         "",
		"no v1":         ts,
		"wrong secret":  SignStripeEvent("whsec_other", body, now),
		"old":           SignStripeEvent(testWhsec, body, now.Add(-6*time.Minute)),
		"future":        SignStripeEvent(testWhsec, body, now.Add(6*time.Minute)),
		"only v0":       strings.Replace(good, "v1=", "v0=", 1),
		"bad timestamp": "t=abc," + strings.Split(good, ",")[1],
	}
	for name, sig := range bad {
		if _, err := s.VerifyAndParse(sig, body); !errors.Is(err, ErrBadSignature) {
			t.Errorf("%s: err = %v, want ErrBadSignature", name, err)
		}
	}
	tampered := []byte(strings.Replace(string(body), "149050", "1", 1))
	if _, err := s.VerifyAndParse(good, tampered); !errors.Is(err, ErrBadSignature) {
		t.Errorf("tampered body: %v", err)
	}
	if _, err := (Stripe{Now: s.Now}).VerifyAndParse(good, body); !errors.Is(err, ErrBadSignature) {
		t.Error("no webhook secret configured must reject everything")
	}
}

func TestVerifyAndParseMapsEventTypes(t *testing.T) {
	now := time.Now()
	s := Stripe{WebhookSecret: testWhsec}
	for typ, want := range map[string]string{"payment_intent.payment_failed": "CHARGE_FAILED", "charge.refunded": "charge.refunded"} {
		body := stripeEvent(t, typ, 0, "PAY-2")
		ev, err := s.VerifyAndParse(SignStripeEvent(testWhsec, body, now), body)
		if err != nil || ev.Type != want || ev.Amount != 0 {
			t.Errorf("%s: ev=%+v err=%v", typ, ev, err)
		}
	}
	junk := []byte(`{"type":"x"}`)
	if _, err := s.VerifyAndParse(SignStripeEvent(testWhsec, junk, now), junk); err == nil || errors.Is(err, ErrBadSignature) {
		t.Errorf("signed but malformed body: %v", err)
	}
}

func refundEvent(t *testing.T, typ, status string, amount int64) []byte {
	t.Helper()
	b, _ := json.Marshal(map[string]any{"id": "evt_r", "type": typ, "data": map[string]any{"object": map[string]any{
		"object": "refund", "id": "re_42", "status": status, "amount": amount, "currency": "thb", "payment_intent": "pi_1",
		"metadata": map[string]string{"payment_reference": "PAY-1"}}}})
	return b
}

func TestVerifyAndParseMapsRefundEventsByStatus(t *testing.T) {
	s := Stripe{WebhookSecret: testWhsec}
	cases := []struct{ typ, status, want string }{
		{"refund.updated", "succeeded", "REFUND_SUCCEEDED"},
		{"refund.created", "succeeded", "REFUND_SUCCEEDED"},
		{"refund.updated", "pending", "REFUND_PENDING"},
		{"refund.updated", "requires_action", "REFUND_PENDING"},
		{"refund.updated", "failed", "REFUND_FAILED"},
		{"refund.updated", "canceled", "REFUND_FAILED"},
		{"refund.failed", "failed", "REFUND_FAILED"},
	}
	for _, c := range cases {
		body := refundEvent(t, c.typ, c.status, 50000)
		ev, err := s.VerifyAndParse(SignStripeEvent(testWhsec, body, time.Now()), body)
		if err != nil || ev.Type != c.want || ev.RefundReference != "re_42" || ev.Amount != 50000 || ev.PaymentReference != "PAY-1" {
			t.Errorf("%s/%s: ev=%+v err=%v, want %s", c.typ, c.status, ev, err, c.want)
		}
	}
	// a refund.* type whose object is not a refund is not trusted as one
	b, _ := json.Marshal(map[string]any{"id": "evt_x", "type": "refund.updated", "data": map[string]any{"object": map[string]any{"object": "charge", "id": "ch_1", "status": "succeeded"}}})
	if ev, _ := s.VerifyAndParse(SignStripeEvent(testWhsec, b, time.Now()), b); ev.Type != "refund.updated" || ev.RefundReference != "" {
		t.Errorf("non-refund object: %+v", ev)
	}
}
