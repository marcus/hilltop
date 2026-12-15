package relay

import (
	"bytes"
	"context"
	"encoding/json"
	"net"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/storage"
)

func TestSyntheticTLSHostedGrantPinRedirectAndVersion(t *testing.T) {
	old := ApprovedOrigin
	ApprovedOrigin = "https://example.com"
	defer func() { ApprovedOrigin = old }()
	token := cryptokit.Token()
	store := storage.File{Dir: filepath.Join(t.TempDir(), "relay")}
	s := &Service{Store: store, Hosted: true, SenderHashes: []string{cryptokit.Hash(token)}}
	redirects := false
	handler := s.Handler()
	server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if redirects {
			w.Header().Set("Location", "https://unapproved.invalid/v2")
			w.WriteHeader(307)
			return
		}
		handler.ServeHTTP(w, r)
	}))
	defer server.Close()
	target, _ := url.Parse(server.URL)
	client := server.Client()
	tr := client.Transport.(*http.Transport).Clone()
	tr.DialContext = func(ctx context.Context, network, address string) (net.Conn, error) {
		if address != "example.com:443" {
			t.Error("unpinned dial attempted")
		}
		return (&net.Dialer{}).DialContext(ctx, network, target.Host)
	}
	tr.Proxy = func(*http.Request) (*url.URL, error) { t.Error("proxy used"); return nil, nil }
	client.Transport = tr
	h := &HTTP{Client: client}
	if err := h.CheckMailbox(t.Context()); err != nil {
		t.Fatal("health check failed", err)
	}
	redirects = true
	if err := h.CheckMailbox(t.Context()); err == nil {
		t.Fatal("health check followed a redirect")
	}
	redirects = false
	_, pub, _ := cryptokit.Keypair()
	req := Request{Version: 2, Op: "create", ID: cryptokit.ID(), Auth: cryptokit.Token(), Public: pub, InviteHash: cryptokit.Hash(cryptokit.Token()), Expires: time.Now().Add(time.Minute).Unix()}
	if _, err := h.Call(t.Context(), ApprovedOrigin, req); err == nil {
		t.Fatal("unguarded hosting")
	}
	if _, err := os.Stat(filepath.Join(store.Dir, "state.json")); !os.IsNotExist(err) {
		t.Fatal("untrusted create wrote state")
	}
	req.Grant = token
	if _, err := h.Call(t.Context(), ApprovedOrigin, req); err != nil {
		t.Fatal("TLS hosted creation failed", err)
	}
	data, _ := os.ReadFile(filepath.Join(store.Dir, "state.json"))
	if bytes.Contains(data, []byte(token)) {
		t.Fatal("server persisted sender credential")
	}
	req.Op = "poll"
	if _, err := h.Call(t.Context(), ApprovedOrigin, req); err == nil {
		t.Fatal("grant attached to poll")
	}
	req.Grant = ""
	if _, err := h.Call(t.Context(), ApprovedOrigin, req); err != nil {
		t.Fatal(err)
	}
	req.Version = 1
	if _, err := h.Call(t.Context(), ApprovedOrigin, req); err == nil {
		t.Fatal("v1 HTTPS accepted")
	}
	for _, base := range []string{ApprovedOrigin + "/", ApprovedOrigin + ":443", ApprovedOrigin + ".invalid", "https://user:secret@example.com", ApprovedOrigin + "?x=y", "http://example.com"} {
		if ValidateURL(base) == nil {
			t.Fatal("nonexact hosted origin accepted")
		}
	}
	req.Version = 2
	redirects = true
	if _, err := h.Call(t.Context(), ApprovedOrigin, req); err == nil {
		t.Fatal("redirect followed")
	}
	// Changing creation grants keeps existing room capabilities valid.
	redirects = false
	s.SenderHashes = []string{cryptokit.Hash(cryptokit.Token())}
	if _, err := h.Call(t.Context(), ApprovedOrigin, req); err != nil {
		t.Fatal("rotation invalidated chat")
	}
	before, _ := os.Stat(filepath.Join(store.Dir, "state.json"))
	for range 3 {
		if _, err := h.Call(t.Context(), ApprovedOrigin, req); err != nil {
			t.Fatal(err)
		}
	}
	after, _ := os.Stat(filepath.Join(store.Dir, "state.json"))
	if !os.SameFile(before, after) || !before.ModTime().Equal(after.ModTime()) {
		t.Fatal("unchanged polls persisted state")
	}
	// The hosted handler does not expose legacy room creation at all.
	directTransport := &http.Transport{TLSClientConfig: tr.TLSClientConfig}
	defer directTransport.CloseIdleConnections()
	direct := &http.Client{Transport: directTransport}
	response, err := direct.Post(server.URL+"/v1", "application/json", strings.NewReader(`{}`))
	if err != nil {
		t.Fatal(err)
	}
	defer response.Body.Close()
	if response.StatusCode != 404 {
		t.Fatal("legacy endpoint exposed in hosted mode")
	}
}
func TestV2RoomCannotBePolledThroughLegacy(t *testing.T) {
	s := &Service{Store: storage.File{Dir: filepath.Join(t.TempDir(), "relay")}}
	_, pub, _ := cryptokit.Keypair()
	r := Request{Version: 2, Op: "create", ID: cryptokit.ID(), Auth: cryptokit.Token(), Public: pub, InviteHash: cryptokit.Hash(cryptokit.Token()), Expires: time.Now().Add(time.Minute).Unix()}
	if _, err := s.Call(r); err != nil {
		t.Fatal(err)
	}
	r.Op = "poll"
	r.Version = 0
	if _, err := s.Call(r); err == nil {
		t.Fatal("legacy client entered v2 room")
	}
}
func TestHostedFailsClosedWithoutProvisioning(t *testing.T) {
	s := &Service{Store: storage.File{Dir: filepath.Join(t.TempDir(), "relay")}, Hosted: true}
	_, pub, _ := cryptokit.Keypair()
	r := Request{Version: 2, Op: "create", ID: cryptokit.ID(), Auth: cryptokit.Token(), Public: pub, InviteHash: cryptokit.Hash(cryptokit.Token()), Expires: time.Now().Add(time.Minute).Unix(), Grant: cryptokit.Token()}
	if _, err := s.Call(r); err == nil {
		t.Fatal("missing provisioned hashes accepted")
	}
}

func TestV1WireDoesNotAddFieldsToOldServers(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		// The original pilot decoder did not know either of these v2-only fields.
		var body map[string]json.RawMessage
		if json.NewDecoder(r.Body).Decode(&body) != nil {
			t.Error("invalid wire JSON")
		}
		if _, ok := body["version"]; ok {
			t.Error("legacy version field added")
		}
		if _, ok := body["grant"]; ok {
			t.Error("legacy grant field added")
		}
		if r.URL.Path != "/v1" {
			t.Error("legacy path changed")
		}
		w.Header().Set("Content-Type", "application/json")
		w.Write([]byte(`{"closed":false}`))
	}))
	defer server.Close()
	if _, err := NewHTTP().Call(t.Context(), server.URL, Request{Version: 1, Op: "poll"}); err != nil {
		t.Fatal(err)
	}
}

func TestLocalModeRefusesAccidentalProxyHosting(t *testing.T) {
	s := &Service{Store: storage.File{Dir: filepath.Join(t.TempDir(), "relay")}}
	for _, header := range []string{"Forwarded", "X-Forwarded-For", "X-Forwarded-Host", "X-Forwarded-Proto", "Via", "Host"} {
		req := httptest.NewRequest("POST", "http://127.0.0.1:8787/v2", strings.NewReader(`{}`))
		req.RemoteAddr = "127.0.0.1:12345"
		if header == "Host" {
			req.Host = "public.example.org"
		} else {
			req.Header.Set(header, "synthetic")
		}
		out := httptest.NewRecorder()
		s.Handler().ServeHTTP(out, req)
		if out.Code != http.StatusForbidden {
			t.Fatal("local mode accepted proxy marker")
		}
	}
	if _, err := os.Stat(filepath.Join(s.Store.(storage.File).Dir, "state.json")); !os.IsNotExist(err) {
		t.Fatal("proxy refusal wrote state")
	}
}

// Exercise NewHTTP's real cloning path against a proxy that offers both HTTP/2 and HTTP/1.1.
// A successful TLS handshake alone does not mean the transport can read the selected protocol.
func TestHostedHTTP2Negotiation(t *testing.T) {
	old := ApprovedOrigin
	ApprovedOrigin = "https://example.com"
	defer func() { ApprovedOrigin = old }()
	server := httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.ProtoMajor != 2 || r.Method != http.MethodPost || r.URL.Path != "/v2" {
			t.Error("expected a v2 POST over HTTP/2")
		}
		w.Header().Set("Content-Type", "application/json")
		json.NewEncoder(w).Encode(Response{Closed: true})
	}))
	server.EnableHTTP2 = true
	server.StartTLS()
	defer server.Close()

	h := NewHTTP()
	tr := h.Client.Transport.(*http.Transport)
	tr.TLSClientConfig = server.Client().Transport.(*http.Transport).TLSClientConfig.Clone()
	tr.DialContext = func(ctx context.Context, network, addr string) (net.Conn, error) {
		return (&net.Dialer{}).DialContext(ctx, network, server.Listener.Addr().String())
	}
	got, err := h.Call(t.Context(), ApprovedOrigin, Request{Version: 2, Op: "poll"})
	if err != nil || !got.Closed {
		t.Fatalf("hosted response unreadable: %v", err)
	}
}
