package proto

import (
	"bytes"
	"encoding/hex"
	"testing"

	"github.com/marcus/hilltop/internal/cryptokit"
)

func TestValidUsername(t *testing.T) {
	for _, ok := range []string{"abc", "robin", "robin.s_1-2", "123456789012345678901234567890"} {
		if !ValidUsername(ok) {
			t.Fatalf("expected valid username %q", ok)
		}
	}
	for _, bad := range []string{"", "ab", "Robin", "robin!", "ro bin", "1234567890123456789012345678901", "café"} {
		if ValidUsername(bad) {
			t.Fatalf("expected invalid username %q", bad)
		}
	}
	if got := NormalizeUsername("  RoBin.S "); got != "robin.s" {
		t.Fatalf("NormalizeUsername got %q", got)
	}
}

func TestParseBearer(t *testing.T) {
	cred := cryptokit.Token()
	devID := cryptokit.ID()
	devSecret := cryptokit.Token()
	_, pub, _ := cryptokit.SigningKey()
	seatID := hex.EncodeToString(pub)

	if sc, d, s, seat := ParseBearer(cred); sc != cred || d != "" || s != "" || seat != "" {
		t.Fatalf("single-device bearer parsed wrong: %q %q %q %q", sc, d, s, seat)
	}
	if sc, d, s, seat := ParseBearer(FormatDeviceToken(devID, devSecret)); sc != "" || d != devID || s != devSecret || seat != "" {
		t.Fatalf("device bearer parsed wrong: %q %q %q %q", sc, d, s, seat)
	}
	if sc, d, s, seat := ParseBearer(FormatSeatToken(devID, devSecret, seatID)); sc != "" || d != devID || s != devSecret || seat != seatID {
		t.Fatalf("seat bearer parsed wrong: %q %q %q %q", sc, d, s, seat)
	}
	// Legacy 0.14.0 5-part token must be rejected.
	legacy := cryptokit.ID() + "." + cryptokit.ID() + "." + cryptokit.Token() + ".sig." + seatID
	if sc, d, s, seat := ParseBearer(legacy); sc != "" || d != "" || s != "" || seat != "" {
		t.Fatalf("legacy token should return empty: %q %q %q %q", sc, d, s, seat)
	}
}

func TestPairingURLAndParts(t *testing.T) {
	secret := cryptokit.Random(SecretSize)
	raw := FormatPairing("https://chat.example.org", secret)
	srv, got, err := ParsePairing(raw)
	if err != nil || srv != "https://chat.example.org" || !bytes.Equal(got, secret) {
		t.Fatalf("ParsePairing got srv=%q err=%v", srv, err)
	}
	id, code, noteKey, err := PairingParts(secret)
	if err != nil || !ValidID(id, 16) || !ValidID(code, 32) || len(noteKey) != 32 {
		t.Fatalf("PairingParts invalid: id=%q code=%q len=%d err=%v", id, code, len(noteKey), err)
	}
	sealed, err := SealPairingNote(noteKey, id, []byte("Sam's iPhone"))
	if err != nil {
		t.Fatal(err)
	}
	opened, err := OpenPairingNote(noteKey, id, sealed)
	if err != nil || string(opened) != "Sam's iPhone" {
		t.Fatalf("OpenPairingNote got %q err=%v", opened, err)
	}
}

func TestClaimAndRotateSignatures(t *testing.T) {
	priv, pub, _ := cryptokit.SigningKey()
	seatID := hex.EncodeToString(pub)
	chat := cryptokit.ID()
	acc := cryptokit.ID()
	sig, err := SignClaim(priv, chat, seatID, acc)
	if err != nil || !ClaimSigned(sig, chat, seatID, acc) {
		t.Fatalf("claim signature failed: %v", err)
	}
	if ClaimSigned(sig, chat, seatID, cryptokit.ID()) {
		t.Fatal("claim signature accepted wrong account")
	}

	newHash := cryptokit.Hash(cryptokit.Token())
	rsig, err := SignRotateCred(priv, chat, seatID, newHash)
	if err != nil || !RotateCredSigned(rsig, chat, seatID, newHash) {
		t.Fatalf("rotate signature failed: %v", err)
	}
	if RotateCredSigned(rsig, chat, seatID, cryptokit.Hash(cryptokit.Token())) {
		t.Fatal("rotate signature accepted wrong hash")
	}
}
