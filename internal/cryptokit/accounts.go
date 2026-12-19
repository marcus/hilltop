package cryptokit

import (
	"crypto/ecdh"
	"crypto/rand"
	"crypto/subtle"
	"encoding/hex"
	"encoding/json"
	"errors"

	"golang.org/x/crypto/argon2"
	"golang.org/x/text/unicode/norm"
)

const (
	// PasswordSaltSize is the length in bytes of each account's random salt.
	PasswordSaltSize = 16
	// KeySize is the length in bytes of derived keys and vault keys.
	KeySize = 32
	// BoxOverhead is the ephemeral X25519 public key, nonce and GCM tag.
	BoxOverhead = 32 + 12 + 16
)

// KDFParams records the Argon2id settings stored alongside each account so
// parameters can be raised later without breaking existing accounts.
type KDFParams struct {
	Alg     string `json:"alg"`
	Time    uint32 `json:"time"`
	Memory  uint32 `json:"memory"` // KiB
	Threads uint8  `json:"threads"`
}

// DefaultKDF is the Argon2id parameter set for new and updated passwords.
var DefaultKDF = KDFParams{
	Alg:     "argon2id",
	Time:    3,
	Memory:  64 * 1024,
	Threads: 2,
}

// Valid reports whether p names safe, bounded Argon2id parameters.
func (p KDFParams) Valid() bool {
	return p.Alg == "argon2id" &&
		p.Time >= 1 && p.Time <= 10 &&
		p.Memory >= 8*1024 && p.Memory <= 512*1024 &&
		p.Threads >= 1 && p.Threads <= 8
}

// Encode serializes p for storage and transport.
func (p KDFParams) Encode() string {
	b, _ := json.Marshal(p)
	return string(b)
}

// ParseKDFParams decodes and validates stored Argon2id parameters.
func ParseKDFParams(raw string) (KDFParams, error) {
	var p KDFParams
	if err := json.Unmarshal([]byte(raw), &p); err != nil || !p.Valid() {
		return KDFParams{}, errors.New("invalid password stretching parameters")
	}
	return p, nil
}

// StretchPassword normalizes password with Unicode NFC, runs Argon2id with the
// given salt and parameters, and expands two independent 32-byte keys via
// HKDF-SHA256: a login proof and a key-wrapping key for vault_key.
func StretchPassword(password string, salt []byte, params KDFParams) (proof, wrapKey []byte, err error) {
	if len(salt) != PasswordSaltSize {
		return nil, nil, errors.New("invalid salt length")
	}
	if !params.Valid() {
		return nil, nil, errors.New("invalid password stretching parameters")
	}
	normalized := norm.NFC.Bytes([]byte(password))
	master := argon2.IDKey(normalized, salt, params.Time, params.Memory, params.Threads, KeySize)
	proof, err = Expand(master, "hilltop/v1/account/proof")
	if err != nil {
		return nil, nil, err
	}
	wrapKey, err = Expand(master, "hilltop/v1/account/wrap")
	if err != nil {
		return nil, nil, err
	}
	return proof, wrapKey, nil
}

// EqualHash compares two hex-encoded hashes in constant time.
func EqualHash(a, b string) bool {
	if len(a) != len(b) || len(a) == 0 {
		return false
	}
	return subtle.ConstantTimeCompare([]byte(a), []byte(b)) == 1
}

// Box seals plain to recipientPub using an ephemeral X25519 keypair,
// HKDF-SHA256 and AES-256-GCM. The returned bytes are:
// ephemeral_pub (32) || nonce (12) || ciphertext+tag.
func Box(recipientPub, plain []byte, context string) ([]byte, error) {
	pub, err := ecdh.X25519().NewPublicKey(recipientPub)
	if err != nil {
		return nil, errors.New("invalid recipient key")
	}
	eph, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		return nil, errors.New("key generation failed")
	}
	shared, err := eph.ECDH(pub)
	if err != nil {
		return nil, errors.New("invalid recipient key")
	}
	ephPub := eph.PublicKey().Bytes()
	aad := boxAAD(context, ephPub, recipientPub)
	key, err := Expand(shared, "hilltop/v1/box/"+context)
	if err != nil {
		return nil, err
	}
	a, err := gcm(key)
	if err != nil {
		return nil, err
	}
	nonce := Random(a.NonceSize())
	out := make([]byte, 0, len(ephPub)+len(nonce)+len(plain)+a.Overhead())
	out = append(out, ephPub...)
	out = append(out, nonce...)
	return a.Seal(out, nonce, plain, aad), nil
}

// Unbox opens a sealed box produced by Box with recipientPriv and the same
// context.
func Unbox(recipientPriv, sealed []byte, context string) ([]byte, error) {
	if len(sealed) < BoxOverhead {
		return nil, errors.New("invalid sealed box")
	}
	priv, err := ecdh.X25519().NewPrivateKey(recipientPriv)
	if err != nil {
		return nil, errors.New("invalid recipient key")
	}
	ephPubBytes := sealed[:32]
	ephPub, err := ecdh.X25519().NewPublicKey(ephPubBytes)
	if err != nil {
		return nil, errors.New("invalid sealed box")
	}
	shared, err := priv.ECDH(ephPub)
	if err != nil {
		return nil, errors.New("invalid sealed box")
	}
	aad := boxAAD(context, ephPubBytes, priv.PublicKey().Bytes())
	key, err := Expand(shared, "hilltop/v1/box/"+context)
	if err != nil {
		return nil, err
	}
	a, err := gcm(key)
	if err != nil {
		return nil, err
	}
	plain, err := a.Open(nil, sealed[32:44], sealed[44:], aad)
	if err != nil {
		return nil, errors.New("sealed box authentication failed")
	}
	return plain, nil
}

func boxAAD(context string, ephPub, recipientPub []byte) []byte {
	return []byte("hilltop/v1/box\n" + context + "\n" + hex.EncodeToString(ephPub) + "\n" + hex.EncodeToString(recipientPub))
}
