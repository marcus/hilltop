package cryptokit

import (
	"bytes"
	"testing"
)

func TestEncryptionAndWords(t *testing.T) {
	if len(dictionary) != 256 {
		t.Fatalf("word list must have 256 words; got %d", len(dictionary))
	}
	seen := map[string]bool{}
	for _, w := range dictionary {
		if seen[w] {
			t.Fatal("duplicate word")
		}
		seen[w] = true
	}
	a, ap, _ := Keypair()
	b, bp, _ := Keypair()
	ka, e := Derive(a, bp, "room")
	if e != nil {
		t.Fatal(e)
	}
	kb, e := Derive(b, ap, "room")
	if e != nil || !bytes.Equal(ka, kb) {
		t.Fatal("key agreement failed")
	}
	if Words(ka) != Words(kb) {
		t.Fatal("words differ")
	}
	sealed, e := Seal(ka, []byte("synthetic"), "room/0")
	if e != nil {
		t.Fatal(e)
	}
	plain, e := Open(kb, sealed, "room/0")
	if e != nil || string(plain) != "synthetic" {
		t.Fatal("round trip failed")
	}
	if _, e = Open(kb, sealed, "room/1"); e == nil {
		t.Fatal("direction substitution accepted")
	}
	sealed[len(sealed)-1] ^= 1
	if _, e = Open(kb, sealed, "room/0"); e == nil {
		t.Fatal("tampering accepted")
	}
	if _, e = Derive(a, make([]byte, 32), "room"); e == nil {
		t.Fatal("low order key accepted")
	}
}
