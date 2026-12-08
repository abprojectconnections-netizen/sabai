//go:build integration

package integration

import (
	"net/http/httptest"
	"regexp"
	"strings"
	"testing"
	"time"
)

// Design 0006: Sabai's commission tax invoice to partners.

const (
	sabaiTaxID   = "0105556000009" // valid check digit, test data
	partnerTaxID = "1101700203450"
)

func entityBody(name, taxID string, vat bool) map[string]any {
	b := map[string]any{"legal_name": name, "tax_id": taxID, "registered_address": "99 ถนนทดสอบ กรุงเทพฯ 10110", "vat_registered": vat}
	if vat {
		b["vat_effective_from"] = "2020-01-01"
	}
	return b
}

// paidBatch builds, reviews, approves and pays one batch with a 10,000 booking (commission 1,000 at 10%).
func paidBatch(t *testing.T, i inv) string {
	t.Helper()
	u := newUser(t)
	b, _ := paid(t, i, u, 1, "")
	mustOK(t, "service long ago", "UPDATE booking_items SET service_date = DATE_SUB(CURDATE(), INTERVAL 30 DAY) WHERE booking_id = ?", b)
	maker, checker, approver := newUser(t, "FINANCE_MANAGER"), newUser(t, "FINANCE_MANAGER"), newUser(t, "FINANCE_MANAGER")
	day := func(n int) string { return time.Now().UTC().AddDate(0, 0, n).Format("2006-01-02") }
	x := call(t, "POST", "/api/v1/portal/settlements/build", maker.Token, map[string]string{"partner_id": i.partner, "period_from": day(-35), "period_to": day(-25)})
	if x.Status != 201 || x.data()["commission"] != "1000.00" {
		t.Fatalf("build: %d %v", x.Status, x.Body)
	}
	id := x.data()["id"].(string)
	for _, step := range []struct {
		who    user
		action string
	}{{checker, "review"}, {approver, "approve"}} {
		if r := call(t, "POST", "/api/v1/portal/settlements/"+id+"/"+step.action, step.who.Token, nil); r.Status != 200 {
			t.Fatalf("%s: %v", step.action, r.Body)
		}
	}
	mustOK(t, "verified bank account", "INSERT INTO partner_bank_accounts (id, created_at, partner_id, bank_code, account_name, account_number_enc, account_last4, verified_at, verified_by, valid_from) VALUES (UUID(), "+now+", ?, 'KBANK', 'ร้านทดสอบ', 'enc', '1234', "+now+", ?, DATE_SUB("+now+", INTERVAL 1 DAY))", i.partner, approver.ID)
	if r := call(t, "POST", "/api/v1/portal/settlements/"+id+"/payout", approver.Token, nil); r.Status != 200 {
		t.Fatalf("payout: %v", r.Body)
	}
	return id
}

func raw(t *testing.T, path, token string) *httptest.ResponseRecorder {
	t.Helper()
	req := httptest.NewRequest("GET", path, nil)
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	return w
}

func TestLegalEntitiesNeedASecondPersonToVerifyAndHideTheTaxID(t *testing.T) {
	m1, m2 := newUser(t, "FINANCE_MANAGER"), newUser(t, "FINANCE_MANAGER")
	if r := call(t, "PUT", "/api/v1/portal/legal-entities/platform", newUser(t, "ADMIN").Token, entityBody("บริษัท สบาย จำกัด", sabaiTaxID, true)); r.Status != 403 {
		t.Errorf("system admin = %d", r.Status)
	}
	for _, bad := range []map[string]any{entityBody("x", "0105556000001", true), entityBody("x", sabaiTaxID, false), {"legal_name": "x", "tax_id": sabaiTaxID}} {
		if bad["vat_registered"] == false {
			bad["vat_effective_from"] = "2020-01-01"
		}
		if r := call(t, "PUT", "/api/v1/portal/legal-entities/platform", m1.Token, bad); r.Status != 400 {
			t.Errorf("invalid entity %v = %d", bad, r.Status)
		}
	}
	r := call(t, "PUT", "/api/v1/portal/legal-entities/platform", m1.Token, entityBody("บริษัท สบาย จำกัด", sabaiTaxID, true))
	if r.Status != 200 || r.data()["verification_status"] != "UNVERIFIED" || r.data()["tax_id_last4"] != "0009" || r.data()["branch_code"] != "00000" {
		t.Fatalf("set platform: %d %v", r.Status, r.Body)
	}
	if col(t, "SELECT COUNT(*) FROM legal_entities WHERE entity_type = 'PLATFORM' AND tax_id_enc IS NOT NULL AND LOCATE(_binary '"+sabaiTaxID+"', tax_id_enc) = 0") != "1" {
		t.Fatal("the tax ID must be stored encrypted")
	}
	id := r.data()["id"].(string)
	if v := call(t, "POST", "/api/v1/portal/legal-entities/"+id+"/verify", m1.Token, nil); v.Status != 403 {
		t.Errorf("the editor verifying their own change = %d", v.Status)
	}
	if v := call(t, "POST", "/api/v1/portal/legal-entities/"+id+"/verify", m2.Token, nil); v.Status != 200 || v.data()["verification_status"] != "VERIFIED" {
		t.Fatalf("verify: %v", v.Body)
	}
	if v := call(t, "POST", "/api/v1/portal/legal-entities/"+id+"/verify", m2.Token, nil); v.Status != 409 {
		t.Errorf("verifying twice = %d", v.Status)
	}
	// saving the same data keeps the verification; any change needs a new one
	if r := call(t, "PUT", "/api/v1/portal/legal-entities/platform", m1.Token, entityBody("บริษัท สบาย จำกัด", sabaiTaxID, true)); r.data()["verification_status"] != "VERIFIED" || r.data()["id"] != id {
		t.Errorf("unchanged save: %v", r.Body)
	}
	if r := call(t, "PUT", "/api/v1/portal/legal-entities/platform", m1.Token, entityBody("บริษัท สบาย ทราเวล จำกัด", sabaiTaxID, true)); r.data()["verification_status"] != "UNVERIFIED" {
		t.Errorf("changed name: %v", r.Body)
	}
	if col(t, "SELECT COUNT(*) FROM financial_audit_logs WHERE entity_type = 'legal_entity' AND entity_id = ? AND action = 'legal_entity.verified'", id) != "1" {
		t.Error("verification must be in the financial audit log")
	}
	if r := call(t, "PUT", "/api/v1/portal/partners/no-such-partner/legal-entity", m1.Token, entityBody("ร้าน", partnerTaxID, false)); r.Status != 404 {
		t.Errorf("unknown partner = %d", r.Status)
	}
}

func TestCommissionInvoiceIsIssuedOnceForAPaidBatch(t *testing.T) {
	m1, m2 := newUser(t, "FINANCE_MANAGER"), newUser(t, "FINANCE_MANAGER")
	i, owner, _, finance := partnerWithTeam(t)
	mustOK(t, "price", "UPDATE inventory_availability SET base_price = 10000.00 WHERE id = ?", i.avail)
	batch := paidBatch(t, i)
	issue := func(who user, id string) resp {
		return call(t, "POST", "/api/v1/portal/settlements/"+id+"/commission-invoice", who.Token, nil)
	}

	// Sabai's entity recorded but not verified yet: refused
	sabai := call(t, "PUT", "/api/v1/portal/legal-entities/platform", m1.Token, entityBody("บริษัท สบาย จำกัด", sabaiTaxID, true)).data()["id"].(string)
	if r := issue(m1, batch); r.Status != 409 || !strings.Contains(r.Body["error"].(map[string]any)["message"].(string), "Sabai") {
		t.Fatalf("unverified issuer: %d %v", r.Status, r.Body)
	}
	call(t, "POST", "/api/v1/portal/legal-entities/"+sabai+"/verify", m2.Token, nil)
	if r := issue(m1, batch); r.Status != 409 || !strings.Contains(r.Body["error"].(map[string]any)["message"].(string), "partner") {
		t.Fatalf("partner without a legal entity: %d %v", r.Status, r.Body)
	}
	pe := call(t, "PUT", "/api/v1/portal/partners/"+i.partner+"/legal-entity", m1.Token, entityBody("ร้านทดสอบ จำกัด", partnerTaxID, false))
	if pe.Status != 200 || col(t, "SELECT legal_entity_id FROM partners WHERE id = ?", i.partner) != pe.data()["id"] {
		t.Fatalf("partner entity: %v", pe.Body)
	}
	call(t, "POST", "/api/v1/portal/legal-entities/"+pe.data()["id"].(string)+"/verify", m2.Token, nil)
	if r := issue(newUser(t, "REFUND_OFFICER"), batch); r.Status != 403 {
		t.Errorf("refund officer issuing = %d", r.Status)
	}

	r := issue(m1, batch)
	if r.Status != 201 {
		t.Fatalf("issue: %d %v", r.Status, r.Body)
	}
	d := r.data()
	no, _ := d["document_no"].(string)
	if !regexp.MustCompile(`^CI20[0-9]{2}-[0-9]{6}$`).MatchString(no) || d["document_type"] != "COMMISSION_INVOICE" || d["status"] != "ISSUED" {
		t.Errorf("document: %v", d)
	}
	// the 1,000 commission includes VAT 7%: 934.58 + 65.42
	if d["taxable_amount"] != "934.58" || d["vat_amount"] != "65.42" || d["total_amount"] != "1000.00" {
		t.Errorf("amounts: %v", d)
	}
	if d["issuer"].(map[string]any)["tax_id"] != "*********0009" || d["recipient"].(map[string]any)["tax_id"] != "*********3450" {
		t.Errorf("JSON must mask tax IDs: %v", d)
	}
	if col(t, "SELECT net_amount FROM partner_settlement_batches WHERE id = ?", batch) != "9000.00" {
		t.Error("issuing must not change what the partner was paid")
	}
	if again := issue(m2, batch); again.Status != 200 || again.data()["id"] != d["id"] {
		t.Errorf("issuing twice must return the same document: %d %v", again.Status, again.Body)
	}
	if col(t, "SELECT COUNT(*) FROM tax_documents WHERE settlement_batch_id = ? AND document_type = 'COMMISSION_INVOICE'", batch) != "1" {
		t.Error("exactly one commission invoice per batch")
	}
	mustFail(t, "a second commission invoice for the batch", "Duplicate", "INSERT INTO tax_documents (id, created_at, updated_at, document_type, issuer_entity_id, settlement_batch_id) VALUES (UUID(), "+now+", "+now+", 'COMMISSION_INVOICE', ?, ?)", sabai, batch)
	mustFail(t, "changing frozen party details", "immutable", "UPDATE tax_document_parties SET issuer_name = 'x' WHERE tax_document_id = ?", d["id"])
	// later changes to the entity do not change the issued document
	call(t, "PUT", "/api/v1/portal/legal-entities/platform", m1.Token, entityBody("ชื่อใหม่", sabaiTaxID, true))
	if r := issue(m1, batch); r.Status != 200 || r.data()["issuer"].(map[string]any)["name"] != "บริษัท สบาย จำกัด" {
		t.Errorf("issued party details must stay as printed: %v", r.Body)
	}
	call(t, "POST", "/api/v1/portal/legal-entities/"+sabai+"/verify", m2.Token, nil)

	// printable page: full tax IDs, Thai title, locked-down CSP
	w := raw(t, "/api/v1/portal/tax-documents/"+d["id"].(string)+"/print", m2.Token)
	html := w.Body.String()
	if w.Code != 200 || !strings.HasPrefix(w.Header().Get("Content-Type"), "text/html") || !strings.Contains(w.Header().Get("Content-Security-Policy"), "style-src 'unsafe-inline'") {
		t.Fatalf("print: %d %s", w.Code, w.Header())
	}
	for _, want := range []string{"ใบกำกับภาษี", no, sabaiTaxID, partnerTaxID, "สำนักงานใหญ่", "934.58", "65.42", "1000.00", "ภาษีมูลค่าเพิ่ม 7%"} {
		if !strings.Contains(html, want) {
			t.Errorf("printed invoice lacks %q", want)
		}
	}
	// the partner's owner and finance member can print it; another partner cannot see it
	for _, u := range []user{owner, finance} {
		if w := raw(t, "/api/v1/partner/"+i.partner+"/tax-documents/"+d["id"].(string)+"/print", u.Token); w.Code != 200 || !strings.Contains(w.Body.String(), no) {
			t.Errorf("partner print = %d", w.Code)
		}
	}
	other, otherOwner, _, _ := partnerWithTeam(t)
	if w := raw(t, "/api/v1/partner/"+other.partner+"/tax-documents/"+d["id"].(string)+"/print", otherOwner.Token); w.Code != 404 {
		t.Errorf("another partner's document = %d", w.Code)
	}
	if w := raw(t, "/api/v1/partner/"+i.partner+"/tax-documents/"+d["id"].(string)+"/print", otherOwner.Token); w.Code != 404 {
		t.Errorf("a non-member = %d", w.Code)
	}
	// short-lived browser links: work without a sign-in, only for that document, never for another partner
	docID := d["id"].(string)
	for _, l := range []struct {
		path  string
		token string
	}{{"/api/v1/portal/tax-documents/" + docID + "/print-link", m2.Token}, {"/api/v1/partner/" + i.partner + "/tax-documents/" + docID + "/print-link", finance.Token}} {
		r := call(t, "POST", l.path, l.token, nil)
		link, _ := r.data()["path"].(string)
		if r.Status != 200 || !strings.HasPrefix(link, "/print/tax-documents/"+docID+"?") || r.data()["expires_at"] == nil {
			t.Fatalf("print link %s: %d %v", l.path, r.Status, r.Body)
		}
		if w := raw(t, "/api/v1"+link, ""); w.Code != 200 || !strings.Contains(w.Body.String(), partnerTaxID) || w.Header().Get("Cache-Control") != "no-store" {
			t.Errorf("opening the link without a sign-in = %d", w.Code)
		}
		if w := raw(t, "/api/v1"+strings.Replace(link, "sig=", "sig=0", 1), ""); w.Code != 403 {
			t.Errorf("a tampered link = %d", w.Code)
		}
	}
	if r := call(t, "POST", "/api/v1/partner/"+other.partner+"/tax-documents/"+docID+"/print-link", otherOwner.Token, nil); r.Status != 404 {
		t.Errorf("another partner asking for a link = %d", r.Status)
	}
	if w := raw(t, "/api/v1/print/tax-documents/"+docID, ""); w.Code != 403 {
		t.Errorf("no signature = %d", w.Code)
	}
	list := call(t, "GET", "/api/v1/partner/"+i.partner+"/settlements", owner.Token, nil)
	if items := list.data()["items"].([]any); len(items) == 0 || items[0].(map[string]any)["commission_invoice_no"] != no {
		t.Errorf("partner settlement list: %v", list.Body)
	}
	if row := findRow(t, "/api/v1/portal/settlements?status=PAID", m1.Token, batch); row["commission_invoice_no"] != no || len(actionsOf(row)) != 0 {
		t.Errorf("staff list after issuing: %v", row)
	}

	// the next invoice gets the next number
	i2 := newInventory(t, 3, "10000.00")
	b2 := paidBatch(t, i2)
	if row := findRow(t, "/api/v1/portal/settlements?status=PAID", m1.Token, b2); len(actionsOf(row)) != 1 || actionsOf(row)[0] != "commission_invoice" {
		t.Errorf("a paid batch offers the invoice action: %v", row)
	}
	call(t, "PUT", "/api/v1/portal/partners/"+i2.partner+"/legal-entity", m1.Token, entityBody("ร้านสอง", partnerTaxID, true))
	call(t, "POST", "/api/v1/portal/legal-entities/"+col(t, "SELECT legal_entity_id FROM partners WHERE id = ?", i2.partner)+"/verify", m2.Token, nil)
	second := issue(m1, b2)
	var n1, n2 int
	if second.Status != 201 || len(no) < 6 || len(second.data()["document_no"].(string)) < 6 {
		t.Fatalf("second invoice: %v", second.Body)
	}
	n1 = atoi(no[len(no)-6:])
	n2 = atoi(second.data()["document_no"].(string)[len(no)-6:])
	if n2 != n1+1 {
		t.Errorf("numbers must be consecutive: %s then %s", no, second.data()["document_no"])
	}
}

func TestCommissionInvoiceIsRefusedBeforePayout(t *testing.T) {
	i := newInventory(t, 3, "10000.00")
	u := newUser(t)
	b, _ := paid(t, i, u, 1, "")
	mustOK(t, "service long ago", "UPDATE booking_items SET service_date = DATE_SUB(CURDATE(), INTERVAL 30 DAY) WHERE booking_id = ?", b)
	m := newUser(t, "FINANCE_MANAGER")
	day := func(n int) string { return time.Now().UTC().AddDate(0, 0, n).Format("2006-01-02") }
	id := call(t, "POST", "/api/v1/portal/settlements/build", m.Token, map[string]string{"partner_id": i.partner, "period_from": day(-35), "period_to": day(-25)}).data()["id"].(string)
	if r := call(t, "POST", "/api/v1/portal/settlements/"+id+"/commission-invoice", m.Token, nil); r.Status != 409 {
		t.Errorf("a calculated batch = %d %v", r.Status, r.Body)
	}
	if r := call(t, "POST", "/api/v1/portal/settlements/no-such-batch/commission-invoice", m.Token, nil); r.Status != 404 {
		t.Errorf("unknown batch = %d", r.Status)
	}
}

func atoi(s string) int {
	n := 0
	for _, r := range s {
		n = n*10 + int(r-'0')
	}
	return n
}
