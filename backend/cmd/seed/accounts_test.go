package main

import "testing"

func TestEveryRoleHasOneAccountOnTheReservedDomain(t *testing.T) {
	seen := map[string]bool{}
	for _, a := range roleAccounts {
		if seen[a.role] {
			t.Errorf("role %s listed twice", a.role)
		}
		seen[a.role] = true
		if len(a.email) < 11 || a.email[len(a.email)-11:] != "@sabai.test" {
			t.Errorf("%s must use the reserved @sabai.test domain", a.email)
		}
	}
	for _, r := range []string{"CUSTOMER", "STAFF", "BOOKING_OFFICER", "REFUND_OFFICER", "FINANCE_MANAGER", "CFO_CEO", "ADMIN", "SYSTEM_ADMIN", "AUDITOR", "PARTNER", "PARTNER_ADMIN", "PARTNER_FINANCE"} {
		if !seen[r] {
			t.Errorf("no account for role %s", r)
		}
	}
}

func TestAccountsOnlyLocal(t *testing.T) {
	if accountsAllowed("production") == nil || accountsAllowed("staging") == nil || accountsAllowed("local") != nil {
		t.Fatal("environment guard")
	}
}
