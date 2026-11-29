package safety

import (
	"context"
	"testing"
)

func TestStripeKeyMode(t *testing.T) {
	for key, want := range map[string]string{"sk_test_1": "test", "rk_test_1": "test", "sk_live_1": "live", "rk_live_1": "live", "pk_test_1": "", "": "", "whsec_1": ""} {
		if got := StripeKeyMode(key); got != want {
			t.Errorf("%q = %q, want %q", key, got, want)
		}
	}
}

// Only Stripe + test key + non-prod is a sandbox. Each case that is NOT must fall through to the approval check,
// which a nil DB cannot answer: reaching it panics, so "panicked" proves the approvals were required.
func TestCheckSandboxNeedsNoApprovalsButEverythingElseStillDoes(t *testing.T) {
	allowed := []Config{
		{Enabled: true, PaymentProvider: "mock", SupplierMode: "mock", Environment: "prod"},
		{Enabled: true, PaymentProvider: "stripe", PaymentKeyMode: "test", SupplierMode: "mock", Environment: "dev"},
		{Enabled: true, PaymentProvider: "stripe", PaymentKeyMode: "test", SupplierMode: "sandbox", Environment: "beta"},
	}
	for _, c := range allowed {
		if err := c.Check(context.Background(), nil); err != nil {
			t.Errorf("%+v: %v, want allowed", c, err)
		}
	}
	gated := []Config{
		{Enabled: true, PaymentProvider: "stripe", PaymentKeyMode: "test", SupplierMode: "mock", Environment: "prod"},
		{Enabled: true, PaymentProvider: "stripe", PaymentKeyMode: "live", SupplierMode: "mock", Environment: "dev"},
		{Enabled: true, PaymentProvider: "stripe", PaymentKeyMode: "", SupplierMode: "mock", Environment: "dev"},
		{Enabled: true, PaymentProvider: "stripe", PaymentKeyMode: "test", SupplierMode: "live", Environment: "dev"},
		{Enabled: true, PaymentProvider: "other", PaymentKeyMode: "test", SupplierMode: "mock", Environment: "dev"},
	}
	for _, c := range gated {
		func() {
			defer func() {
				if recover() == nil {
					t.Errorf("%+v: did not ask for go-live approvals", c)
				}
			}()
			_ = c.Check(context.Background(), nil)
		}()
	}
	if err := (Config{PaymentProvider: "stripe", PaymentKeyMode: "test", Environment: "dev"}).Check(context.Background(), nil); err != ErrDisabled {
		t.Errorf("disabled: %v", err)
	}
}

func TestNormalizeEnvFailsSafeToProd(t *testing.T) {
	for in, want := range map[string]string{"": "dev", "development": "dev", "DEV": "dev", "test": "dev", "local": "dev",
		"staging": "beta", "beta": "beta", "production": "prod", "prod": "prod", " Production ": "prod", "prdo": "prod", "qa": "prod"} {
		if got := NormalizeEnv(in); got != want {
			t.Errorf("%q = %q, want %q", in, got, want)
		}
	}
}

func TestFromEnvTreatsAppEnvProductionAsProd(t *testing.T) {
	t.Setenv("APP_ENV", "production")
	t.Setenv("PAYMENT_PROVIDER", "stripe")
	t.Setenv("STRIPE_SECRET_KEY", "sk_test_x")
	c := FromEnv()
	if c.Environment != "prod" || c.Sandbox() {
		t.Fatalf("APP_ENV=production must be prod and never a sandbox: %+v", c)
	}
	t.Setenv("APP_ENV", "staging")
	if c := FromEnv(); c.Environment != "beta" || !c.Sandbox() || c.PaymentKeyMode != "test" {
		t.Fatalf("staging with a test key is a sandbox: %+v", c)
	}
}
