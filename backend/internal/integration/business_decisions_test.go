//go:build integration

package integration

import (
	"testing"
	"time"

	"github.com/google/uuid"
)

// Owner decisions 2026-12-07, design 0004.

func TestPricesIncludeVATOnlyForVATRegisteredSellers(t *testing.T) {
	entity := func(registered bool, from string) string {
		id := uuid.NewString()
		var f any
		if from != "" {
			f = from
		}
		mustOK(t, "legal entity", "INSERT INTO legal_entities (id, created_at, entity_type, legal_name, vat_registered, vat_effective_from, verification_status) VALUES (?, "+now+", 'PARTNER', 'ร้านทดสอบ VAT', ?, ?, 'VERIFIED')", id, registered, f)
		return id
	}
	lineVAT := func(i inv, legal string) string {
		if legal != "" {
			mustOK(t, "seller entity", "UPDATE partners SET legal_entity_id = ? WHERE id = ?", legal, i.partner)
		}
		r := idem(t, "POST", "/api/v1/bookings", newUser(t).Token, "vat-"+uuid.NewString(), i.body(1, ""))
		if r.Status != 201 {
			t.Fatalf("booking: %d %v", r.Status, r.Body)
		}
		bid := r.data()["id"].(string)
		if total := col(t, "SELECT CONCAT(s.tax_total, '|', s.payable_total) FROM bookings b JOIN booking_price_snapshots s ON s.id = b.price_snapshot_id WHERE b.id = ?", bid); total != "0.00|1000.00" {
			t.Errorf("VAT is inside the listed price, nothing added: %s", total)
		}
		return col(t, `SELECT CONCAT(l.vat_included, '|', COALESCE(l.taxed_by_entity_id, '-')) FROM bookings b JOIN booking_price_snapshot_lines l ON l.snapshot_id = b.price_snapshot_id
			WHERE b.id = ? AND l.line_type = 'BASE'`, bid)
	}
	registered := entity(true, "2020-01-01")
	if got := lineVAT(newInventory(t, 5, "1000.00"), registered); got != "YES|"+registered {
		t.Errorf("VAT-registered seller: %s", got)
	}
	if got := lineVAT(newInventory(t, 5, "1000.00"), entity(false, "")); got != "NO|-" {
		t.Errorf("seller not registered for VAT: %s", got)
	}
	future := time.Now().UTC().AddDate(0, 1, 0).Format("2006-01-02")
	if got := lineVAT(newInventory(t, 5, "1000.00"), entity(true, future)); got != "NO|-" {
		t.Errorf("registration not yet effective: %s", got)
	}
	if got := lineVAT(newInventory(t, 5, "1000.00"), ""); got != "UNVERIFIED|-" {
		t.Errorf("seller without a legal entity: %s", got)
	}
	if r := col(t, "SELECT CONCAT(rate, '|', effective_from, '|', effective_to) FROM tax_rates WHERE tax_code = 'VAT' AND category_scope IS NULL AND effective_from = '2026-10-01'"); r != "0.070000|2026-10-01|2027-09-30" {
		t.Errorf("VAT rate row = %s", r)
	}
}

func TestApprovalMatrixIsApprovedWithNoAutomaticTier(t *testing.T) {
	got := col(t, `SELECT GROUP_CONCAT(CONCAT(l.role_code, '=', COALESCE(l.max_amount, '-'), ':', l.status) ORDER BY l.role_code) FROM approval_limits l
		JOIN (SELECT role_code, MAX(version) v FROM approval_limits WHERE currency_code = 'THB' GROUP BY role_code) m ON m.role_code = l.role_code AND m.v = l.version`)
	if got != "AUTO=0.00:APPROVED,CFO_CEO=-:APPROVED,FINANCE_MANAGER=50000.00:APPROVED,REFUND_OFFICER=5000.00:APPROVED" {
		t.Errorf("current approval matrix = %s", got)
	}
}

func TestMonthlyPartnersAreSettledPerCalendarMonth(t *testing.T) {
	i := newInventory(t, 5, "10000.00")
	mustOK(t, "contract", "INSERT INTO partner_contracts (id, created_at, partner_id, contract_no, version, starts_on, status) VALUES (UUID(), "+now+", ?, ?, 1, '2026-01-01', 'ACTIVE')", i.partner, "C-"+uuid.NewString()[:8])
	if f := col(t, "SELECT settlement_frequency FROM partner_contracts WHERE partner_id = ?", i.partner); f != "MONTHLY" {
		t.Fatalf("a new contract's cadence = %s, want MONTHLY", f)
	}
	maker := newUser(t, "FINANCE_MANAGER")
	build := func(from, to string) int {
		return call(t, "POST", "/api/v1/portal/settlements/build", maker.Token, map[string]string{"partner_id": i.partner, "period_from": from, "period_to": to}).Status
	}
	for _, p := range [][2]string{{"2026-11-02", "2026-11-30"}, {"2026-11-01", "2026-11-29"}, {"2026-11-01", "2026-12-31"}, {"2026-11-08", "2026-11-14"}} {
		if s := build(p[0], p[1]); s != 400 {
			t.Errorf("period %v for a monthly partner = %d, want 400", p, s)
		}
	}
	// a whole month passes the cadence check (nothing to settle in it here: 409)
	if s := build("2026-11-01", "2026-11-30"); s != 409 {
		t.Errorf("a whole calendar month = %d, want 409 (no eligible bookings)", s)
	}
	if s := build("2028-02-01", "2028-02-29"); s != 409 {
		t.Errorf("February of a leap year = %d, want 409", s)
	}
	mustOK(t, "weekly contract", "INSERT INTO partner_contracts (id, created_at, partner_id, contract_no, version, starts_on, status, settlement_frequency) VALUES (UUID(), "+now+", ?, ?, 2, '2026-01-01', 'ACTIVE', 'WEEKLY')", i.partner, "C-"+uuid.NewString()[:8])
	if s := build("2026-11-08", "2026-11-14"); s != 409 {
		t.Errorf("a weekly contract may use a week = %d, want 409", s)
	}
}

func TestStaffSetAPartnersRiskLevelWithAReason(t *testing.T) {
	i := newInventory(t, 5, "1000.00")
	staff, finance := newUser(t, "STAFF"), newUser(t, "FINANCE_MANAGER")
	path := "/api/v1/portal/partners/" + i.partner + "/risk-level"
	if r := call(t, "PUT", path, finance.Token, map[string]string{"risk_level": "HIGH", "reason": "ร้องเรียนซ้ำ"}); r.Status != 403 {
		t.Errorf("without partner.review = %d", r.Status)
	}
	for _, bad := range []map[string]string{{"risk_level": "EXTREME", "reason": "ร้องเรียนซ้ำ"}, {"risk_level": "HIGH"}, {"risk_level": "HIGH", "reason": "x"}} {
		if r := call(t, "PUT", path, staff.Token, bad); r.Status != 400 {
			t.Errorf("%v = %d", bad, r.Status)
		}
	}
	r := call(t, "PUT", path, staff.Token, map[string]string{"risk_level": "high", "reason": "ลูกค้าร้องเรียนซ้ำ 3 ครั้งใน 30 วัน"})
	if r.Status != 200 || r.data()["risk_level"] != "HIGH" || r.data()["changed"] != true || col(t, "SELECT risk_level FROM partners WHERE id = ?", i.partner) != "HIGH" {
		t.Fatalf("set HIGH: %d %v", r.Status, r.Body)
	}
	if again := call(t, "PUT", path, staff.Token, map[string]string{"risk_level": "HIGH", "reason": "ซ้ำ"}); again.data()["changed"] != false {
		t.Errorf("the same level again is not a change: %v", again.Body)
	}
	if col(t, "SELECT COUNT(*) FROM financial_audit_logs WHERE entity_type = 'partner' AND entity_id = ? AND action = 'partner.risk_level.changed' AND reason LIKE 'ลูกค้าร้องเรียน%'", i.partner) != "1" {
		t.Error("one audited change with its reason")
	}
	if r := call(t, "PUT", "/api/v1/portal/partners/no-such/risk-level", staff.Token, map[string]string{"risk_level": "LOW", "reason": "ทดสอบ"}); r.Status != 404 {
		t.Errorf("unknown partner = %d", r.Status)
	}
	row := findRow(t, "/api/v1/portal/partners?status=APPROVED", staff.Token, i.partner)
	if row["risk_level"] != "HIGH" {
		t.Errorf("the partner list shows the level: %v", row)
	}
}
