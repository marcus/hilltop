package server

import (
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"io"
	"log"
	"math/big"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/meet/proto"
)

// apple stands in for Apple's push service and keeps what it was sent.
type apple struct {
	t      *testing.T
	apns   *APNs
	mu     sync.Mutex
	got    []applePush
	answer func(n int, p applePush) (int, string) // nil accepts everything
	more   chan struct{}
}

type applePush struct {
	token, proto string
	header       http.Header
	body         string
}

func (p applePush) tag() string {
	var b struct{ T string }
	json.Unmarshal([]byte(p.body), &b)
	return b.T
}

func testP8(t *testing.T) (string, *ecdsa.PrivateKey) {
	t.Helper()
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	der, _ := x509.MarshalPKCS8PrivateKey(key)
	return string(pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: der})), key
}

func newApple(t *testing.T) *apple {
	t.Helper()
	a := &apple{t: t, more: make(chan struct{}, 10000)}
	hs := httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		b, _ := io.ReadAll(r.Body)
		p := applePush{strings.TrimPrefix(r.URL.Path, "/3/device/"), r.Proto, r.Header.Clone(), string(b)}
		a.mu.Lock()
		a.got = append(a.got, p)
		n, answer := len(a.got), a.answer
		a.mu.Unlock()
		a.more <- struct{}{}
		status, reason := 200, ""
		if answer != nil {
			status, reason = answer(n, p)
		}
		w.Header().Set("apns-id", "sample-id")
		w.WriteHeader(status)
		if reason != "" {
			json.NewEncoder(w).Encode(map[string]string{"reason": reason})
		}
	}))
	hs.EnableHTTP2 = true
	hs.StartTLS()
	t.Cleanup(hs.Close)
	text, _ := testP8(t)
	key, err := parseAPNsKey([]byte(text), "KEY1234567", "TEAM123456")
	if err != nil {
		t.Fatal(err)
	}
	a.apns = newAPNs("test.hilltop")
	a.apns.http = hs.Client()
	a.apns.RetryDelay = time.Millisecond
	for _, env := range []string{proto.PushProduction, proto.PushSandbox} {
		a.apns.endpoints[env] = &apnsEndpoint{url: hs.URL, key: key}
	}
	return a
}

func (a *apple) pushes() []applePush {
	a.mu.Lock()
	defer a.mu.Unlock()
	return append([]applePush(nil), a.got...)
}

func (a *apple) tokens() map[string]int {
	out := map[string]int{}
	for _, p := range a.pushes() {
		out[p.token]++
	}
	return out
}

func (a *apple) reset(answer func(int, applePush) (int, string)) {
	a.mu.Lock()
	defer a.mu.Unlock()
	a.got, a.answer = nil, answer
}

// keepLog collects what the server logs while the test runs.
func keepLog(t *testing.T) func() string {
	var mu sync.Mutex
	var b bytes.Buffer
	old := log.Writer()
	log.SetOutput(writer(func(p []byte) (int, error) { mu.Lock(); defer mu.Unlock(); return b.Write(p) }))
	t.Cleanup(func() { log.SetOutput(old) })
	return func() string { mu.Lock(); defer mu.Unlock(); return b.String() }
}

type writer func([]byte) (int, error)

func (w writer) Write(p []byte) (int, error) { return w(p) }

func clearAPNsEnv(t *testing.T) {
	for _, k := range []string{EnvAPNsSandboxKey, EnvAPNsSandboxKeyID, EnvAPNsProductionKey, EnvAPNsProductionKeyID, EnvAppleTeamID, EnvAPNsTopic} {
		t.Setenv(k, "")
	}
}

func TestAPNsFromEnv(t *testing.T) {
	dir := t.TempDir()
	text, _ := testP8(t)
	write := func(name, content string) string {
		p := filepath.Join(dir, name)
		if err := os.WriteFile(p, []byte(content), 0600); err != nil {
			t.Fatal(err)
		}
		return p
	}
	named, plain := write("AuthKey_ABC123DEFG.p8", text), write("push.p8", text)
	p384, _ := ecdsa.GenerateKey(elliptic.P384(), rand.Reader)
	der, _ := x509.MarshalPKCS8PrivateKey(p384)
	wrongCurve := write("AuthKey_CURVE.p8", string(pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: der})))
	rsaKey, _ := rsa.GenerateKey(rand.Reader, 2048)
	der, _ = x509.MarshalPKCS8PrivateKey(rsaKey)
	wrongKind := write("AuthKey_RSA.p8", string(pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: der})))
	junk := write("AuthKey_JUNK.p8", "SECRETJUNK")

	for name, tc := range map[string]struct {
		env  map[string]string
		want string // in the error, or the environments when it works
		ok   bool
	}{
		"nothing":         {nil, "", true},
		"id in the name":  {map[string]string{EnvAPNsProductionKey: named, EnvAppleTeamID: "TEAM"}, "production", true},
		"both":            {map[string]string{EnvAPNsProductionKey: named, EnvAPNsSandboxKey: plain, EnvAPNsSandboxKeyID: "SAND", EnvAppleTeamID: "TEAM"}, "production sandbox", true},
		"no team":         {map[string]string{EnvAPNsSandboxKey: named}, EnvAppleTeamID, false},
		"team alone":      {map[string]string{EnvAppleTeamID: "TEAM"}, EnvAPNsProductionKey, false},
		"id alone":        {map[string]string{EnvAPNsSandboxKeyID: "SAND", EnvAppleTeamID: "TEAM"}, EnvAPNsSandboxKey, false},
		"unnamed":         {map[string]string{EnvAPNsSandboxKey: plain, EnvAppleTeamID: "TEAM"}, EnvAPNsSandboxKeyID, false},
		"junk":            {map[string]string{EnvAPNsSandboxKey: junk, EnvAppleTeamID: "TEAM"}, "P-256", false},
		"wrong curve":     {map[string]string{EnvAPNsSandboxKey: wrongCurve, EnvAppleTeamID: "TEAM"}, "P-256", false},
		"wrong kind":      {map[string]string{EnvAPNsSandboxKey: wrongKind, EnvAppleTeamID: "TEAM"}, "P-256", false},
		"pasted for path": {map[string]string{EnvAPNsSandboxKey: text, EnvAppleTeamID: "TEAM"}, EnvAPNsSandboxKey, false},
	} {
		t.Run(name, func(t *testing.T) {
			clearAPNsEnv(t)
			for k, v := range tc.env {
				t.Setenv(k, v)
			}
			a, err := APNsFromEnv()
			if !tc.ok {
				if err == nil || !strings.Contains(err.Error(), tc.want) {
					t.Fatalf("error %v, want one naming %q", err, tc.want)
				}
				for _, secret := range append(strings.Split(strings.TrimSpace(text), "\n")[1:2], "SECRETJUNK") {
					if strings.Contains(err.Error(), secret) {
						t.Fatalf("the error holds the key: %v", err)
					}
				}
				return
			}
			if err != nil {
				t.Fatal(err)
			}
			if tc.want == "" {
				if a != nil {
					t.Fatal("push is on with nothing set")
				}
				return
			}
			if got := strings.Join(a.Environments(), " "); got != tc.want || a.topic != defaultAPNsTopic {
				t.Fatalf("environments %q, topic %q", got, a.topic)
			}
			if name == "id in the name" && a.endpoints["production"].key.id != "ABC123DEFG" {
				t.Fatal("the key ID was not taken from the file name")
			}
		})
	}
}

func TestProviderTokenSignatureAndLife(t *testing.T) {
	text, private := testP8(t)
	key, err := parseAPNsKey([]byte(text), "KEY1234567", "TEAM123456")
	if err != nil {
		t.Fatal(err)
	}
	e := &apnsEndpoint{key: key}
	start := time.Unix(1_800_000_000, 0)
	bearer := func(at time.Time) string {
		s, err := e.bearer(at)
		if err != nil {
			t.Fatal(err)
		}
		return s
	}
	first := bearer(start)
	parts := strings.Split(first, ".")
	header, _ := base64.RawURLEncoding.DecodeString(parts[0])
	claims, _ := base64.RawURLEncoding.DecodeString(parts[1])
	sig, _ := base64.RawURLEncoding.DecodeString(parts[2])
	if string(header) != `{"alg":"ES256","kid":"KEY1234567"}` || string(claims) != `{"iat":1800000000,"iss":"TEAM123456"}` {
		t.Fatalf("token says %s %s", header, claims)
	}
	sum := sha256.Sum256([]byte(parts[0] + "." + parts[1]))
	if len(sig) != 64 || !ecdsa.Verify(&private.PublicKey, sum[:], new(big.Int).SetBytes(sig[:32]), new(big.Int).SetBytes(sig[32:])) {
		t.Fatal("the signature does not verify")
	}
	if bearer(start.Add(50*time.Minute-time.Second)) != first {
		t.Fatal("a token was not reused for 50 minutes")
	}
	second := bearer(start.Add(50 * time.Minute))
	if second == first {
		t.Fatal("a token was used past 50 minutes")
	}
	if bearer(start) == second {
		t.Fatal("a token from the future was used after the clock went back")
	}
}

func TestPushRequestsSayNothing(t *testing.T) {
	a := newApple(t)
	tag, token := cryptokit.ID(), cryptokit.Token()
	for _, p := range []Push{
		{token, proto.PushSandbox, tag, false},
		{token, proto.PushSandbox, "", true},
		{token, proto.PushSandbox, tag, true},
	} {
		if d := a.apns.Send(context.Background(), p); d.Outcome != PushSent || d.APNsID != "sample-id" {
			t.Fatalf("delivery %+v", d)
		}
	}
	got := a.pushes()
	want := []map[string]any{
		{"aps": map[string]any{"alert": map[string]any{"body": "New message"}, "mutable-content": 1.0}, "t": tag},
		{"aps": map[string]any{"content-available": 1.0}, "sync": "read"},
		{"aps": map[string]any{"content-available": 1.0}, "sync": "chat", "t": tag},
	}
	kinds, priorities := []string{"alert", "background", "background"}, []string{"10", "5", "5"}
	for i, p := range got {
		var body map[string]any
		json.Unmarshal([]byte(p.body), &body)
		if !reflect.DeepEqual(body, want[i]) {
			t.Errorf("payload %s", p.body)
		}
		if p.proto != "HTTP/2.0" || p.token != token || p.header.Get("apns-topic") != "test.hilltop" || p.header.Get("apns-push-type") != kinds[i] ||
			p.header.Get("apns-priority") != priorities[i] || !strings.HasPrefix(p.header.Get("authorization"), "bearer ") {
			t.Errorf("request %s %v", p.proto, p.header)
		}
		if len(p.header.Values("apns-collapse-id")) != 0 {
			t.Error("a collapse ID would replace a notification someone wanted")
		}
	}
}

func TestPushAnswers(t *testing.T) {
	a := newApple(t)
	for _, tc := range []struct {
		name    string
		answers []int
		reason  string
		want    string
		sent    int
	}{
		{"gone", []int{410}, "Unregistered", PushDead, 1},
		{"bad address", []int{400}, "BadDeviceToken", PushDead, 1},
		{"other refusal", []int{400}, "BadTopic", PushFailed, 1},
		{"busy then fine", []int{503, 200}, "ServiceUnavailable", PushSent, 2},
		{"too many then fine", []int{429, 200}, "TooManyRequests", PushSent, 2},
		{"still broken", []int{500, 500, 200}, "InternalServerError", PushFailed, 2},
		{"expired token", []int{403, 200}, "ExpiredProviderToken", PushSent, 2},
		{"expired for good", []int{403, 403, 200}, "ExpiredProviderToken", PushFailed, 2},
	} {
		a.reset(func(n int, _ applePush) (int, string) {
			if s := tc.answers[n-1]; s != 200 {
				return s, tc.reason
			}
			return 200, ""
		})
		d := a.apns.Send(context.Background(), Push{Token: cryptokit.Token(), Environment: proto.PushProduction, Tag: cryptokit.ID()})
		got := a.pushes()
		if d.Outcome != tc.want || len(got) != tc.sent {
			t.Errorf("%s: %+v after %d requests", tc.name, d, len(got))
		}
		if tc.name == "expired token" && got[0].header.Get("authorization") == got[1].header.Get("authorization") {
			t.Error("the expired provider token was sent again")
		}
	}
	delete(a.apns.endpoints, proto.PushSandbox)
	if d := a.apns.Send(context.Background(), Push{Token: cryptokit.Token(), Environment: proto.PushSandbox}); d.Outcome != PushNoKey {
		t.Errorf("without a key: %+v", d)
	}
}

func TestPushErrorsNeverHoldTheAddress(t *testing.T) {
	a := newApple(t)
	token := cryptokit.Token()
	a.reset(func(int, applePush) (int, string) { return 400, "no " + token })
	check := func(d Delivery) {
		t.Helper()
		b, _ := json.Marshal(d)
		if d.Outcome != PushFailed || d.Reason == "" || strings.Contains(string(b), token) {
			t.Errorf("delivery %s", b)
		}
	}
	p := Push{Token: token, Environment: proto.PushSandbox}
	check(a.apns.Send(context.Background(), p))
	a.apns.endpoints[proto.PushSandbox].url = "https://127.0.0.1:1"
	check(a.apns.Send(context.Background(), p))
	a.apns.endpoints[proto.PushSandbox].url = "invalid://local"
	check(a.apns.Send(context.Background(), p))
}
