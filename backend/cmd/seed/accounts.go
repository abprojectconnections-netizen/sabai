package main

import (
	"database/sql"
	"errors"
	"fmt"
	"os"
	"time"

	"github.com/google/uuid"
	"golang.org/x/crypto/bcrypt"

	"github.com/travel-super-app/backend/internal/finance/safety"
)

// roleAccount is one sign-in per role, so every screen can be tried against the real backend and MySQL.
type roleAccount struct {
	email, name, role string
}

// roleAccounts uses the reserved .test domain (RFC 2606): these addresses can never reach a real mailbox.
var roleAccounts = []roleAccount{
	{"customer@sabai.test", "ลูกค้าทดสอบ", "CUSTOMER"},
	{"staff@sabai.test", "เจ้าหน้าที่ทดสอบ", "STAFF"},
	{"booking-officer@sabai.test", "เจ้าหน้าที่การจองทดสอบ", "BOOKING_OFFICER"},
	{"refund-officer@sabai.test", "เจ้าหน้าที่คืนเงินทดสอบ", "REFUND_OFFICER"},
	{"finance-manager@sabai.test", "ผู้จัดการการเงินทดสอบ", "FINANCE_MANAGER"},
	{"cfo@sabai.test", "CFO ทดสอบ", "CFO_CEO"},
	{"admin@sabai.test", "ผู้ดูแลระบบทดสอบ", "ADMIN"},
	{"system-admin@sabai.test", "ผู้ดูแลระบบ (System) ทดสอบ", "SYSTEM_ADMIN"},
	{"auditor@sabai.test", "ผู้ตรวจสอบทดสอบ", "AUDITOR"},
	{"partner@sabai.test", "พาร์ทเนอร์ทดสอบ", "PARTNER"},
	{"partner-admin@sabai.test", "ผู้ดูแลพาร์ทเนอร์ทดสอบ", "PARTNER_ADMIN"},
	{"partner-finance@sabai.test", "การเงินพาร์ทเนอร์ทดสอบ", "PARTNER_FINANCE"},
}

const minSeedPasswordLen = 12

var errNotLocal = errors.New("role accounts are created only when APP_ENV is local, development or test")

// accountsAllowed is stricter than the catalogue seed: only an explicitly local environment, never beta/staging/prod.
func accountsAllowed(appEnv string) error {
	if safety.NormalizeEnv(appEnv) != "dev" {
		return errNotLocal
	}
	return nil
}

func seedPassword() (string, error) {
	pw := os.Getenv("SEED_ACCOUNT_PASSWORD")
	if len(pw) < minSeedPasswordLen {
		return "", fmt.Errorf("set SEED_ACCOUNT_PASSWORD (at least %d characters) for the role accounts; it is not stored anywhere but as a bcrypt hash", minSeedPasswordLen)
	}
	return pw, nil
}

// seedAccounts creates (or completes) one account per role. Idempotent: an existing account keeps its password unless
// resetPasswords is set, and only roles missing from it are added. Each role granted here is written to audit_logs
// (action dev.seed.role_granted), because it bypasses the two-person role-request flow used everywhere else.
func seedAccounts(tx *sql.Tx, now time.Time, password string, resetPasswords bool) ([]string, error) {
	hash, err := bcrypt.GenerateFromPassword([]byte(password), bcrypt.DefaultCost)
	if err != nil {
		return nil, err
	}
	var report []string
	for _, a := range roleAccounts {
		var userID string
		err := tx.QueryRow("SELECT id FROM users WHERE email = ? AND deleted_at IS NULL", a.email).Scan(&userID)
		state := "exists"
		switch {
		case errors.Is(err, sql.ErrNoRows):
			userID = uuid.NewString()
			state = "created"
			if _, err := tx.Exec("INSERT INTO users (id, created_at, updated_at, email, password_hash, status) VALUES (?, ?, ?, ?, ?, 'ACTIVE')", userID, now, now, a.email, string(hash)); err != nil {
				return nil, err
			}
			if _, err := tx.Exec("INSERT INTO user_profiles (id, created_at, updated_at, user_id, first_name) VALUES (?, ?, ?, ?, ?)", uuid.NewString(), now, now, userID, a.name); err != nil {
				return nil, err
			}
		case err != nil:
			return nil, err
		case resetPasswords:
			state = "password reset"
			if _, err := tx.Exec("UPDATE users SET password_hash = ?, status = 'ACTIVE', updated_at = ? WHERE id = ?", string(hash), now, userID); err != nil {
				return nil, err
			}
		}
		var roleID string
		if err := tx.QueryRow("SELECT id FROM roles WHERE code = ? AND deleted_at IS NULL", a.role).Scan(&roleID); err != nil {
			return nil, fmt.Errorf("role %s missing (run the migrations first): %w", a.role, err)
		}
		var has int
		if err := tx.QueryRow("SELECT COUNT(*) FROM user_roles WHERE user_id = ? AND role_id = ? AND deleted_at IS NULL", userID, roleID).Scan(&has); err != nil {
			return nil, err
		}
		if has == 0 {
			if _, err := tx.Exec("INSERT INTO user_roles (id, created_at, updated_at, user_id, role_id) VALUES (?, ?, ?, ?, ?)", uuid.NewString(), now, now, userID, roleID); err != nil {
				return nil, err
			}
			if _, err := tx.Exec("INSERT INTO audit_logs (id, created_at, updated_at, action, subject_type, subject_id, after_json) VALUES (?, ?, ?, 'dev.seed.role_granted', 'user', ?, JSON_OBJECT('role', ?, 'source', 'cmd/seed -accounts'))",
				uuid.NewString(), now, now, userID, a.role); err != nil {
				return nil, err
			}
		}
		report = append(report, fmt.Sprintf("%-28s %-16s %s", a.email, a.role, state))
	}
	return report, nil
}
