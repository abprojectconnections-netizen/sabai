// Package safety holds the switches that keep real money from moving until every go-live gate is approved (design 0002 section 6).
package safety

import (
	"context"
	"database/sql"
	"errors"
	"os"
	"strings"
)

// Config is read once at start-up. Defaults are the SAFE values.
type Config struct {
	PaymentProvider string // "mock" (default) | "stripe" | another PSP code once approved
	SupplierMode    string // "mock" (default) | "sandbox" | "live"
	Enabled         bool   // FINANCIAL_TRANSACTIONS_ENABLED, default false
	Environment     string // "dev" (default) | "beta" | "prod"
	// PaymentKeyMode is "test", "live" or "" for the configured PSP key (Stripe: sk_test_/rk_test_ vs sk_live_/rk_live_).
	// Only the prefix is kept, never the key.
	PaymentKeyMode string
}

func FromEnv() Config {
	get := func(k, d string) string {
		if v := os.Getenv(k); v != "" {
			return v
		}
		return d
	}
	return Config{
		PaymentProvider: get("PAYMENT_PROVIDER", "mock"),
		SupplierMode:    get("SUPPLIER_MODE", "mock"),
		Enabled:         os.Getenv("FINANCIAL_TRANSACTIONS_ENABLED") == "true",
		Environment:     NormalizeEnv(os.Getenv("APP_ENV")),
		PaymentKeyMode:  StripeKeyMode(os.Getenv("STRIPE_SECRET_KEY")),
	}
}

// NormalizeEnv maps APP_ENV to "dev", "beta" or "prod". The config files use development/test/staging/production while
// the code compares against the short names, so without this APP_ENV=production would not count as production.
// Unset means local development; an UNKNOWN value fails safe and is treated as production.
func NormalizeEnv(v string) string {
	switch strings.ToLower(strings.TrimSpace(v)) {
	case "", "dev", "development", "local", "test":
		return "dev"
	case "beta", "staging":
		return "beta"
	}
	return "prod"
}

// StripeKeyMode reports "test", "live" or "" (unknown) from a Stripe secret or restricted key prefix.
func StripeKeyMode(key string) string {
	switch {
	case strings.HasPrefix(key, "sk_test_"), strings.HasPrefix(key, "rk_test_"):
		return "test"
	case strings.HasPrefix(key, "sk_live_"), strings.HasPrefix(key, "rk_live_"):
		return "live"
	}
	return ""
}

// Sandbox reports whether the configured PSP runs in its provider's test mode outside production, where it moves no
// real money: today only Stripe with a test key and APP_ENV other than prod. Everything else is NOT a sandbox.
func (c Config) Sandbox() bool {
	return c.PaymentProvider == "stripe" && c.PaymentKeyMode == "test" && c.Environment != "prod"
}

var (
	ErrDisabled   = errors.New("financial transactions are disabled")
	ErrNotAllowed = errors.New("a non-mock provider requires all go-live approvals")
)

// RequiredApprovals are the gates that must be recorded in go_live_approvals before a real provider may be used.
var RequiredApprovals = []string{"PSP", "LEGAL", "ACCOUNTING", "SECURITY"}

// Check refuses to proceed when financial transactions are off, and refuses any non-mock provider or live supplier
// unless every go-live approval exists. The mock provider is always allowed (it moves no money), and so is a PSP
// sandbox (Stripe test key outside prod, see Sandbox): approved by the owner for development, it moves no real money.
// A live key, or any provider in prod, still needs all four approvals.
func (c Config) Check(ctx context.Context, db *sql.DB) error {
	if !c.Enabled {
		return ErrDisabled
	}
	if (c.PaymentProvider == "mock" || c.Sandbox()) && c.SupplierMode != "live" {
		return nil
	}
	for _, t := range RequiredApprovals {
		var n int
		if err := db.QueryRowContext(ctx, "SELECT COUNT(*) FROM go_live_approvals WHERE approval_type = ?", t).Scan(&n); err != nil {
			return err
		}
		if n == 0 {
			return ErrNotAllowed
		}
	}
	return nil
}
