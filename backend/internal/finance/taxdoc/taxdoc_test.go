package taxdoc

import (
	"strings"
	"testing"
	"time"

	"github.com/travel-super-app/backend/internal/finance/money"
)

func TestValidTaxID(t *testing.T) {
	for _, ok := range []string{"0105556000009", "1101700203450"} {
		if !ValidTaxID(ok) {
			t.Errorf("%s should be valid", ok)
		}
	}
	for _, bad := range []string{"0105556000001", "010555600000", "01055560000091", "01055560000O1", ""} {
		if ValidTaxID(bad) {
			t.Errorf("%s should be invalid", bad)
		}
	}
}

func TestSplitVATAddsUpToTheChargedAmount(t *testing.T) {
	seven := money.RateMicro(70_000)
	for _, c := range []struct{ total, taxable, vat string }{
		{"1000.00", "934.58", "65.42"},
		{"107.00", "100.00", "7.00"},
		{"0.01", "0.01", "0.00"},
		{"0.08", "0.07", "0.01"},
		{"2875.50", "2687.38", "188.12"},
	} {
		total, _ := money.Parse(c.total)
		taxable, vat := SplitVAT(total, seven)
		if taxable.String() != c.taxable || vat.String() != c.vat || taxable+vat != total {
			t.Errorf("%s -> %s + %s, want %s + %s", c.total, taxable, vat, c.taxable, c.vat)
		}
	}
}

func TestEntityInputNormalize(t *testing.T) {
	in := EntityInput{LegalName: " บริษัท ทดสอบ จำกัด ", TaxID: "0-1055-56000-00-9", Address: "กรุงเทพฯ"}
	if msg, ok := in.Normalize(); !ok || in.TaxID != "0105556000009" || in.BranchCode != "00000" || in.LegalName != "บริษัท ทดสอบ จำกัด" {
		t.Fatalf("%v %s %+v", ok, msg, in)
	}
	bad := []EntityInput{
		{LegalName: "x", TaxID: "0105556000002", Address: "a"},
		{LegalName: "x", TaxID: "0105556000009", Address: "a", BranchCode: "1"},
		{LegalName: "x", TaxID: "0105556000009", Address: "a", VATRegistered: true},
		{LegalName: "x", TaxID: "0105556000009", Address: "a", VATEffectiveFrom: "2026-01-01"},
		{LegalName: "", TaxID: "0105556000009", Address: "a"},
	}
	for _, b := range bad {
		if _, ok := b.Normalize(); ok {
			t.Errorf("%+v must be refused", b)
		}
	}
}

func TestRenderHTMLHasTheLegallyRequiredParts(t *testing.T) {
	d := Document{Number: "CI2026-000001", Status: "ISSUED", IssueDate: "2026-12-08", IssuedAt: time.Now(),
		Issuer:    Party{Name: "บริษัท สบาย จำกัด", TaxID: "0105556000009", Branch: "00000", Address: "กรุงเทพฯ <script>"},
		Recipient: Party{Name: "ร้านทดสอบ", TaxID: "1101700203450", Branch: "00002", Address: "เชียงใหม่"},
		Taxable:   "934.58", VAT: "65.42", Total: "1000.00", Currency: "THB",
		Items: []Item{{Description: "ค่าคอมมิชชัน", Quantity: "1.000", UnitPrice: "934.58", Taxable: "934.58", VAT: "65.42", VATRate: "0.070000"}}}
	b, err := RenderHTML(d)
	if err != nil {
		t.Fatal(err)
	}
	html := string(b)
	for _, want := range []string{"ใบกำกับภาษี", "CI2026-000001", "2026-12-08", "บริษัท สบาย จำกัด", "0105556000009", "สำนักงานใหญ่",
		"ร้านทดสอบ", "1101700203450", "สาขาที่ 00002", "934.58", "ภาษีมูลค่าเพิ่ม 7%", "65.42", "1000.00"} {
		if !strings.Contains(html, want) {
			t.Errorf("missing %q", want)
		}
	}
	if strings.Contains(html, "<script>") || strings.Contains(html, "ยกเลิกแล้ว") {
		t.Error("content must be escaped and an issued document is not void")
	}
}
