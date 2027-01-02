package main

import (
	"crypto/ed25519"
	"encoding/base64"
	"encoding/json"
	"strings"
	"testing"
	"time"
)

func TestOnlyASignedOfferIsBelieved(t *testing.T) {
	public, private, _ := ed25519.GenerateKey(nil)
	other, _, _ := ed25519.GenerateKey(nil)
	key := base64.StdEncoding.EncodeToString(public)
	says := func(signed string, by ed25519.PrivateKey) []byte {
		b, _ := json.Marshal(map[string]string{"signed": signed, "signature": base64.StdEncoding.EncodeToString(ed25519.Sign(by, []byte(signed)))})
		return b
	}
	good := `{"version":"0.17.0","url":"https://example.com/x.exe","sha256":"` + strings.Repeat("a", 64) + `"}`
	if o, err := readOffer(says(good, private), key); err != nil || o.Version != "0.17.0" {
		t.Fatalf("%+v: %v", o, err)
	}
	changed := strings.Replace(string(says(good, private)), "0.17.0", "0.18.0", 1)
	for name, b := range map[string][]byte{
		"another version": []byte(changed), "nothing": nil, "a page": []byte("<html>"),
		"no version": says(strings.Replace(good, "0.17.0", "new", 1), private),
	} {
		if _, err := readOffer(b, key); err == nil {
			t.Errorf("%s was believed", name)
		}
	}
	for _, k := range []string{"", "x", base64.StdEncoding.EncodeToString(other)} {
		if _, err := readOffer(says(good, private), k); err == nil {
			t.Errorf("believed with the key %q", k)
		}
	}
}

func TestWhichVersionIsNewer(t *testing.T) {
	order := []string{"0.9.12", "0.16.2", "0.17.0", "0.17.0.1", "0.17.0.10", "0.17.1", "1.0.0"}
	for i, a := range order {
		for j, b := range order {
			if newer(a, b) != (i > j) {
				t.Errorf("newer(%s, %s) is %v", a, b, !(i > j))
			}
		}
	}
}

func TestTrayRestartRequiresTheSameHiddenWindow(t *testing.T) {
	visible := false
	h := &Hilltop{visible: func() bool { return visible }}
	h.toTray()
	if h.stillInTray(h.traySince.Load()) {
		t.Fatal("did not wait for idle")
	}
	since := time.Now().Add(-2 * time.Minute).UnixMilli()
	h.traySince.Store(since)
	if !h.stillInTray(since) {
		t.Fatal("hidden window did not qualify")
	}
	visible = true
	if h.stillInTray(since) {
		t.Fatal("visible window qualified")
	}
	visible = false
	h.toTray()
	if h.stillInTray(since) {
		t.Fatal("stale answer after reopening")
	}
}
