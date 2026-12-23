package server

import (
	"crypto/sha256"
	_ "embed"
	"encoding/base64"
	"net/http"
	"strings"
)

// joinHTML is what a browser shows for a link to this server. It is the same
// for everyone. The secret is after the #, which a browser never sends here.
//
//go:embed join.html
var joinHTML string

// joinPolicy lets the page run its own script and style and load nothing.
// The hashes come from the page itself, so the two always agree.
var joinPolicy = "default-src 'none'; script-src " + inlineHash("script") + "; style-src " + inlineHash("style") +
	"; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"

// inlineHash is the policy source for the page's one inline element of a kind.
func inlineHash(tag string) string {
	_, rest, _ := strings.Cut(joinHTML, "<"+tag+">")
	text, _, _ := strings.Cut(rest, "</"+tag+">")
	sum := sha256.Sum256([]byte(text))
	return "'sha256-" + base64.StdEncoding.EncodeToString(sum[:]) + "'"
}

func joinPage(w http.ResponseWriter, _ *http.Request) {
	h := w.Header()
	h.Set("Content-Type", "text/html; charset=utf-8")
	h.Set("Content-Security-Policy", joinPolicy)
	h.Set("Referrer-Policy", "no-referrer")
	h.Set("X-Frame-Options", "DENY")
	h.Set("X-Content-Type-Options", "nosniff")
	w.Write([]byte(joinHTML))
}
