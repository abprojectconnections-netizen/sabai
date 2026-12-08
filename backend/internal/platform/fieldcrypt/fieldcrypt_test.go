package fieldcrypt

import (
	"bytes"
	"encoding/base64"
	"errors"
	"testing"
)

func key(b byte) string { return base64.StdEncoding.EncodeToString(bytes.Repeat([]byte{b}, 32)) }

func TestRoundTripAndRotation(t *testing.T) {
	old, err := Parse("k1:" + key(1))
	if err != nil {
		t.Fatal(err)
	}
	enc, err := old.Encrypt("0105556000001")
	if err != nil || bytes.Contains(enc, []byte("0105556000001")) {
		t.Fatalf("encrypt: %v %q", err, enc)
	}
	again, _ := old.Encrypt("0105556000001")
	if bytes.Equal(enc, again) {
		t.Fatal("each value must get a fresh nonce")
	}
	rotated, _ := Parse("k2:" + key(2) + ", k1:" + key(1))
	if got, err := rotated.Decrypt(enc); err != nil || got != "0105556000001" {
		t.Fatalf("an old value must still be readable after rotation: %q %v", got, err)
	}
	if fresh, _ := rotated.Encrypt("x"); !bytes.HasPrefix(fresh, []byte("k2:")) {
		t.Fatal("new values use the first key")
	}
}

func TestRefusesWithoutKeyOrWithTampering(t *testing.T) {
	empty, _ := Parse("")
	if _, err := empty.Encrypt("x"); !errors.Is(err, ErrNoKey) {
		t.Fatalf("no key: %v", err)
	}
	k, _ := Parse("k1:" + key(1))
	enc, _ := k.Encrypt("secret")
	enc[len(enc)-1] ^= 1
	if _, err := k.Decrypt(enc); !errors.Is(err, ErrCorrupt) {
		t.Fatalf("tampered value: %v", err)
	}
	other, _ := Parse("k1:" + key(9))
	good, _ := k.Encrypt("secret")
	if _, err := other.Decrypt(good); !errors.Is(err, ErrCorrupt) {
		t.Fatal("a wrong key must not decrypt")
	}
	for _, bad := range []string{"k1", "k1:short", ":" + key(1), "k1:" + key(1) + ",k1:" + key(2)} {
		if _, err := Parse(bad); err == nil {
			t.Errorf("Parse(%q) must fail", bad)
		}
	}
}
