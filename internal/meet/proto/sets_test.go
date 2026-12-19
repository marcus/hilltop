package proto

import (
	"crypto/ed25519"
	"encoding/base64"
	"encoding/hex"
	"strings"
	"testing"

	"github.com/marcus/hilltop/internal/cryptokit"
)

// Fixed examples of everything about a set that a server, another version or
// another client has to write or work out in exactly the same way. If one of
// these changes, people's devices stop recognizing each other.
func TestTheFormatOfSetsIsFixed(t *testing.T) {
	seed := func(b byte) ed25519.PrivateKey {
		return ed25519.NewKeyFromSeed([]byte(strings.Repeat(string(rune(b)), 32)))
	}
	pub := func(k ed25519.PrivateKey) string { return hex.EncodeToString(k.Public().(ed25519.PublicKey)) }
	first, second, device, seat := seed('a'), seed('b'), seed('d'), seed('s')
	set := SetID(pub(first))
	one := Statement{Set: set, N: 1, By: pub(first), Key: pub(second), Devices: []Device{{ID: pub(device), Box: strings.Repeat("0b", 32), Name: []byte("sealed")}}}
	signed, err := SignStatement(first, one)
	if err != nil {
		t.Fatal(err)
	}
	last, err := SignStatement(second, Statement{Set: set, N: 2, Prev: cryptokit.Hash(string(signed.B)), By: pub(second), Into: strings.Repeat("0c", 32)})
	if err != nil {
		t.Fatal(err)
	}
	secret, err := SharedAt([]byte(strings.Repeat("w", 32)), "https://chat.example.org")
	if err != nil {
		t.Fatal(err)
	}
	shown, err := Show(device, set, secret)
	if err != nil {
		t.Fatal(err)
	}
	x, ok := ReadShown(shown)
	if !ok {
		t.Fatal("a device can't read what it shows")
	}
	chat := ChatID(set, strings.Repeat("0d", 16))
	tie, err := SignTie(seat, x, chat, pub(seat))
	if err != nil {
		t.Fatal(err)
	}
	b64 := base64.StdEncoding.EncodeToString
	for name, c := range map[string][2]string{
		"set": {set, `d3286e284584c67521a20089bac959abe479c8f1e9f4b1f1ef17ddcb8e53af46`}, "statement": {string(signed.B), `{"set":"d3286e284584c67521a20089bac959abe479c8f1e9f4b1f1ef17ddcb8e53af46","n":1,"by":"af06a3e3291714e4f356c19c9b15cd1951ec6e6662aa77be07547f289383341d","devices":[{"id":"2bc2800b3316e009209ffd757dab19ccf0ae84bc7ae90654e1e81712d270f653","box":"0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b","name":"c2VhbGVk"}],"key":"2df04125f0015afb47ce853aef8772094ff9498c14cb1b9e12973c2927da0fa6"}`}, "its signature": {b64(signed.S), `rInhciYYdU5CXdChsqXsRW2yMNKQTUwVN3IbsBuwtfBdPqScETjGO1bCnedXsqktJVzsZf0HBeWbeBfBOR//Aw==`},
		"last statement": {string(last.B), `{"set":"d3286e284584c67521a20089bac959abe479c8f1e9f4b1f1ef17ddcb8e53af46","n":2,"prev":"145491da0c3cf2bbfd622a73b5266f7480f4f7b6ef1f0c94f96039909a4b27eb","by":"2df04125f0015afb47ce853aef8772094ff9498c14cb1b9e12973c2927da0fa6","devices":[],"into":"0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c"}`}, "secret at a server": {secret, `eb9bbd0a60eff3e66eeafde66eb5e901e3eb769cf780fb67e9e895556d92d86b`}, "what a device shows": {shown, `d3286e284584c67521a20089bac959abe479c8f1e9f4b1f1ef17ddcb8e53af46.2bc2800b3316e009209ffd757dab19ccf0ae84bc7ae90654e1e81712d270f653.eb9bbd0a60eff3e66eeafde66eb5e901e3eb769cf780fb67e9e895556d92d86b.YGu8M7cc3hv4OywRoV64hwHM8aveQsjZ7BoKaFPTomjhr9Nioozc2FaM5Kc8yLccMAl6wCG-sNjmqnQnAOqfAQ`},
		"owner": {x.Owner(chat), `c9dfc66023a2d2be1b3167f1f2426437f338bdb1528f2a9f69e5c2cfee67a1d6`}, "mark": {x.Mark(pub(device), chat), `c6e9babf50f9882b8afa0f3af4d71684f3ca7d867098fa2de1e7999ee86f1074`}, "chat": {chat, `b85d47ef7838d1655ec06895ee342383`}, "tie": {b64(tie), `cksA2PUQpADGde+536QIRpAAaNDe2I/45Q9Ipe0rDY/ZMcSnjjN7bdTLCPDsy8GrJfdXQdvmhU9AsyLUrDP4BQ==`},
	} {
		if c[0] != c[1] {
			t.Errorf("%s: %s", name, c[0])
		}
	}
	_, h, err := SetHead{}.Follow(set, signed)
	if err != nil {
		t.Fatal(err)
	}
	if _, h, err = h.Follow(set, last); err != nil || h.Into != strings.Repeat("0c", 32) || h.N != 2 {
		t.Errorf("following: %+v %v", h, err)
	}
	if !TieSigned(tie, x, chat, pub(seat)) {
		t.Error("the tie does not verify")
	}
}

// One server has one address, however it is written. Another has another.
func TestASecretBelongsToOneServer(t *testing.T) {
	w := cryptokit.Random(32)
	at := func(server string) string {
		s, err := SharedAt(w, server)
		if err != nil {
			t.Fatal(err)
		}
		return s
	}
	for _, same := range []string{"https://CHAT.example.org", "https://chat.example.org/", "https://chat.example.org:443", "HTTPS://chat.example.org"} {
		if at(same) != at("https://chat.example.org") {
			t.Errorf("%s is another server", same)
		}
	}
	for _, other := range []string{"https://chat.example.org:444", "http://chat.example.org", "https://chat.example.org/hilltop", "https://example.org"} {
		if at(other) == at("https://chat.example.org") {
			t.Errorf("%s is the same server", other)
		}
	}
	if at("http://127.0.0.1:80") != at("http://127.0.0.1") || at("http://127.0.0.1:443") == at("http://127.0.0.1") {
		t.Error("ports")
	}
	if _, err := SharedAt(w, "chat.example.org"); err == nil {
		t.Error("a name alone is an address")
	}
}

func TestReadShownRefusesAnythingElse(t *testing.T) {
	private, _, _ := cryptokit.SigningKey()
	set, secret, seat := cryptokit.Token(), cryptokit.Token(), cryptokit.Token()
	good, _ := Show(private, set, secret)
	if x, ok := ReadShown(good + "." + seat); !ok || x.Seat != seat || x.Set != set || x.Secret != secret {
		t.Fatalf("%+v", x)
	}
	p := strings.Split(good, ".")
	for _, bad := range []string{"", ".", "...", good + ".", good + ".x", good + "." + seat + ".", strings.Join(p[:3], "."), good + "=",
		strings.Join([]string{cryptokit.Token(), p[1], p[2], p[3]}, "."), strings.Join([]string{p[0], cryptokit.Token(), p[2], p[3]}, "."), strings.Join([]string{p[0], p[1], cryptokit.Token(), p[3]}, "."),
		strings.ToUpper(p[0]) + "." + p[1] + "." + p[2] + "." + p[3]} {
		if _, ok := ReadShown(bad); ok {
			t.Errorf("%q is accepted", bad)
		}
	}
}
