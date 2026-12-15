package relay

import (
	"context"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"sync/atomic"
	"testing"
)

// ProxyFromEnvironment reads process-wide settings once. Give these settings
// a private process so other tests neither affect nor inherit the proxy.
func TestGuestProxy(t *testing.T) {
	if os.Getenv("HILLTOP_TEST_PROXY_CHILD") != "yes" {
		cmd := exec.CommandContext(t.Context(), os.Args[0], "-test.run=^TestGuestProxy$")
		cmd.Env = append(os.Environ(), "HILLTOP_TEST_PROXY_CHILD=yes")
		if b, err := cmd.CombinedOutput(); err != nil {
			t.Fatalf("guest proxy: %v: %s", err, b)
		}
		return
	}
	old := ApprovedOrigin
	t.Cleanup(func() { ApprovedOrigin = old })
	ApprovedOrigin = "https://example.com"
	var connects, checks, posts atomic.Int32
	mailbox := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.TLS == nil || r.Host != "example.com" {
			t.Error("unexpected origin")
		}
		switch r.Method + " " + r.URL.Path {
		case "GET /health":
			checks.Add(1)
			io.WriteString(w, `{"ok":true}`)
		case "POST /v2":
			posts.Add(1)
			io.WriteString(w, `{"closed":true}`)
		default:
			t.Error("unexpected request")
			http.Error(w, "unexpected", 400)
		}
	}))
	defer mailbox.Close()
	// The test can only reach the local fixture. No target is taken from input.
	proxy := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodConnect || r.Host != "example.com:443" {
			t.Error("unexpected CONNECT")
			http.Error(w, "unexpected", 400)
			return
		}
		connects.Add(1)
		dst, err := net.Dial("tcp", mailbox.Listener.Addr().String())
		if err != nil {
			t.Error(err)
			return
		}
		defer dst.Close()
		src, buf, err := w.(http.Hijacker).Hijack()
		if err != nil {
			t.Error(err)
			return
		}
		defer src.Close()
		io.WriteString(src, "HTTP/1.1 200 Connection Established\r\n\r\n")
		go func() { io.Copy(dst, buf); dst.Close() }()
		io.Copy(src, dst)
	}))
	defer proxy.Close()
	t.Setenv("HTTPS_PROXY", proxy.URL)
	t.Setenv("NO_PROXY", "")
	t.Setenv("no_proxy", "")
	h := NewProxiedGuestHTTP()
	tr := h.Client.Transport.(*http.Transport)
	tr.TLSClientConfig = mailbox.Client().Transport.(*http.Transport).TLSClientConfig.Clone()
	tr.DialContext = func(ctx context.Context, network, address string) (net.Conn, error) {
		if address != proxy.Listener.Addr().String() {
			t.Error("unexpected direct connection")
			return nil, net.ErrClosed
		}
		return (&net.Dialer{}).DialContext(ctx, network, address)
	}
	defer h.httpClient().CloseIdleConnections()
	if err := h.CheckMailbox(t.Context()); err != nil {
		t.Fatal(err)
	}
	got, err := h.Call(t.Context(), ApprovedOrigin, Request{Version: 2, Op: "poll"})
	if err != nil || !got.Closed {
		t.Fatal("hosted guest POST did not reach fixture")
	}
	if _, err = h.Call(t.Context(), ApprovedOrigin, Request{Version: 2, Op: "create", Grant: "synthetic"}); err == nil {
		t.Fatal("allowed sender grant on guest connection")
	}
	if connects.Load() == 0 || checks.Load() != 1 || posts.Load() != 1 {
		t.Fatal("wrong proxy traffic")
	}
	local := httptest.NewRequest("GET", "http://127.0.0.1:1234/", nil)
	if u, err := guestProxyURL(local); u != nil || err != nil {
		t.Fatal("loopback proxy")
	}
}
