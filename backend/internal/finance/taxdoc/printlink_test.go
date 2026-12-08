package taxdoc

import (
	"net/url"
	"strings"
	"testing"
	"time"
)

func TestPrintLinksAreTiedToOneDocumentAndExpire(t *testing.T) {
	now := time.Date(2026, 12, 8, 10, 0, 0, 0, time.UTC)
	p := NewPrintLinks("secret")
	path, exp := p.Path("doc-1", now)
	if !exp.Equal(now.Add(PrintLinkTTL)) || !strings.HasPrefix(path, "/print/tax-documents/doc-1?") {
		t.Fatalf("%s %s", path, exp)
	}
	u, _ := url.Parse(path)
	e, s := u.Query().Get("exp"), u.Query().Get("sig")
	if !p.Valid("doc-1", e, s, now.Add(time.Minute)) {
		t.Fatal("a fresh link must work")
	}
	for name, ok := range map[string]bool{
		"other document":  p.Valid("doc-2", e, s, now),
		"expired":         p.Valid("doc-1", e, s, now.Add(PrintLinkTTL+time.Second)),
		"other secret":    NewPrintLinks("other").Valid("doc-1", e, s, now),
		"changed expiry":  p.Valid("doc-1", e+"0", s, now),
		"bad signature":   p.Valid("doc-1", e, strings.Repeat("0", len(s)), now),
		"far-future link": p.Valid("doc-1", "99999999999", p.sig("doc-1", 99999999999), now),
	} {
		if ok {
			t.Errorf("%s must be refused", name)
		}
	}
}
