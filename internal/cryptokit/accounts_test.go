package cryptokit

import (
	"bytes"
	"testing"
)

var testKDF = KDFParams{Alg: "argon2id", Time: 1, Memory: 8 * 1024, Threads: 1}

func TestStretchPasswordNFCAndIndependence(t *testing.T) {
	salt := Random(PasswordSaltSize)
	// "café" in NFC vs NFD must yield identical keys.
	nfc := "caf\u00e9-pass"
	nfd := "cafe\u0301-pass"

	proof1, wrap1, err := StretchPassword(nfc, salt, testKDF)
	if err != nil {
		t.Fatal(err)
	}
	proof2, wrap2, err := StretchPassword(nfd, salt, testKDF)
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(proof1, proof2) || !bytes.Equal(wrap1, wrap2) {
		t.Fatal("NFC and NFD passwords produced different derived keys")
	}
	if bytes.Equal(proof1, wrap1) {
		t.Fatal("proof and wrapKey must be independent")
	}
	if len(proof1) != KeySize || len(wrap1) != KeySize {
		t.Fatalf("unexpected key sizes: proof=%d wrap=%d", len(proof1), len(wrap1))
	}

	// Different salt changes both keys.
	proof3, wrap3, err := StretchPassword(nfc, Random(PasswordSaltSize), testKDF)
	if err != nil {
		t.Fatal(err)
	}
	if bytes.Equal(proof1, proof3) || bytes.Equal(wrap1, wrap3) {
		t.Fatal("different salts produced identical keys")
	}

	// Different KDF params change both keys.
	higher := testKDF
	higher.Time = 2
	proof4, wrap4, err := StretchPassword(nfc, salt, higher)
	if err != nil {
		t.Fatal(err)
	}
	if bytes.Equal(proof1, proof4) || bytes.Equal(wrap1, wrap4) {
		t.Fatal("different KDF params produced identical keys")
	}
}

func TestKDFParamsValidation(t *testing.T) {
	enc := DefaultKDF.Encode()
	got, err := ParseKDFParams(enc)
	if err != nil || got != DefaultKDF {
		t.Fatalf("round-trip DefaultKDF got %+v, %v", got, err)
	}
	for _, bad := range []string{
		`{}`,
		`{"alg":"scrypt","time":1,"memory":8192,"threads":1}`,
		`{"alg":"argon2id","time":0,"memory":8192,"threads":1}`,
		`{"alg":"argon2id","time":11,"memory":8192,"threads":1}`,
		`{"alg":"argon2id","time":1,"memory":1024,"threads":1}`,
		`{"alg":"argon2id","time":1,"memory":1048576,"threads":1}`,
		`{"alg":"argon2id","time":1,"memory":8192,"threads":0}`,
		`{"alg":"argon2id","time":1,"memory":8192,"threads":9}`,
	} {
		if _, err := ParseKDFParams(bad); err == nil {
			t.Fatalf("expected error for %s", bad)
		}
	}
}

func TestBoxUnbox(t *testing.T) {
	priv, pub, err := Keypair()
	if err != nil {
		t.Fatal(err)
	}
	plain := Random(32)
	sealed, err := Box(pub, plain, "pair/abc")
	if err != nil {
		t.Fatal(err)
	}
	opened, err := Unbox(priv, sealed, "pair/abc")
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(opened, plain) {
		t.Fatal("unboxed plaintext mismatch")
	}

	// Wrong context fails.
	if _, err := Unbox(priv, sealed, "pair/other"); err == nil {
		t.Fatal("expected failure with wrong context")
	}
	// Wrong recipient key fails.
	otherPriv, _, _ := Keypair()
	if _, err := Unbox(otherPriv, sealed, "pair/abc"); err == nil {
		t.Fatal("expected failure with wrong key")
	}
	// Tampered ciphertext fails.
	tampered := append([]byte(nil), sealed...)
	tampered[len(tampered)-1] ^= 0x01
	if _, err := Unbox(priv, tampered, "pair/abc"); err == nil {
		t.Fatal("expected failure with tampered ciphertext")
	}
	// Tampered ephemeral public key fails.
	tamperedPub := append([]byte(nil), sealed...)
	tamperedPub[0] ^= 0x01
	if _, err := Unbox(priv, tamperedPub, "pair/abc"); err == nil {
		t.Fatal("expected failure with tampered ephemeral public key")
	}
	// Truncated input fails.
	if _, err := Unbox(priv, sealed[:10], "pair/abc"); err == nil {
		t.Fatal("expected failure with truncated box")
	}
}

func TestEqualHash(t *testing.T) {
	h := Hash("secret")
	if !EqualHash(h, h) {
		t.Fatal("equal hashes did not match")
	}
	if EqualHash(h, Hash("other")) {
		t.Fatal("different hashes matched")
	}
	if EqualHash("", "") {
		t.Fatal("empty strings should not match")
	}
}
