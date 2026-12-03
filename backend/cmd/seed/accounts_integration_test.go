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
	// a demo partner owned by the no-login placeholder, as the catalogue seed creates it
	now := time.Now().UTC()
	placeholder, partner := "00000000-0000-4000-8000-00000000d001", "00000000-0000-4000-8000-00000000d002"
	db.Exec("INSERT IGNORE INTO users (id, created_at, updated_at, email, status) VALUES (?, ?, ?, 'demo-partner@sabai.example', 'ACTIVE')", placeholder, now, now)
	db.Exec("INSERT IGNORE INTO partners (id, created_at, updated_at, owner_user_id, legal_name, status) VALUES (?, ?, ?, (SELECT id FROM users WHERE email = 'demo-partner@sabai.example'), 'demo partner (seed test)', 'APPROVED')", partner, now, now)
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

	var owner string
	db.QueryRow("SELECT u.email FROM partners p JOIN users u ON u.id = p.owner_user_id WHERE p.id = (" + demoPartnerQuery + ")").Scan(&owner)
	if owner != "partner@sabai.test" {
		t.Errorf("demo partner owner = %q, want partner@sabai.test", owner)
	}
	var members int
	db.QueryRow(`SELECT COUNT(*) FROM partner_users pu JOIN users u ON u.id = pu.user_id
		WHERE pu.partner_id = (` + demoPartnerQuery + `) AND pu.deleted_at IS NULL
		AND ((u.email = 'partner-admin@sabai.test' AND pu.partner_role = 'PARTNER_ADMIN') OR (u.email = 'partner-finance@sabai.test' AND pu.partner_role = 'PARTNER_FINANCE'))`).Scan(&members)
	if members != 2 {
		t.Errorf("partner members = %d, want 2 (no duplicates after two runs)", members)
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
