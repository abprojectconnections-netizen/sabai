package api

import (
	"strings"
	"testing"
	"unicode/utf8"
)

func TestFirstRunesKeepsValidUTF8WithinTheColumn(t *testing.T) {
	long := strings.Repeat("ก", 300)
	if got := firstRunes(long, 255); utf8.RuneCountInString(got) != 255 || !utf8.ValidString(got) {
		t.Errorf("Thai UA cut to %d runes, valid=%v", utf8.RuneCountInString(got), utf8.ValidString(got))
	}
	if got := firstRunes("Mozilla/5.0", 255); got != "Mozilla/5.0" {
		t.Errorf("short UA changed: %q", got)
	}
	if got := firstRunes("ok\xff\xfe", 255); got != "ok" {
		t.Errorf("invalid bytes kept: %q", got)
	}
}

func TestReasonCode(t *testing.T) {
	for code, ok := range map[string]bool{"CUSTOMER_CANCELLATION": true, strings.Repeat("A", 40): true, strings.Repeat("A", 41): false, "": false, "A B": false, "a": false} {
		if reasonCode.MatchString(code) != ok {
			t.Errorf("%q = %v, want %v", code, !ok, ok)
		}
	}
}
