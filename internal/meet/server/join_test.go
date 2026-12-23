package server

import (
	"crypto/sha256"
	"encoding/base64"
	"io"
	"net/http"
	"regexp"
	"strings"
	"testing"
)

// page asks for a path the way a browser would and returns the answer whole.
func (w *world) page(method, path string, header map[string]string) (*http.Response, string) {
	w.t.Helper()
	req, err := http.NewRequest(method, w.url+path, nil)
	if err != nil {
		w.t.Fatal(err)
	}
	for k, v := range header {
		req.Header.Set(k, v)
	}
	// A redirect is an answer here, not something to follow.
	res, err := http.DefaultTransport.RoundTrip(req)
	if err != nil {
		w.t.Fatal(err)
	}
	defer res.Body.Close()
	b, err := io.ReadAll(res.Body)
	if err != nil {
		w.t.Fatal(err)
	}
	return res, string(b)
}

// Everyone gets the same page, whatever they send along and whether or not the
// server is closed.
func TestJoinPageIsTheSameForEveryone(t *testing.T) {
	w := newWorld(t)
	_, want := w.page("GET", "/join", nil)
	if !strings.Contains(want, "Open in Hilltop") {
		t.Fatalf("not the join page: %q", want)
	}
	for _, closed := range []bool{false, true} {
		w.s.Closed = closed
		for _, c := range []struct {
			path   string
			header map[string]string
		}{
			{"/join", nil},
			{"/join/", nil},
			{"/join?from=robin", nil},
			{"/join/?from=robin", nil},
			{"/join", map[string]string{"Referer": "https://example.com/robin"}},
		} {
			res, body := w.page("GET", c.path, c.header)
			if res.StatusCode != http.StatusOK || body != want {
				t.Fatalf("closed %v, %s %v: %d, same page %v", closed, c.path, c.header, res.StatusCode, body == want)
			}
			for k, v := range map[string]string{
				"Content-Type":           "text/html; charset=utf-8",
				"Cache-Control":          "no-store",
				"Referrer-Policy":        "no-referrer",
				"X-Frame-Options":        "DENY",
				"X-Content-Type-Options": "nosniff",
			} {
				if got := res.Header.Get(k); got != v {
					t.Fatalf("%s: %s is %q, want %q", c.path, k, got, v)
				}
			}
			if res.Header.Get("Content-Security-Policy") == "" || len(res.Cookies()) != 0 {
				t.Fatalf("%s: policy %q, cookies %v", c.path, res.Header.Get("Content-Security-Policy"), res.Cookies())
			}
		}
	}
}

// The policy allows the page's own script and style by their hashes. If they
// differed, a browser would refuse the script and nobody could open their link.
func TestJoinPagePolicyMatchesThePage(t *testing.T) {
	w := newWorld(t)
	res, body := w.page("GET", "/join", nil)
	hash := func(tag string) string {
		found := regexp.MustCompile(`(?s)<`+tag+`\b[^>]*>(.*?)</`+tag+`>`).FindAllStringSubmatch(body, -1)
		if len(found) != 1 || strings.TrimSpace(found[0][1]) == "" {
			t.Fatalf("want one inline %s, got %d", tag, len(found))
		}
		sum := sha256.Sum256([]byte(found[0][1]))
		return "'sha256-" + base64.StdEncoding.EncodeToString(sum[:]) + "'"
	}
	want := "default-src 'none'; script-src " + hash("script") + "; style-src " + hash("style") + "; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"
	if got := res.Header.Get("Content-Security-Policy"); got != want {
		t.Fatalf("policy is\n%s\nwant\n%s", got, want)
	}
	// The hashes don't cover these, and a browser reads \r\n as \n before it hashes.
	if found := regexp.MustCompile(`(?i)\s(style|on[a-z]+)\s*=\s*["']|javascript:|\r`).FindString(body); found != "" {
		t.Fatalf("the policy would refuse %q", found)
	}
}

// The page asks nobody for anything and keeps nothing.
func TestJoinPageKeepsTheSecretToItself(t *testing.T) {
	w := newWorld(t)
	_, body := w.page("GET", "/join", nil)
	for _, bad := range []string{"<script src", "<link", "<img", "<iframe", "<form", "@import", "url(", "fetch(", "XMLHttpRequest", "sendBeacon", "WebSocket", "EventSource", "localStorage", "sessionStorage", "indexedDB", "document.cookie"} {
		if strings.Contains(body, bad) {
			t.Errorf("the page has %q", bad)
		}
	}
	// Where the README sends people to get the app. It is a link to press, and nothing loads from it.
	allowed := map[string]bool{"https://hilltop.opentangle.com/": true}
	for _, u := range regexp.MustCompile(`https?://[^\s"'<>]*`).FindAllString(body, -1) {
		if !allowed[u] {
			t.Errorf("the page mentions %s", u)
		}
	}
	// Following it tells that site nothing about where the visitor came from.
	if !strings.Contains(body, `href="https://hilltop.opentangle.com/" target="_blank" rel="noopener noreferrer"`) {
		t.Error("the link to get the app doesn't say noreferrer")
	}
}

// Only reading the page is served, and only at its own address.
func TestJoinPageServesNothingElse(t *testing.T) {
	w := newWorld(t)
	for _, method := range []string{"POST", "PUT", "DELETE"} {
		for _, path := range []string{"/join", "/join/"} {
			if res, _ := w.page(method, path, nil); res.StatusCode != http.StatusMethodNotAllowed {
				t.Errorf("%s %s got %d, want 405", method, path, res.StatusCode)
			}
		}
	}
	for _, path := range []string{"/", "/join/more", "/joined"} {
		if res, _ := w.page("GET", path, nil); res.StatusCode != http.StatusNotFound {
			t.Errorf("GET %s got %d, want 404", path, res.StatusCode)
		}
	}
}
