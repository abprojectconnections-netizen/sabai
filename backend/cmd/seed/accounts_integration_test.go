//go:build integration

package main

import (
	"context"
	"os"
	"testing"
	"time"

	"github.com/travel-super-app/backend/internal/auth"
	"github.com/travel-super-app/backend/internal/platform/database"
)

// MYSQL_TEST_DSN=... go test -tags integration ./cmd/seed  (migrated database, see internal/integration)
func TestRoleAccountsAreIdempotentAndCanSignIn(t *testing.T) {
	dsn := os.Getenv("MYSQL_TEST_DSN")
	if dsn == "" {
		t.Skip("MYSQL_TEST_DSN not set")
	}
	db, err := database.Open(dsn)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	const pw = "ci-only-seed-password-1"
	run := func(reset bool, password string) []string {
		tx, err := db.Begin()
		if err != nil {
			t.Fatal(err)
		}
		defer tx.Rollback()
		r, err := seedAccounts(tx, time.Now().UTC(), password, reset)
		if err != nil {
			t.Fatal(err)
		}
		if err := tx.Commit(); err != nil {
			t.Fatal(err)
		}
		return r
	}
	run(false, pw)
	run(false, "a-different-password-is-ignored") // second run: no duplicates, password kept

	svc := auth.NewService(db, "seed-test-secret")
	for _, a := range roleAccounts {
		var users, grants, audits int
		db.QueryRow("SELECT COUNT(*) FROM users WHERE email = ?", a.email).Scan(&users)
		db.QueryRow(`SELECT COUNT(*) FROM user_roles ur JOIN roles r ON r.id = ur.role_id JOIN users u ON u.id = ur.user_id
			WHERE u.email = ? AND r.code = ? AND ur.deleted_at IS NULL`, a.email, a.role).Scan(&grants)
		db.QueryRow(`SELECT COUNT(*) FROM audit_logs al JOIN users u ON u.id = al.subject_id
			WHERE u.email = ? AND al.action = 'dev.seed.role_granted'`, a.email).Scan(&audits)
		if users != 1 || grants != 1 || audits != 1 {
			t.Errorf("%s: users=%d %s grants=%d audits=%d, want 1/1/1", a.email, users, a.role, grants, audits)
		}
		if _, err := svc.Login(context.Background(), a.email, pw); err != nil {
			t.Errorf("%s cannot sign in with the seed password: %v", a.email, err)
		}
	}

	run(true, "a-new-local-password-2")
	if _, err := svc.Login(context.Background(), roleAccounts[0].email, "a-new-local-password-2"); err != nil {
		t.Fatalf("-reset-passwords did not apply: %v", err)
	}
}

func TestRoleAccountsRefuseNonLocalEnvironments(t *testing.T) {
	for _, env := range []string{"beta", "staging", "prod", "production", "anything-else"} {
		if accountsAllowed(env) == nil {
			t.Errorf("APP_ENV=%s must refuse role accounts", env)
		}
	}
	for _, env := range []string{"", "local", "development", "test"} {
		if accountsAllowed(env) != nil {
			t.Errorf("APP_ENV=%q should allow role accounts", env)
		}
	}
	t.Setenv("SEED_ACCOUNT_PASSWORD", "short")
	if _, err := seedPassword(); err == nil {
		t.Fatal("a short password must be refused")
	}
	t.Setenv("SEED_ACCOUNT_PASSWORD", "")
	if _, err := seedPassword(); err == nil {
		t.Fatal("there is no default password")
	}
}
