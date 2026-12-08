// Package fieldcrypt encrypts single database fields (tax IDs, bank account numbers) with AES-256-GCM.
//
// Keys come from FIELD_ENCRYPTION_KEYS: a comma-separated list of "<id>:<base64 32-byte key>", the first being the
// key used for new values; older keys stay listed so existing values can still be read after a rotation.
// A stored value is "<id>" + ":" + nonce(12) + ciphertext. Without a key, Encrypt and Decrypt return ErrNoKey and the
// caller refuses the operation: nothing is ever stored in clear text as a fallback.
package fieldcrypt

import (
	"bytes"
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"encoding/base64"
	"errors"
	"fmt"
	"os"
	"strings"
)

var (
	ErrNoKey   = errors.New("field encryption key is not configured")
	ErrCorrupt = errors.New("encrypted field cannot be read with the configured keys")
)

type Keyring struct {
	current string
	keys    map[string]cipher.AEAD
}

// FromEnv reads FIELD_ENCRYPTION_KEYS. An empty variable gives an empty keyring (every call returns ErrNoKey).
func FromEnv() (*Keyring, error) { return Parse(os.Getenv("FIELD_ENCRYPTION_KEYS")) }

// Parse reads "<id>:<base64 key>[,<id>:<base64 key>...]".
func Parse(spec string) (*Keyring, error) {
	k := &Keyring{keys: map[string]cipher.AEAD{}}
	for _, part := range strings.Split(spec, ",") {
		part = strings.TrimSpace(part)
		if part == "" {
			continue
		}
		id, b64, ok := strings.Cut(part, ":")
		if !ok || id == "" || strings.ContainsAny(id, ": ") || len(id) > 16 {
			return nil, fmt.Errorf("fieldcrypt: key entries must look like <id>:<base64 key>")
		}
		raw, err := base64.StdEncoding.DecodeString(b64)
		if err != nil || len(raw) != 32 {
			return nil, fmt.Errorf("fieldcrypt: key %q must be 32 bytes, base64 encoded", id)
		}
		block, _ := aes.NewCipher(raw)
		aead, _ := cipher.NewGCM(block)
		if _, dup := k.keys[id]; dup {
			return nil, fmt.Errorf("fieldcrypt: key id %q is listed twice", id)
		}
		k.keys[id] = aead
		if k.current == "" {
			k.current = id
		}
	}
	return k, nil
}

// Ready reports whether new values can be encrypted.
func (k *Keyring) Ready() bool { return k != nil && k.current != "" }

func (k *Keyring) Encrypt(plain string) ([]byte, error) {
	if !k.Ready() {
		return nil, ErrNoKey
	}
	aead := k.keys[k.current]
	nonce := make([]byte, aead.NonceSize())
	if _, err := rand.Read(nonce); err != nil {
		return nil, err
	}
	out := append([]byte(k.current+":"), nonce...)
	return aead.Seal(out, nonce, []byte(plain), []byte(k.current)), nil
}

func (k *Keyring) Decrypt(stored []byte) (string, error) {
	if k == nil || len(k.keys) == 0 {
		return "", ErrNoKey
	}
	i := bytes.IndexByte(stored, ':')
	if i <= 0 {
		return "", ErrCorrupt
	}
	id := string(stored[:i])
	aead, ok := k.keys[id]
	if !ok || len(stored) < i+1+aead.NonceSize() {
		return "", ErrCorrupt
	}
	body := stored[i+1:]
	plain, err := aead.Open(nil, body[:aead.NonceSize()], body[aead.NonceSize():], []byte(id))
	if err != nil {
		return "", ErrCorrupt
	}
	return string(plain), nil
}
