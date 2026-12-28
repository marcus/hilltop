package server

import (
	"context"
	"crypto"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/meet/proto"
)

// google stands in for Google's OAuth2 token endpoint and FCM HTTP v1 API.
type google struct {
	t           *testing.T
	fcm         *FCM
	private     *rsa.PrivateKey
	mu          sync.Mutex
	got         []googlePush
	tokenReqs   []url.Values
	tokenAnswer func(n int, form url.Values) (int, any)
	answer      func(n int, p googlePush) (int, any)
	tokenSeq    atomic.Int32
	more        chan struct{}
}

type googlePush struct {
	path   string
	header http.Header
	body   string
	token  string
	data   map[string]string
	prio   string
}

func testServiceAccount(t *testing.T, project string, pkcs1 bool) (string, *rsa.PrivateKey) {
	t.Helper()
	key, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	var block *pem.Block
	if pkcs1 {
		block = &pem.Block{Type: "RSA PRIVATE KEY", Bytes: x509.MarshalPKCS1PrivateKey(key)}
	} else {
		der, _ := x509.MarshalPKCS8PrivateKey(key)
		block = &pem.Block{Type: "PRIVATE KEY", Bytes: der}
	}
	b, _ := json.Marshal(map[string]string{
		"type":           "service_account",
		"project_id":     project,
		"private_key_id": "key-id-123",
		"private_key":    string(pem.EncodeToMemory(block)),
		"client_email":   "hilltop@" + project + ".iam.gserviceaccount.com",
	})
	return string(b), key
}

func newGoogle(t *testing.T) *google {
	t.Helper()
	g := &google{t: t, more: make(chan struct{}, 10000)}
	hs := httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		b, _ := io.ReadAll(r.Body)
		if r.URL.Path == "/token" {
			form, _ := url.ParseQuery(string(b))
			g.mu.Lock()
			g.tokenReqs = append(g.tokenReqs, form)
			n, ans := len(g.tokenReqs), g.tokenAnswer
			g.mu.Unlock()
			if ans != nil {
				st, resp := ans(n, form)
				w.WriteHeader(st)
				json.NewEncoder(w).Encode(resp)
				return
			}
			seq := g.tokenSeq.Add(1)
			json.NewEncoder(w).Encode(map[string]any{
				"access_token": fmt.Sprintf("ya29.test-token-%d", seq),
				"expires_in":   3600,
				"token_type":   "Bearer",
			})
			return
		}
		var parsed struct {
			Message struct {
				Token   string            `json:"token"`
				Data    map[string]string `json:"data"`
				Android struct {
					Priority string `json:"priority"`
				} `json:"android"`
			} `json:"message"`
		}
		json.Unmarshal(b, &parsed)
		p := googlePush{
			path:   r.URL.Path,
			header: r.Header.Clone(),
			body:   string(b),
			token:  parsed.Message.Token,
			data:   parsed.Message.Data,
			prio:   parsed.Message.Android.Priority,
		}
		g.mu.Lock()
		g.got = append(g.got, p)
		n, ans := len(g.got), g.answer
		g.mu.Unlock()
		g.more <- struct{}{}
		if ans != nil {
			st, resp := ans(n, p)
			w.WriteHeader(st)
			if resp != nil {
				json.NewEncoder(w).Encode(resp)
			}
			return
		}
		json.NewEncoder(w).Encode(map[string]string{"name": fmt.Sprintf("projects/tiny-kart/messages/0:%d", n)})
	}))
	hs.EnableHTTP2 = true
	hs.StartTLS()
	t.Cleanup(hs.Close)
	sa, priv := testServiceAccount(t, "tiny-kart", false)
	key, err := parseFCMKey([]byte(sa))
	if err != nil {
		t.Fatal(err)
	}
	g.private = priv
	g.fcm = newFCM(key)
	g.fcm.baseURL = hs.URL
	g.fcm.tokenURL = hs.URL + "/token"
	g.fcm.http = hs.Client()
	g.fcm.RetryDelay = time.Millisecond
	return g
}

func (g *google) pushes() []googlePush {
	g.mu.Lock()
	defer g.mu.Unlock()
	return append([]googlePush(nil), g.got...)
}

func (g *google) reset(ans func(int, googlePush) (int, any)) {
	g.mu.Lock()
	defer g.mu.Unlock()
	g.got, g.answer = nil, ans
}

func fcmErrBody(code int, status, msg, fcmCode string, badField string) map[string]any {
	var details []map[string]any
	if fcmCode != "" {
		details = append(details, map[string]any{
			"@type":     "type.googleapis.com/google.firebase.fcm.v1.FcmError",
			"errorCode": fcmCode,
		})
	}
	if badField != "" {
		details = append(details, map[string]any{
			"@type":           "type.googleapis.com/google.rpc.BadRequest",
			"fieldViolations": []map[string]string{{"field": badField, "description": "invalid"}},
		})
	}
	return map[string]any{
		"error": map[string]any{
			"code":    code,
			"message": msg,
			"status":  status,
			"details": details,
		},
	}
}

func TestFCMFromEnv(t *testing.T) {
	dir := t.TempDir()
	write := func(name, content string) string {
		p := filepath.Join(dir, name)
		if err := os.WriteFile(p, []byte(content), 0600); err != nil {
			t.Fatal(err)
		}
		return p
	}
	good, _ := testServiceAccount(t, "tiny-kart-42", false)
	goodPKCS1, _ := testServiceAccount(t, "tiny-kart-1", true)
	p256, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	der, _ := x509.MarshalPKCS8PrivateKey(p256)
	ecKey := pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: der})
	wrongKey, _ := json.Marshal(map[string]string{
		"type": "service_account", "project_id": "tiny-kart", "client_email": "a@b.iam.gserviceaccount.com", "private_key": string(ecKey),
	})
	badProject, _ := json.Marshal(map[string]string{
		"type": "service_account", "project_id": "../evil", "client_email": "a@b.iam.gserviceaccount.com", "private_key": "SECRETKEY",
	})
	wrongType, _ := json.Marshal(map[string]string{
		"type": "authorized_user", "project_id": "tiny-kart", "client_email": "a@b.iam.gserviceaccount.com", "private_key": "SECRETKEY",
	})
	goodPath := write("sa.json", good)
	pkcs1Path := write("sa-pkcs1.json", goodPKCS1)
	ecPath := write("ec.json", string(wrongKey))
	badProjPath := write("badproj.json", string(badProject))
	wrongTypePath := write("wrongtype.json", string(wrongType))
	junkPath := write("junk.json", "NOTJSON_SECRETJUNK")

	for name, tc := range map[string]struct {
		val  string
		want string
		ok   bool
	}{
		"unset":           {"", "", true},
		"pkcs8":           {goodPath, "fcm, android (project tiny-kart-42)", true},
		"pkcs1":           {pkcs1Path, "fcm, android (project tiny-kart-1)", true},
		"missing file":    {filepath.Join(dir, "missing.json"), EnvFCMKey, false},
		"pasted json":     {good, EnvFCMKey, false},
		"junk":            {junkPath, "JSON", false},
		"wrong type":      {wrongTypePath, "service account", false},
		"bad project":     {badProjPath, "project_id", false},
		"ecdsa key":       {ecPath, "RSA", false},
	} {
		t.Run(name, func(t *testing.T) {
			t.Setenv(EnvFCMKey, tc.val)
			f, err := FCMFromEnv()
			if !tc.ok {
				if err == nil || !strings.Contains(err.Error(), tc.want) {
					t.Fatalf("error %v, want one naming %q", err, tc.want)
				}
				for _, secret := range []string{"PRIVATE KEY", "SECRETKEY", "SECRETJUNK"} {
					if strings.Contains(err.Error(), secret) {
						t.Fatalf("the error holds a secret: %v", err)
					}
				}
				return
			}
			if err != nil {
				t.Fatal(err)
			}
			if tc.want == "" {
				if f != nil {
					t.Fatal("fcm is on with nothing set")
				}
				return
			}
			if f.Describe() != tc.want || !reflect.DeepEqual(f.Environments(), []string{proto.PushAndroid}) {
				t.Fatalf("got %q %v", f.Describe(), f.Environments())
			}
		})
	}
}

func TestFCMTokenAssertionAndCache(t *testing.T) {
	g := newGoogle(t)
	now := time.Unix(1_800_000_000, 0)
	g.fcm.now = func() time.Time { return now }

	first, _, reason := g.fcm.bearer(context.Background())
	if reason != "" || first != "ya29.test-token-1" {
		t.Fatalf("first token: %q %q", first, reason)
	}
	if len(g.tokenReqs) != 1 {
		t.Fatalf("token requests: %d", len(g.tokenReqs))
	}
	form := g.tokenReqs[0]
	if form.Get("grant_type") != fcmGrantType {
		t.Fatalf("grant_type: %q", form.Get("grant_type"))
	}
	parts := strings.Split(form.Get("assertion"), ".")
	if len(parts) != 3 {
		t.Fatalf("assertion parts: %d", len(parts))
	}
	hdrBytes, _ := base64.RawURLEncoding.DecodeString(parts[0])
	claimBytes, _ := base64.RawURLEncoding.DecodeString(parts[1])
	sig, _ := base64.RawURLEncoding.DecodeString(parts[2])
	var hdr map[string]string
	var claims map[string]any
	json.Unmarshal(hdrBytes, &hdr)
	json.Unmarshal(claimBytes, &claims)
	if hdr["alg"] != "RS256" || hdr["typ"] != "JWT" || hdr["kid"] != "key-id-123" {
		t.Fatalf("header: %v", hdr)
	}
	if claims["iss"] != "hilltop@tiny-kart.iam.gserviceaccount.com" || claims["scope"] != fcmScope ||
		claims["aud"] != g.fcm.tokenURL || claims["iat"] != float64(now.Unix()) || claims["exp"] != float64(now.Add(time.Hour).Unix()) {
		t.Fatalf("claims: %v", claims)
	}
	sum := sha256.Sum256([]byte(parts[0] + "." + parts[1]))
	if err := rsa.VerifyPKCS1v15(&g.private.PublicKey, crypto.SHA256, sum[:], sig); err != nil {
		t.Fatalf("signature did not verify: %v", err)
	}

	// Cached for 50 minutes, replaced after expiry or if clock moves backwards.
	now = now.Add(49 * time.Minute)
	if tok, _, _ := g.fcm.bearer(context.Background()); tok != first {
		t.Fatal("cached token was not reused")
	}
	now = now.Add(2 * time.Minute)
	second, _, _ := g.fcm.bearer(context.Background())
	if second == first {
		t.Fatal("expired token was reused")
	}
	now = time.Unix(1_799_999_000, 0)
	if third, _, _ := g.fcm.bearer(context.Background()); third == second {
		t.Fatal("token from the future was reused after clock jump")
	}
}

func TestFCMRequestsSayNothing(t *testing.T) {
	g := newGoogle(t)
	tag := cryptokit.ID()
	token := "dK3xAbC123:APA91bE-fG_hI0123456789MixedCase"
	for _, p := range []Push{
		{token, proto.PushAndroid, tag, false},
		{token, proto.PushAndroid, "", true},
		{token, proto.PushAndroid, tag, true},
	} {
		d := g.fcm.Send(context.Background(), p)
		if d.Outcome != PushSent || d.Status != 200 || !strings.HasPrefix(d.MessageID, "projects/tiny-kart/messages/") {
			t.Fatalf("delivery %+v", d)
		}
	}
	got := g.pushes()
	want := []map[string]any{
		{"message": map[string]any{"token": token, "data": map[string]any{"t": tag}, "android": map[string]any{"priority": "HIGH"}}},
		{"message": map[string]any{"token": token, "data": map[string]any{"sync": "read"}, "android": map[string]any{"priority": "NORMAL"}}},
		{"message": map[string]any{"token": token, "data": map[string]any{"sync": "chat", "t": tag}, "android": map[string]any{"priority": "NORMAL"}}},
	}
	for i, p := range got {
		var body map[string]any
		json.Unmarshal([]byte(p.body), &body)
		if !reflect.DeepEqual(body, want[i]) {
			t.Errorf("payload %d: %s", i, p.body)
		}
		if p.path != "/v1/projects/tiny-kart/messages:send" || !strings.HasPrefix(p.header.Get("Authorization"), "Bearer ya29.") {
			t.Errorf("request %d: %s %v", i, p.path, p.header)
		}
		if strings.Contains(p.body, "notification") || strings.Contains(p.body, "collapse_key") {
			t.Errorf("payload %d must be data-only with no collapse_key: %s", i, p.body)
		}
	}
}

func TestFCMAnswers(t *testing.T) {
	g := newGoogle(t)
	token := "fcmToken_AbC:APA91b0123456789xyz"
	for _, tc := range []struct {
		name    string
		answers []struct {
			status int
			body   any
		}
		want string
		sent int
	}{
		{"unregistered", []struct {
			status int
			body   any
		}{{404, fcmErrBody(404, "NOT_FOUND", "Requested entity was not found.", "UNREGISTERED", "")}}, PushDead, 1},
		{"plain 404 wrong project", []struct {
			status int
			body   any
		}{{404, fcmErrBody(404, "NOT_FOUND", "Project not found.", "", "")}}, PushFailed, 1},
		{"bad token violation", []struct {
			status int
			body   any
		}{{400, fcmErrBody(400, "INVALID_ARGUMENT", "Invalid argument", "INVALID_ARGUMENT", "message.token")}}, PushDead, 1},
		{"bad token message", []struct {
			status int
			body   any
		}{{400, fcmErrBody(400, "INVALID_ARGUMENT", "The registration token is not a valid FCM registration token", "INVALID_ARGUMENT", "")}}, PushDead, 1},
		{"other invalid argument", []struct {
			status int
			body   any
		}{{400, fcmErrBody(400, "INVALID_ARGUMENT", "Invalid TTL", "INVALID_ARGUMENT", "message.android.ttl")}}, PushFailed, 1},
		{"sender mismatch", []struct {
			status int
			body   any
		}{{403, fcmErrBody(403, "PERMISSION_DENIED", "SenderId mismatch", "SENDER_ID_MISMATCH", "")}}, PushFailed, 1},
		{"unavailable then ok", []struct {
			status int
			body   any
		}{{503, fcmErrBody(503, "UNAVAILABLE", "Try again", "UNAVAILABLE", "")}, {200, map[string]string{"name": "projects/tiny-kart/messages/1"}}}, PushSent, 2},
		{"quota then ok", []struct {
			status int
			body   any
		}{{429, fcmErrBody(429, "RESOURCE_EXHAUSTED", "Slow down", "QUOTA_EXCEEDED", "")}, {200, map[string]string{"name": "projects/tiny-kart/messages/2"}}}, PushSent, 2},
		{"still broken", []struct {
			status int
			body   any
		}{{500, fcmErrBody(500, "INTERNAL", "Oops", "INTERNAL", "")}, {500, fcmErrBody(500, "INTERNAL", "Oops", "INTERNAL", "")}, {200, nil}}, PushFailed, 2},
		{"expired oauth token", []struct {
			status int
			body   any
		}{{401, fcmErrBody(401, "UNAUTHENTICATED", "Invalid auth", "", "")}, {200, map[string]string{"name": "projects/tiny-kart/messages/3"}}}, PushSent, 2},
		{"expired oauth for good", []struct {
			status int
			body   any
		}{{401, fcmErrBody(401, "UNAUTHENTICATED", "Invalid auth", "", "")}, {401, fcmErrBody(401, "UNAUTHENTICATED", "Invalid auth", "", "")}, {200, nil}}, PushFailed, 2},
	} {
		g.reset(func(n int, _ googlePush) (int, any) {
			a := tc.answers[n-1]
			return a.status, a.body
		})
		d := g.fcm.Send(context.Background(), Push{Token: token, Environment: proto.PushAndroid, Tag: cryptokit.ID()})
		got := g.pushes()
		if d.Outcome != tc.want || len(got) != tc.sent {
			t.Errorf("%s: %+v after %d requests", tc.name, d, len(got))
		}
		if tc.name == "expired oauth token" && got[0].header.Get("Authorization") == got[1].header.Get("Authorization") {
			t.Error("the expired OAuth token was sent again")
		}
	}

	// Token endpoint 503 then 200 retries once and succeeds.
	g.fcm.expire(g.fcm.token)
	g.mu.Lock()
	g.tokenReqs = nil
	g.tokenAnswer = func(n int, _ url.Values) (int, any) {
		if n == 1 {
			return 503, map[string]string{"error": "temporarily_unavailable"}
		}
		return 200, map[string]any{"access_token": "ya29.recovered", "expires_in": 3600}
	}
	g.mu.Unlock()
	g.reset(nil)
	if d := g.fcm.Send(context.Background(), Push{Token: token, Environment: proto.PushAndroid, Tag: cryptokit.ID()}); d.Outcome != PushSent {
		t.Fatalf("token retry: %+v", d)
	}

	if d := g.fcm.Send(context.Background(), Push{Token: cryptokit.Token(), Environment: proto.PushProduction}); d.Outcome != PushNoKey {
		t.Errorf("wrong environment: %+v", d)
	}
}

func TestFCMErrorsNeverHoldSecrets(t *testing.T) {
	g := newGoogle(t)
	token := "fcmTokenSecret_123456:APA91b"
	bearer, _, _ := g.fcm.bearer(context.Background())
	g.reset(func(int, googlePush) (int, any) {
		return 400, fcmErrBody(400, "bad "+token+" "+bearer, "no "+token, "", "")
	})
	check := func(d Delivery) {
		t.Helper()
		b, _ := json.Marshal(d)
		if d.Outcome != PushFailed || d.Reason == "" || strings.Contains(string(b), token) || strings.Contains(string(b), bearer) {
			t.Errorf("delivery %s", b)
		}
	}
	p := Push{Token: token, Environment: proto.PushAndroid, Tag: cryptokit.ID()}
	check(g.fcm.Send(context.Background(), p))
	g.fcm.baseURL = "https://127.0.0.1:1"
	check(g.fcm.Send(context.Background(), p))
	g.fcm.baseURL = "invalid://local"
	check(g.fcm.Send(context.Background(), p))
}

func TestAndroidPushEndToEnd(t *testing.T) {
	w := newHouse(t)
	g := newGoogle(t)
	w.srv.EnableFCM(g.fcm)

	// Health and startup description report both Apple and Google.
	var h proto.Health
	w.req("GET", "/v1/health", "", "", nil, &h)
	if !reflect.DeepEqual(h.Push, []string{"production", "sandbox", "android"}) {
		t.Fatalf("health says %v", h.Push)
	}
	if desc := w.srv.Push.Describe(); !strings.Contains(desc, "apns,") || !strings.Contains(desc, "fcm, android (project tiny-kart)") {
		t.Fatalf("describe: %q", desc)
	}

	// Case-sensitive non-hex Android tokens work; spaces and too-short ones are refused.
	androidTok := "dK3xAbC123:APA91bE-fG_hI0123456789MixedCase"
	androidTag := cryptokit.ID()
	for name, bad := range map[string]string{
		"short":     "shortToken",
		"spaces":    "dK3xAbC123 APA91bE-fG_hI0123456789",
		"newline":   "dK3xAbC123\nAPA91bE-fG_hI0123456789",
		"non-ascii": "dK3xAbC123éAPA91bE-fG_hI0123456789",
	} {
		if st, code := w.req("PUT", "/v1/chats/"+w.phone.chat+"/push", w.phone.bearer, "", proto.PutChatPush{Token: bad, Environment: "android", Tag: androidTag}, nil); st != 400 || code != proto.ErrBadRequest {
			t.Errorf("%s: %d %s", name, st, code)
		}
	}
	w.set(w.phone, proto.PutChatPush{Token: androidTok, Environment: "android", Tag: androidTag})
	iphoneTok, iphoneTag := w.register(w.tablet)

	// Verify exact case was stored.
	var stored string
	if err := w.db.db.QueryRow(`SELECT token FROM chat_push WHERE device_id=?`, w.auth["phone"].DeviceID).Scan(&stored); err != nil || stored != androidTok {
		t.Fatalf("stored token %q, want %q (%v)", stored, androidTok, err)
	}

	// Message reaches both Android (high priority data-only) and iPhone (alert).
	msgID := cryptokit.ID()
	body, _ := proto.Seal(w.sam.key, 1, w.sam.private, proto.ForEntry, w.sam.chat, w.sam.seat, msgID, []byte("the hairpin"))
	if st, code := w.req("POST", "/v1/chats/"+w.sam.chat+"/log", w.sam.bearer, "", proto.PostRequest{ID: msgID, Body: body}, nil); st != 200 {
		t.Fatal(st, code)
	}
	for len(g.pushes()) < 1 {
		<-g.more
	}
	gp := g.pushes()[0]
	if gp.token != androidTok || gp.prio != "HIGH" || !reflect.DeepEqual(gp.data, map[string]string{"t": androidTag}) {
		t.Fatalf("android message push: %+v", gp)
	}
	w.expect("iphone also got it", iphoneTok)
	_ = iphoneTag
	g.reset(nil)

	// Deleting sends a normal-priority background push with sync=chat and tag.
	delID := cryptokit.ID()
	delBody, _ := proto.Seal(w.sam.key, 1, w.sam.private, proto.ForEntry, w.sam.chat, w.sam.seat, delID, []byte("del"))
	if st, code := w.req("POST", "/v1/chats/"+w.sam.chat+"/log", w.sam.bearer, "", proto.PostRequest{ID: delID, Body: delBody, Silent: true, Deletes: []string{msgID}}, nil); st != 200 {
		t.Fatal(st, code)
	}
	for len(g.pushes()) < 1 {
		<-g.more
	}
	gp = g.pushes()[0]
	if gp.token != androidTok || gp.prio != "NORMAL" || !reflect.DeepEqual(gp.data, map[string]string{"sync": "chat", "t": androidTag}) {
		t.Fatalf("android delete push: %+v", gp)
	}
	w.settle()
	g.reset(nil)

	// Read marks send normal-priority sync=read to Android.
	if st, code := w.req("PUT", "/v1/devices/current/push", w.auth["phone"].DeviceToken, "", proto.PutDevicePush{Token: androidTok, Environment: "android"}, nil); st != 200 {
		t.Fatal(st, code)
	}
	if st, code := w.req("PUT", "/v1/devices/current/read-mark", w.auth["mac"].DeviceToken, "", proto.PutReadMark{Marker: []byte("sealed"), Epoch: w.srv.epoch}, nil); st != 200 {
		t.Fatal(st, code)
	}
	for len(g.pushes()) < 1 {
		<-g.more
	}
	gp = g.pushes()[0]
	if gp.token != androidTok || gp.prio != "NORMAL" || !reflect.DeepEqual(gp.data, map[string]string{"sync": "read"}) {
		t.Fatalf("android read-mark push: %+v", gp)
	}
	w.settle()

	// Dead Android token is forgotten from both chat_push and device_push.
	g.reset(func(int, googlePush) (int, any) {
		return 404, fcmErrBody(404, "NOT_FOUND", "Requested entity was not found.", "UNREGISTERED", "")
	})
	w.say(w.sam, "anyone there?")
	w.expect("iphone still gets it", iphoneTok)
	if n := w.rows("chat_push WHERE token=?", androidTok) + w.rows("device_push WHERE token=?", androidTok); n != 0 {
		t.Fatalf("%d rows kept a dead android address", n)
	}
	g.reset(nil)
	w.say(w.sam, "after forgetting")
	w.expect("only iphone now", iphoneTok)
	if len(g.pushes()) != 0 {
		t.Fatalf("forgotten android address was pushed again: %+v", g.pushes())
	}
}
