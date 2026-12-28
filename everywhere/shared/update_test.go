package shared

import (
	"context"
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestUpdaterDownloadsAndVerifies(t *testing.T) {
	public, private, _ := ed25519.GenerateKey(nil)
	key := base64.StdEncoding.EncodeToString(public)
	payload := []byte("fake signed apk bytes")
	sum := sha256.Sum256(payload)
	hexSum := hex.EncodeToString(sum[:])

	var offerBody []byte
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/newest.json":
			w.Write(offerBody)
		case "/Hilltop-0.17.0.apk":
			w.Write(payload)
		default:
			http.NotFound(w, r)
		}
	}))
	defer srv.Close()

	signOffer := func(version, url, sha string) []byte {
		signed, _ := json.Marshal(Offer{Version: version, URL: url, SHA256: sha})
		sig := base64.StdEncoding.EncodeToString(ed25519.Sign(private, signed))
		b, _ := json.Marshal(map[string]string{"signed": string(signed), "signature": sig})
		return b
	}
	offerBody = signOffer("0.17.0", srv.URL+"/Hilltop-0.17.0.apk", hexSum)

	dir := filepath.Join(t.TempDir(), "update")
	var states []Update
	u := &Updater{
		Enabled:  func() bool { return true },
		Version:  func() string { return "0.16.3" },
		Key:      func() string { return key },
		Newest:   func() string { return srv.URL + "/newest.json" },
		Folder:   func() string { return dir },
		FileName: func(v string) string { return "Hilltop-" + v + ".apk" },
		Emit:     func(st Update) { states = append(states, st) },
	}

	u.Check(context.Background())
	if got := u.State(); got != (Update{State: "ready", Version: "0.17.0"}) {
		t.Fatalf("state: %+v", got)
	}
	if u.Path() != filepath.Join(dir, "Hilltop-0.17.0.apk") {
		t.Fatalf("path: %q", u.Path())
	}
	if len(states) < 3 || states[0].State != "checking" || states[1].State != "downloading" || states[len(states)-1].State != "ready" {
		t.Fatalf("states: %+v", states)
	}

	// Wrong checksum is refused.
	offerBody = signOffer("0.18.0", srv.URL+"/Hilltop-0.17.0.apk", strings.Repeat("0", 64))
	u2 := &Updater{
		Enabled:  func() bool { return true },
		Version:  func() string { return "0.17.0" },
		Key:      func() string { return key },
		Newest:   func() string { return srv.URL + "/newest.json" },
		Folder:   func() string { return filepath.Join(t.TempDir(), "bad") },
		FileName: func(v string) string { return "Hilltop-" + v + ".apk" },
	}
	u2.Check(context.Background())
	if u2.State().State != "failed" || u2.Path() != "" {
		t.Fatalf("expected failure for wrong sha256: %+v %q", u2.State(), u2.Path())
	}

	// Already on the offered version cleans up the old download.
	offerBody = signOffer("0.17.0", srv.URL+"/Hilltop-0.17.0.apk", hexSum)
	u.Version = func() string { return "0.17.0" }
	u.Check(context.Background())
	if u.State().State != "current" || u.Path() != "" {
		t.Fatalf("expected current: %+v %q", u.State(), u.Path())
	}
	if _, err := os.Stat(dir); !os.IsNotExist(err) {
		t.Fatalf("expected update folder removed, err=%v", err)
	}
}
