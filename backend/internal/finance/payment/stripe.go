package payment

import (
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"

	"github.com/travel-super-app/backend/internal/finance/money"
	"github.com/travel-super-app/backend/internal/finance/safety"
)

// Stripe is the PSP adapter for Stripe's REST API (form-encoded requests, JSON responses).
//
// SANDBOX ONLY for now: safety.Check lets it run without go-live approvals only with a TEST key (sk_test_/rk_test_) outside
// APP_ENV=prod, where Stripe moves no real money. A live key needs all four approvals (design 0004 rows 14-15), and
// NewStripeFromEnv refuses a live key outside prod and a test key in prod at start-up.
//
// Amounts: money.Amount is already in satang, which is Stripe's unit for THB, so amounts are passed through unchanged.
type Stripe struct {
	SecretKey     string
	WebhookSecret string
	BaseURL       string // default https://api.stripe.com
	HTTP          *http.Client
	// Now is used for the webhook timestamp tolerance; default time.Now.
	Now func() time.Time
}

// StripeTolerance is the accepted age of a Stripe-Signature timestamp (Stripe's own libraries default to 5 minutes).
const StripeTolerance = 5 * time.Minute

// ErrPayoutUnsupported: partner payouts through Stripe need Stripe Connect, which is not part of this adapter.
var ErrPayoutUnsupported = errors.New("stripe adapter: partner payouts are not supported (needs Stripe Connect)")

// KeyMode reports "test", "live" or "" (unknown) from a Stripe secret or restricted key.
func KeyMode(key string) string {
	switch {
	case strings.HasPrefix(key, "sk_test_"), strings.HasPrefix(key, "rk_test_"):
		return "test"
	case strings.HasPrefix(key, "sk_live_"), strings.HasPrefix(key, "rk_live_"):
		return "live"
	}
	return ""
}

// NewStripeFromEnv validates the configuration for environment env ("dev" | "beta" | "prod").
// It never logs or returns the key itself.
func NewStripeFromEnv(secretKey, webhookSecret, env string) (Stripe, error) {
	if secretKey == "" || webhookSecret == "" {
		return Stripe{}, errors.New("PAYMENT_PROVIDER=stripe needs STRIPE_SECRET_KEY and STRIPE_WEBHOOK_SECRET")
	}
	if !strings.HasPrefix(webhookSecret, "whsec_") {
		return Stripe{}, errors.New("STRIPE_WEBHOOK_SECRET must be a webhook signing secret (whsec_...)")
	}
	switch mode := safety.StripeKeyMode(secretKey); {
	case mode == "":
		return Stripe{}, errors.New("STRIPE_SECRET_KEY is not a Stripe secret or restricted key")
	case mode == "live" && env != "prod":
		return Stripe{}, errors.New("a live Stripe key is refused outside APP_ENV=prod")
	case mode == "test" && env == "prod":
		return Stripe{}, errors.New("a Stripe test key is refused in APP_ENV=prod")
	}
	return Stripe{SecretKey: secretKey, WebhookSecret: webhookSecret}, nil
}

func (Stripe) Code() string { return "stripe" }

// SignatureHeader is where Stripe puts the webhook signature.
func (Stripe) SignatureHeader() string { return "Stripe-Signature" }

func (s Stripe) base() string {
	if s.BaseURL != "" {
		return strings.TrimRight(s.BaseURL, "/")
	}
	return "https://api.stripe.com"
}

func (s Stripe) client() *http.Client {
	if s.HTTP != nil {
		return s.HTTP
	}
	return &http.Client{Timeout: 20 * time.Second}
}

// StripeError carries Stripe's error type/code without the raw response (which may echo request data).
type StripeError struct {
	Status int
	Type   string
	Code   string
}

func (e *StripeError) Error() string {
	return fmt.Sprintf("stripe: HTTP %d (%s %s)", e.Status, e.Type, e.Code)
}

type stripeIntent struct {
	ID           string `json:"id"`
	Status       string `json:"status"`
	ClientSecret string `json:"client_secret"`
	NextAction   *struct {
		PromptPay *struct {
			Data        string `json:"data"`
			ImageURLPNG string `json:"image_url_png"`
		} `json:"promptpay_display_qr_code"`
	} `json:"next_action"`
}

func (in stripeIntent) qr() string {
	if in.NextAction != nil && in.NextAction.PromptPay != nil {
		return in.NextAction.PromptPay.Data
	}
	return ""
}

// call sends one request. idemKey, when set, becomes Stripe's Idempotency-Key so a retried call never charges or refunds twice.
func (s Stripe) call(ctx context.Context, method, path string, form url.Values, idemKey string, out any) error {
	var body io.Reader
	if form != nil {
		body = strings.NewReader(form.Encode())
	}
	req, err := http.NewRequestWithContext(ctx, method, s.base()+path, body)
	if err != nil {
		return err
	}
	req.SetBasicAuth(s.SecretKey, "")
	if form != nil {
		req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	}
	if idemKey != "" {
		req.Header.Set("Idempotency-Key", idemKey)
	}
	res, err := s.client().Do(req)
	if err != nil {
		return err
	}
	defer res.Body.Close()
	raw, err := io.ReadAll(io.LimitReader(res.Body, 1<<20))
	if err != nil {
		return err
	}
	if res.StatusCode/100 != 2 {
		var e struct {
			Error struct{ Type, Code string } `json:"error"`
		}
		_ = json.Unmarshal(raw, &e)
		return &StripeError{Status: res.StatusCode, Type: e.Error.Type, Code: e.Error.Code}
	}
	return json.Unmarshal(raw, out)
}

// CreateCharge creates a PaymentIntent for exactly the server-computed amount, tagged with our payment reference.
// PROMPTPAY_QR is confirmed at once (PromptPay needs the payer's e-mail) and returns the QR data string;
// CARD is left unconfirmed: card details must be collected by Stripe's own client SDK, never by this server.
func (s Stripe) CreateCharge(ctx context.Context, r ChargeRequest) (ChargeResponse, error) {
	f := url.Values{}
	f.Set("amount", strconv.FormatInt(int64(r.Amount), 10))
	f.Set("currency", strings.ToLower(r.Currency))
	f.Set("metadata[payment_reference]", r.Reference)
	switch r.Method {
	case "PROMPTPAY_QR":
		if r.Email == "" {
			return ChargeResponse{}, errors.New("stripe: PromptPay needs the payer's e-mail")
		}
		f.Set("payment_method_types[]", "promptpay")
		f.Set("payment_method_data[type]", "promptpay")
		f.Set("payment_method_data[billing_details][email]", r.Email)
		f.Set("confirm", "true")
	case "CARD":
		f.Set("payment_method_types[]", "card")
	default:
		return ChargeResponse{}, ErrBadMethod
	}
	var in stripeIntent
	if err := s.call(ctx, http.MethodPost, "/v1/payment_intents", f, "charge:"+r.Reference, &in); err != nil {
		return ChargeResponse{}, err
	}
	if in.ID == "" {
		return ChargeResponse{}, errors.New("stripe: payment intent without id")
	}
	if r.Method == "PROMPTPAY_QR" && in.qr() == "" {
		return ChargeResponse{}, errors.New("stripe: PromptPay intent has no QR code")
	}
	return ChargeResponse{ProviderIntentID: in.ID, QRPayload: in.qr()}, nil
}

// QRFor reads the PromptPay QR of an existing intent again (used when a client retries CreateIntent with the same key).
func (s Stripe) QRFor(ctx context.Context, providerIntentID string) (string, error) {
	var in stripeIntent
	if err := s.call(ctx, http.MethodGet, "/v1/payment_intents/"+url.PathEscape(providerIntentID), nil, "", &in); err != nil {
		return "", err
	}
	return in.qr(), nil
}

// Refund refunds `amount` of the PaymentIntent. The key is sent as Stripe's Idempotency-Key, so a retry of the same
// refund attempt is answered with the first result instead of refunding twice.
//
// Stripe refunds some methods asynchronously (PromptPay: the customer may be asked for a bank account), so anything but
// "succeeded" is returned as Pending and settled later by the refund.updated / refund.failed webhook.
func (s Stripe) Refund(ctx context.Context, r RefundRequest) (RefundResult, error) {
	if r.ProviderIntentID == "" {
		return RefundResult{}, errors.New("stripe: refund needs the provider intent id")
	}
	f := url.Values{}
	f.Set("payment_intent", r.ProviderIntentID)
	f.Set("amount", strconv.FormatInt(int64(r.Amount), 10))
	f.Set("metadata[payment_reference]", r.PaymentReference)
	var out struct {
		ID     string `json:"id"`
		Status string `json:"status"`
	}
	if err := s.call(ctx, http.MethodPost, "/v1/refunds", f, r.Key, &out); err != nil {
		return RefundResult{}, err
	}
	if out.ID == "" || out.Status == "failed" || out.Status == "canceled" {
		return RefundResult{}, fmt.Errorf("stripe: refund not accepted (status %q)", out.Status)
	}
	return RefundResult{Reference: out.ID, Pending: out.Status != "succeeded"}, nil
}

func (Stripe) Payout(context.Context, string, money.Amount, string) (string, error) {
	return "", ErrPayoutUnsupported
}

// VerifyAndParse checks Stripe-Signature ("t=<unix>,v1=<hex>[,v1=...]"): HMAC-SHA256 over "<t>.<raw body>" with the
// endpoint's whsec_ secret, compared in constant time, timestamp within StripeTolerance. Only then is the body parsed.
// payment_intent.succeeded -> CHARGE_SUCCEEDED (amount_received), payment_intent.payment_failed -> CHARGE_FAILED,
// refund.created/updated/failed -> REFUND_SUCCEEDED | REFUND_FAILED | REFUND_PENDING by the refund's status (amount, id);
// any other event type is returned as-is, and the service rejects it as unknown.
func (s Stripe) VerifyAndParse(signature string, body []byte) (Event, error) {
	if s.WebhookSecret == "" || signature == "" {
		return Event{}, ErrBadSignature
	}
	var ts string
	var sigs []string
	for _, part := range strings.Split(signature, ",") {
		k, v, ok := strings.Cut(strings.TrimSpace(part), "=")
		if !ok {
			continue
		}
		switch k {
		case "t":
			ts = v
		case "v1":
			sigs = append(sigs, v)
		}
	}
	t, err := strconv.ParseInt(ts, 10, 64)
	if err != nil || len(sigs) == 0 {
		return Event{}, ErrBadSignature
	}
	mac := hmac.New(sha256.New, []byte(s.WebhookSecret))
	mac.Write([]byte(ts + "."))
	mac.Write(body)
	want := hex.EncodeToString(mac.Sum(nil))
	valid := false
	for _, sig := range sigs {
		if hmac.Equal([]byte(sig), []byte(want)) {
			valid = true
		}
	}
	if !valid {
		return Event{}, ErrBadSignature
	}
	now := time.Now
	if s.Now != nil {
		now = s.Now
	}
	signedAt := time.Unix(t, 0).UTC()
	if d := now().Sub(signedAt); d > StripeTolerance || d < -StripeTolerance {
		return Event{}, ErrBadSignature // a valid but old signature is a replay
	}

	var e struct {
		ID   string `json:"id"`
		Type string `json:"type"`
		Data struct {
			Object struct {
				Object         string            `json:"object"`
				ID             string            `json:"id"`
				Status         string            `json:"status"`
				Amount         int64             `json:"amount"`
				AmountReceived int64             `json:"amount_received"`
				Currency       string            `json:"currency"`
				Metadata       map[string]string `json:"metadata"`
			} `json:"object"`
		} `json:"data"`
	}
	if err := json.Unmarshal(body, &e); err != nil || e.ID == "" || e.Type == "" {
		return Event{}, errors.New("malformed webhook body")
	}
	obj := e.Data.Object
	// Timestamp is the SIGNATURE time, not event.created: Stripe re-delivers a failed webhook hours later with a fresh
	// signature but the original `created`, and that retry must pass the service's replay window. Duplicates are
	// still harmless (unique provider + event id).
	ev := Event{ID: e.ID, Type: e.Type, PaymentReference: obj.Metadata["payment_reference"], Currency: strings.ToUpper(obj.Currency),
		Timestamp: signedAt}
	switch e.Type {
	case "payment_intent.succeeded":
		ev.Type, ev.Amount = "CHARGE_SUCCEEDED", money.Amount(obj.AmountReceived)
	case "payment_intent.payment_failed":
		ev.Type = "CHARGE_FAILED"
	case "refund.created", "refund.updated", "refund.failed":
		if obj.Object != "refund" {
			break
		}
		ev.RefundReference, ev.Amount = obj.ID, money.Amount(obj.Amount)
		switch {
		case e.Type == "refund.failed" || obj.Status == "failed" || obj.Status == "canceled":
			ev.Type = "REFUND_FAILED"
		case obj.Status == "succeeded":
			ev.Type = "REFUND_SUCCEEDED"
		default:
			ev.Type = "REFUND_PENDING"
		}
	}
	return ev, nil
}

// SignStripeEvent builds a Stripe-Signature header for body at time t. Test helper only: it is how the webhook path is
// exercised without Stripe, exactly as Stripe's CLI signs events.
func SignStripeEvent(secret string, body []byte, t time.Time) string {
	ts := strconv.FormatInt(t.Unix(), 10)
	mac := hmac.New(sha256.New, []byte(secret))
	mac.Write([]byte(ts + "."))
	mac.Write(body)
	return "t=" + ts + ",v1=" + hex.EncodeToString(mac.Sum(nil))
}
