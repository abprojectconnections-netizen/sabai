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

const sandboxWhsec = "whsec_integration"

// The whole booking -> PromptPay -> signed webhook -> PAID path through the real API and database, with the Stripe
// adapter talking to a fake Stripe server (no network, no keys). The safety gate lets it run because the key is a test key.
func TestStripeSandboxPromptPayEndToEnd(t *testing.T) {
	var mu sync.Mutex
	var forms []url.Values
	fake := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		b, _ := io.ReadAll(r.Body)
		f, _ := url.ParseQuery(string(b))
		mu.Lock()
		forms = append(forms, f)
		mu.Unlock()
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(map[string]any{"id": "pi_it_1", "status": "requires_action", "next_action": map[string]any{
			"promptpay_display_qr_code": map[string]any{"data": "PROMPTPAY-QR-DATA"}}})
	}))
	defer fake.Close()

	stripe := payment.Stripe{SecretKey: "sk_test_integration", WebhookSecret: sandboxWhsec, BaseURL: fake.URL}
	cfg := safety.Config{PaymentProvider: "stripe", PaymentKeyMode: "test", SupplierMode: "mock", Enabled: true, Environment: "dev"}
	if !cfg.Sandbox() {
		t.Fatal("test config must be a sandbox")
	}
	r := gin.New()
	httpapi.RegisterRoutesWith(r, db, secret, cfg, stripe)
	do := func(method, path, token, idem string, body any, header map[string]string) resp {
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
		if token != "" {
			req.Header.Set("Authorization", "Bearer "+token)
		}
		if idem != "" {
			req.Header.Set("Idempotency-Key", idem)
		}
		for k, v := range header {
			req.Header.Set(k, v)
		}
		w := httptest.NewRecorder()
		r.ServeHTTP(w, req)
		out := resp{Status: w.Code}
		_ = json.Unmarshal(w.Body.Bytes(), &out.Body)
		return out
	}

	inv := newInventory(t, 3, "1490.50")
	u := newUser(t)
	bk := do("POST", "/api/v1/bookings", u.Token, "st-bk-"+uuid.NewString(), inv.body(1, ""), nil)
	if bk.Status != 201 {
		t.Fatalf("booking: %d %v", bk.Status, bk.Body)
	}
	bid := bk.data()["id"].(string)
	key := "st-pi-" + uuid.NewString()
	pi := do("POST", "/api/v1/payments/intents", u.Token, key, map[string]any{"booking_id": bid, "method": "PROMPTPAY_QR"}, nil)
	if pi.Status != 201 || pi.data()["qr_payload"] != "PROMPTPAY-QR-DATA" {
		t.Fatalf("intent: %d %v", pi.Status, pi.Body)
	}
	ref := pi.data()["payment_reference"].(string)
	amount := pi.data()["amount"].(string)
	mu.Lock()
	sent := forms[0]
	mu.Unlock()
	if sent.Get("amount") != strings.ReplaceAll(amount, ".", "") || sent.Get("currency") != "thb" || sent.Get("metadata[payment_reference]") != ref || sent.Get("payment_method_data[billing_details][email]") == "" {
		t.Fatalf("Stripe got %v for amount %s", sent, amount)
	}
	var stored, provider string
	if err := db.QueryRow("SELECT provider_intent_id, provider FROM payment_intents WHERE payment_reference = ?", ref).Scan(&stored, &provider); err != nil || stored != "pi_it_1" || provider != "stripe" {
		t.Fatalf("stored intent: %q %q %v", stored, provider, err)
	}
	// an idempotent retry returns the same intent and fetches the QR again from Stripe
	if again := do("POST", "/api/v1/payments/intents", u.Token, key, map[string]any{"booking_id": bid, "method": "PROMPTPAY_QR"}, nil); again.Status != 200 || again.data()["replayed"] != true || again.data()["qr_payload"] != "PROMPTPAY-QR-DATA" {
		t.Fatalf("replay: %d %v", again.Status, again.Body)
	}

	satang := strings.ReplaceAll(amount, ".", "")
	event := []byte(`{"id":"evt_` + uuid.NewString() + `","type":"payment_intent.succeeded","created":1600000000,"data":{"object":{"object":"payment_intent","id":"pi_it_1","amount_received":` + satang + `,"currency":"thb","metadata":{"payment_reference":"` + ref + `"}}}}`)
	good := payment.SignStripeEvent(sandboxWhsec, event, time.Now())
	for name, h := range map[string]map[string]string{
		"no signature":        nil,
		"mock header instead": {"X-Signature": good},
		"wrong secret":        {"Stripe-Signature": payment.SignStripeEvent("whsec_other", event, time.Now())},
	} {
		if res := do("POST", "/api/v1/webhooks/payments", "", "", event, h); res.Status != 401 {
			t.Fatalf("%s: %d, want 401", name, res.Status)
		}
	}
	// `created` is years old, as on a Stripe retry: the fresh signature is what counts
	if res := do("POST", "/api/v1/webhooks/payments", "", "", event, map[string]string{"Stripe-Signature": good}); res.Status != 200 || res.data()["result"] != "APPLIED" {
		t.Fatalf("webhook: %d %v", res.Status, res.Body)
	}
	if dup := do("POST", "/api/v1/webhooks/payments", "", "", event, map[string]string{"Stripe-Signature": payment.SignStripeEvent(sandboxWhsec, event, time.Now())}); dup.data()["result"] != "IGNORED_DUPLICATE" {
		t.Fatalf("duplicate delivery: %v", dup.Body)
	}
	if got := do("GET", "/api/v1/bookings/"+bid, u.Token, "", nil, nil); got.data()["status"] != "PAID" {
		t.Fatalf("booking after webhook: %v", got.Body)
	}
}

func TestStripeIsRefusedWithoutApprovalsWhenNotASandbox(t *testing.T) {
	stripe := payment.Stripe{SecretKey: "sk_live_x", WebhookSecret: sandboxWhsec, BaseURL: "http://127.0.0.1:1"}
	cfg := safety.Config{PaymentProvider: "stripe", PaymentKeyMode: "live", SupplierMode: "mock", Enabled: true, Environment: "dev"}
	r := gin.New()
	httpapi.RegisterRoutesWith(r, db, secret, cfg, stripe)
	u := newUser(t)
	inv := newInventory(t, 3, "1000.00")
	raw, _ := json.Marshal(inv.body(1, ""))
	req := httptest.NewRequest("POST", "/api/v1/bookings", strings.NewReader(string(raw)))
	req.Header.Set("Authorization", "Bearer "+u.Token)
	req.Header.Set("Idempotency-Key", "st-live-"+uuid.NewString())
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	if w.Code/100 == 2 {
		t.Fatalf("a live key without go-live approvals must be refused, got %d %s", w.Code, w.Body.String())
	}
}
