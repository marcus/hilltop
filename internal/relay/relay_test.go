package relay

import (
	"context"
	"encoding/json"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/storage"
)

func TestAdmissionExpiryQueueAndDisconnect(t *testing.T) {
	now := time.Now()
	s := Service{Store: storage.File{Dir: t.TempDir() + "/private"}, Now: func() time.Time { return now }}
	id, a, b, token := cryptokit.ID(), cryptokit.Token(), cryptokit.Token(), cryptokit.Token()
	_, ap, _ := cryptokit.Keypair()
	_, bp, _ := cryptokit.Keypair()
	create := Request{Op: "create", ID: id, Auth: a, InviteHash: cryptokit.Hash(token), Public: ap, Expires: now.Add(time.Minute).Unix()}
	if _, e := s.Call(create); e != nil {
		t.Fatal(e)
	}
	accept := Request{Op: "accept", ID: id, Auth: b, Side: 1, InviteHash: cryptokit.Hash(token), Public: bp, Handshake: []byte("encrypted fixture")}
	if _, e := s.Call(accept); e != nil {
		t.Fatal(e)
	}
	if _, e := s.Call(accept); e != nil {
		t.Fatal("idempotent accept retry refused", e)
	}
	other := accept
	other.Auth = cryptokit.Token()
	if _, e := s.Call(other); e == nil {
		t.Fatal("invite reused")
	}
	packet := Packet{ID: cryptokit.ID(), Data: []byte("ciphertext fixture")}
	send := Request{Op: "send", ID: id, Auth: a, Packet: packet}
	if _, e := s.Call(send); e == nil {
		t.Fatal("sent before confirmation")
	}
	for side, auth := range []string{a, b} {
		if _, e := s.Call(Request{Op: "confirm", ID: id, Auth: auth, Side: side, Packet: Packet{Data: []byte("encrypted confirm")}}); e != nil {
			t.Fatal(e)
		}
	}
	for i := 0; i < 2; i++ {
		if _, e := s.Call(send); e != nil {
			t.Fatal(e)
		}
	}
	poll := Request{Op: "poll", ID: id, Auth: b, Side: 1}
	r, e := s.Call(poll)
	if e != nil || len(r.Packets) != 1 {
		t.Fatal("deduplication failed")
	}
	s = Service{Store: s.Store, Now: s.Now}
	r, e = s.Call(poll)
	if e != nil || len(r.Packets) != 1 {
		t.Fatal("restart lost queue")
	}
	bad := poll
	bad.Auth = cryptokit.Token()
	if _, e := s.Call(bad); e == nil {
		t.Fatal("unauthorized poll")
	}
	if _, e := s.Call(Request{Op: "close", ID: id, Auth: a}); e != nil {
		t.Fatal(e)
	}
	r, e = s.Call(poll)
	if e != nil || !r.Closed || len(r.Packets) > 0 {
		t.Fatal("closed queue exposed")
	}
	r, e = s.Call(send)
	if e != nil || !r.Closed {
		t.Fatal("closed conversation revived")
	}
	// A different room remains available, and an unconfirmed room expires durably.
	create.ID = cryptokit.ID()
	if _, e = s.Call(create); e != nil {
		t.Fatal(e)
	}
	now = now.Add(2 * time.Minute)
	r, e = s.Call(Request{Op: "poll", ID: create.ID, Auth: a})
	if e != nil || !r.Closed {
		t.Fatal("pending room did not expire")
	}
	accept.ID = create.ID
	if _, e = s.Call(accept); e == nil {
		t.Fatal("expired invitation accepted")
	}
}
func TestPrivateURLs(t *testing.T) {
	for _, u := range []string{"https://127.0.0.1:1", "http://localhost:1", "http://example.com:1", "http://127.0.0.1:1?secret=x", "http://user:secret@127.0.0.1:1", "http://127.0.0.1:1/path"} {
		if ValidateURL(u) == nil {
			t.Fatal("unsafe URL accepted")
		}
	}
	for _, u := range []string{"http://127.0.0.1:8787", "http://[::1]:8787"} {
		if e := ValidateURL(u); e != nil {
			t.Fatal(e)
		}
	}
}

func TestHTTPContracts(t *testing.T) {
	s := Service{Store: storage.File{Dir: t.TempDir() + "/relay"}}
	server := httptest.NewServer(s.Handler())
	defer server.Close()
	client := NewHTTP()
	_, pub, _ := cryptokit.Keypair()
	req := Request{Op: "create", ID: cryptokit.ID(), Auth: cryptokit.Token(), Public: pub, Expires: time.Now().Add(time.Minute).Unix(), InviteHash: cryptokit.Hash(cryptokit.Token())}
	if _, e := client.Call(context.Background(), server.URL, req); e != nil {
		t.Fatal(e)
	}
	for _, body := range []string{`{"op":"poll","unexpected":"redacted fixture"}`, `{} {}`, `not-json`} {
		response, e := server.Client().Post(server.URL+"/v1", "application/json", strings.NewReader(body))
		if e != nil {
			t.Fatal(e)
		}
		var result map[string]string
		e = json.NewDecoder(response.Body).Decode(&result)
		response.Body.Close()
		if e != nil || response.StatusCode != 400 || result["error"] != "invalid_request" {
			t.Fatal("malformed request contract failed")
		}
	}
	req.Auth = cryptokit.Token()
	req.Op = "poll"
	if _, e := client.Call(context.Background(), server.URL, req); e == nil {
		t.Fatal("HTTP unauthorized request accepted")
	}
}
