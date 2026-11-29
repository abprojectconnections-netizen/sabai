package payment

import (
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"time"

	"github.com/travel-super-app/backend/internal/finance/money"
)

// Event is a provider notification after signature verification. The provider is never trusted for the amount:
// the service compares it with what the database says was charged.
type Event struct {
	ID               string
	Type             string // CHARGE_SUCCEEDED | CHARGE_FAILED | REFUND_SUCCEEDED | REFUND_FAILED | REFUND_PENDING
	PaymentReference string
	RefundReference  string // REFUND_*: the PSP's refund id (refund_transactions.psp_reference)
	Amount           money.Amount
	Currency         string
	Timestamp        time.Time
}

type ChargeRequest struct {
	Reference string
	Amount    money.Amount
	Currency  string
	Method    string
	Email     string // payer e-mail; some methods (Stripe PromptPay) require it
}

// RefundRequest: PaymentReference is ours (PAY-...); ProviderIntentID is the PSP's id for the same charge
// (payment_intents.provider_intent_id). Key makes a retry safe: the same key must never refund twice.
type RefundRequest struct {
	PaymentReference string
	ProviderIntentID string
	Amount           money.Amount
	Key              string
}

type ChargeResponse struct{ ProviderIntentID, QRPayload string }

var ErrBadSignature = errors.New("invalid webhook signature")

// Provider hides the PSP. A real one runs live only after the PSP evaluation and go-live approvals (Section 8.8);
// until then: the mock (moves no money) or Stripe with a test key outside prod (sandbox, see safety.Check).
type Provider interface {
	Code() string
	CreateCharge(ctx context.Context, r ChargeRequest) (ChargeResponse, error)
	// VerifyAndParse checks the signature over the raw body and parses it; it must not accept unsigned input.
	VerifyAndParse(signature string, body []byte) (Event, error)
	// Refund asks the PSP to refund. Pending=true means the PSP accepted it but settles later and reports the outcome
	// by webhook (REFUND_SUCCEEDED / REFUND_FAILED); until then nothing may be booked as refunded.
	Refund(ctx context.Context, r RefundRequest) (RefundResult, error)
	// Payout sends money to a partner bank account. Same idempotency rule.
	Payout(ctx context.Context, reference string, amount money.Amount, key string) (string, error)
	// SignatureHeader names the HTTP header carrying the webhook signature.
	SignatureHeader() string
}

// RefundResult is the PSP's answer to a refund request.
type RefundResult struct {
	Reference string
	Pending   bool
}

// QRRetriever is implemented by providers that can return the QR of an existing charge again (idempotent replays).
type QRRetriever interface {
	QRFor(ctx context.Context, providerIntentID string) (string, error)
}

// Mock is the development/test provider. Its webhook signature is HMAC-SHA256 over the raw body with a shared secret,
// the same shape most PSPs use, so the verification code path is exercised for real.
type Mock struct{ Secret string }

func (Mock) Code() string { return "mock" }

func (Mock) SignatureHeader() string { return "X-Signature" }

func (m Mock) CreateCharge(_ context.Context, r ChargeRequest) (ChargeResponse, error) {
	return ChargeResponse{ProviderIntentID: "mock_" + r.Reference, QRPayload: "MOCK-QR:" + r.Reference + ":" + r.Amount.String()}, nil
}

func (m Mock) Sign(body []byte) string {
	h := hmac.New(sha256.New, []byte(m.Secret))
	h.Write(body)
	return hex.EncodeToString(h.Sum(nil))
}

type mockBody struct {
	EventID   string `json:"event_id"`
	Type      string `json:"type"`
	Reference string `json:"payment_reference"`
	Amount    string `json:"amount"`
	Currency  string `json:"currency"`
	Timestamp int64  `json:"timestamp"`
}

func (m Mock) VerifyAndParse(signature string, body []byte) (Event, error) {
	if m.Secret == "" || !hmac.Equal([]byte(signature), []byte(m.Sign(body))) {
		return Event{}, ErrBadSignature
	}
	var b mockBody
	if err := json.Unmarshal(body, &b); err != nil || b.EventID == "" {
		return Event{}, errors.New("malformed webhook body")
	}
	amt, err := money.Parse(b.Amount)
	if err != nil {
		return Event{}, err
	}
	return Event{ID: b.EventID, Type: b.Type, PaymentReference: b.Reference, Amount: amt, Currency: b.Currency, Timestamp: time.Unix(b.Timestamp, 0).UTC()}, nil
}

// Refund: the mock settles at once (never pending).
func (Mock) Refund(_ context.Context, r RefundRequest) (RefundResult, error) {
	return RefundResult{Reference: "mock_refund_" + r.Key}, nil
}

func (Mock) Payout(_ context.Context, _ string, _ money.Amount, key string) (string, error) {
	return "mock_payout_" + key, nil
}

// SignedEvent builds a webhook body and its signature, exactly as the mock provider would send it. Development/test helper:
// it is what lets the end-to-end flow run without a real PSP.
func (m Mock) SignedEvent(eventID, typ, reference string, amount money.Amount, currency string, at time.Time) (body []byte, signature string) {
	body, _ = json.Marshal(mockBody{EventID: eventID, Type: typ, Reference: reference, Amount: amount.String(), Currency: currency, Timestamp: at.Unix()})
	return body, m.Sign(body)
}
