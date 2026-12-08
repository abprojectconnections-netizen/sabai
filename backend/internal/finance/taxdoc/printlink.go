package taxdoc

import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"net/url"
	"strconv"
	"time"
)

// PrintLinkTTL is how long a printable-document link works. A browser opens it without the app's sign-in, so it is
// short-lived and tied to one document; whoever holds it can see the full tax IDs until it expires.
const PrintLinkTTL = 5 * time.Minute

// PrintLinks signs and checks links to printable tax documents. The key is derived from the API's signing secret with
// its own label, so a print signature can never be used as (or forged from) a session token.
type PrintLinks struct{ key []byte }

func NewPrintLinks(secret string) PrintLinks {
	m := hmac.New(sha256.New, []byte(secret))
	m.Write([]byte("sabai/print-link/v1"))
	return PrintLinks{key: m.Sum(nil)}
}

func (p PrintLinks) sig(docID string, exp int64) string {
	m := hmac.New(sha256.New, p.key)
	fmt.Fprintf(m, "%s|%d", docID, exp)
	return hex.EncodeToString(m.Sum(nil))
}

// Path returns the link path relative to /api/v1 and its expiry.
func (p PrintLinks) Path(docID string, now time.Time) (string, time.Time) {
	exp := now.Add(PrintLinkTTL).Unix()
	q := url.Values{"exp": {strconv.FormatInt(exp, 10)}, "sig": {p.sig(docID, exp)}}
	return "/print/tax-documents/" + url.PathEscape(docID) + "?" + q.Encode(), time.Unix(exp, 0).UTC()
}

// Valid reports whether sig was issued for docID with this expiry and the expiry has not passed.
func (p PrintLinks) Valid(docID, exp, sig string, now time.Time) bool {
	e, err := strconv.ParseInt(exp, 10, 64)
	if err != nil || now.Unix() > e || e > now.Add(PrintLinkTTL+time.Minute).Unix() {
		return false
	}
	return hmac.Equal([]byte(sig), []byte(p.sig(docID, e)))
}
