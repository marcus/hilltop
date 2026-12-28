package server

import (
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"github.com/marcus/hilltop/internal/meet/proto"
)

// Apple's push service over HTTP/2 with token authentication. Each environment
// has its own host and may have its own key. Either may be missing, and a phone
// whose environment has no key gets nothing.

const (
	apnsProductionURL = "https://api.push.apple.com"
	apnsSandboxURL    = "https://api.sandbox.push.apple.com"
	// Apple wants a provider token refreshed no more than every 20 minutes and
	// at least every 60.
	apnsTokenLife = 50 * time.Minute

	EnvAPNsSandboxKey      = "HILLTOP_APNS_SANDBOX_KEY"
	EnvAPNsSandboxKeyID    = "HILLTOP_APNS_SANDBOX_KEY_ID"
	EnvAPNsProductionKey   = "HILLTOP_APNS_PRODUCTION_KEY"
	EnvAPNsProductionKeyID = "HILLTOP_APNS_PRODUCTION_KEY_ID"
	EnvAppleTeamID         = "HILLTOP_APPLE_TEAM_ID"
	EnvAPNsTopic           = "HILLTOP_APNS_TOPIC"
	defaultAPNsTopic       = "com.opentangle.Hilltop"
)

// What became of a push.
const (
	PushSent   = "sent"
	PushDead   = "dead"   // the address is no good any more: forget it
	PushFailed = "failed" // anything else. Status 0 is a network failure
	PushNoKey  = "no_key" // no key for this environment, so nothing was sent
)

// Delivery is what Apple or Google said to one push. It never holds the address.
type Delivery struct {
	Outcome   string `json:"outcome"`
	Status    int    `json:"status,omitempty"`
	Reason    string `json:"reason,omitempty"`
	APNsID    string `json:"apns_id,omitempty"`
	MessageID string `json:"message_id,omitempty"`
}

// Push is one notification for one device. Background ones show nothing and
// ask the app to catch up: with a Tag, on that chat (as after a deletion), and
// without one, on what its person read elsewhere.
type Push struct {
	Token, Environment, Tag string
	Background              bool
}

// APNs sends pushes to Apple.
type APNs struct {
	// RetryDelay is the wait before the one retry after a network failure, a
	// 429 or a 5xx.
	RetryDelay time.Duration

	topic     string
	endpoints map[string]*apnsEndpoint
	http      *http.Client
	now       func() time.Time
}

type apnsEndpoint struct {
	url string
	key *apnsKey

	mu     sync.Mutex
	token  string
	issued time.Time
}

type apnsKey struct {
	id, team string
	private  *ecdsa.PrivateKey
}

// alphanumeric is the form of Apple's key and team IDs.
func alphanumeric(s string) bool {
	return s != "" && !strings.ContainsFunc(s, func(r rune) bool {
		return !(r >= '0' && r <= '9' || r >= 'A' && r <= 'Z' || r >= 'a' && r <= 'z')
	})
}

func parseAPNsKey(text []byte, id, team string) (*apnsKey, error) {
	block, _ := pem.Decode(text)
	if block == nil || block.Type != "PRIVATE KEY" {
		return nil, errors.New("not a P-256 private key in PKCS#8 PEM form")
	}
	parsed, err := x509.ParsePKCS8PrivateKey(block.Bytes)
	private, ok := parsed.(*ecdsa.PrivateKey)
	if err != nil || !ok || private.Curve != elliptic.P256() {
		return nil, errors.New("not a P-256 private key in PKCS#8 PEM form")
	}
	if !alphanumeric(id) {
		return nil, errors.New("the key ID is letters and digits")
	}
	if !alphanumeric(team) {
		return nil, errors.New("the team ID is letters and digits")
	}
	return &apnsKey{id, team, private}, nil
}

// sign makes a provider token: an ES256 JWT, whose signature is r and s at 32
// bytes each.
func (k *apnsKey) sign(at time.Time) (string, error) {
	header, _ := json.Marshal(map[string]string{"alg": "ES256", "kid": k.id})
	claims, _ := json.Marshal(map[string]any{"iss": k.team, "iat": at.Unix()})
	text := base64.RawURLEncoding.EncodeToString(header) + "." + base64.RawURLEncoding.EncodeToString(claims)
	sum := sha256.Sum256([]byte(text))
	r, s, err := ecdsa.Sign(rand.Reader, k.private, sum[:])
	if err != nil {
		return "", errors.New("could not sign")
	}
	sig := make([]byte, 64)
	r.FillBytes(sig[:32])
	s.FillBytes(sig[32:])
	return text + "." + base64.RawURLEncoding.EncodeToString(sig), nil
}

// bearer is the provider token to use now. A token from the future, left by a
// clock that was set back, is replaced.
func (e *apnsEndpoint) bearer(now time.Time) (string, error) {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.token != "" && !now.Before(e.issued) && now.Sub(e.issued) < apnsTokenLife {
		return e.token, nil
	}
	token, err := e.key.sign(now)
	if err == nil {
		e.token, e.issued = token, now
	}
	return token, err
}

// expire drops a token Apple called expired, unless another push already did.
func (e *apnsEndpoint) expire(token string) {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.token == token {
		e.token = ""
	}
}

func newAPNs(topic string) *APNs {
	tr := http.DefaultTransport.(*http.Transport).Clone()
	// Apple asks for connections to be kept, and an idle one to be pinged.
	tr.ForceAttemptHTTP2 = true
	tr.IdleConnTimeout = 55 * time.Minute
	tr.HTTP2 = &http.HTTP2Config{SendPingTimeout: 30 * time.Minute, PingTimeout: 15 * time.Second}
	return &APNs{RetryDelay: PushRetry, topic: topic, endpoints: map[string]*apnsEndpoint{}, now: time.Now,
		http: &http.Client{Transport: tr, Timeout: 30 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}}
}

// APNsFromEnv reads the push keys from the environment. It returns nil when
// nothing is set, which leaves push off, and an error when only part is. No
// error repeats a value, since a key pasted in place of its path is a secret.
func APNsFromEnv() (*APNs, error) {
	get := func(k string) string { return strings.TrimSpace(os.Getenv(k)) }
	team, topic := get(EnvAppleTeamID), get(EnvAPNsTopic)
	a := newAPNs(topic)
	if topic == "" {
		a.topic = defaultAPNsTopic
	}
	for _, e := range []struct{ env, url, keyVar, idVar string }{
		{proto.PushProduction, apnsProductionURL, EnvAPNsProductionKey, EnvAPNsProductionKeyID},
		{proto.PushSandbox, apnsSandboxURL, EnvAPNsSandboxKey, EnvAPNsSandboxKeyID},
	} {
		path, id := get(e.keyVar), get(e.idVar)
		if path == "" {
			if id != "" {
				return nil, fmt.Errorf("push is half set up: %s is set and %s is missing", e.idVar, e.keyVar)
			}
			continue
		}
		if team == "" {
			return nil, fmt.Errorf("push is half set up: %s is missing", EnvAppleTeamID)
		}
		text, err := os.ReadFile(path)
		if err != nil {
			var pe *fs.PathError
			if errors.As(err, &pe) {
				err = pe.Err
			}
			return nil, fmt.Errorf("%s: cannot read the key file: %w", e.keyVar, err)
		}
		if id == "" {
			name, apple := strings.CutPrefix(filepath.Base(path), "AuthKey_")
			name, p8 := strings.CutSuffix(name, ".p8")
			if !apple || !p8 || !alphanumeric(name) {
				return nil, fmt.Errorf("set %s, as the file is not named AuthKey_<KEYID>.p8", e.idVar)
			}
			id = name
		}
		key, err := parseAPNsKey(text, id, team)
		if err != nil {
			return nil, fmt.Errorf("%s: %w", e.keyVar, err)
		}
		a.endpoints[e.env] = &apnsEndpoint{url: e.url, key: key}
	}
	if len(a.endpoints) == 0 {
		if team != "" || topic != "" {
			return nil, fmt.Errorf("push is half set up: set %s or %s", EnvAPNsProductionKey, EnvAPNsSandboxKey)
		}
		return nil, nil
	}
	return a, nil
}

// Environments are those with a key.
func (a *APNs) Environments() (out []string) {
	for _, env := range []string{proto.PushProduction, proto.PushSandbox} {
		if a.endpoints[env] != nil {
			out = append(out, env)
		}
	}
	return
}

// Describe is one line for the startup message.
func (a *APNs) Describe() string {
	var out []string
	for _, env := range a.Environments() {
		out = append(out, env+" (key "+a.endpoints[env].key.id+")")
	}
	return "apns, " + strings.Join(out, ", ")
}

// request builds a push. The chat, its title, the sender and the words are
// nowhere in it, because Apple sees everything that is.
func (a *APNs) request(ctx context.Context, e *apnsEndpoint, p Push, bearer string) (*http.Request, error) {
	kind, priority := "alert", "10"
	payload := map[string]any{"aps": map[string]any{"alert": map[string]string{"body": "New message"}, "mutable-content": 1}, "t": p.Tag}
	if p.Background {
		kind, priority = "background", "5"
		if p.Tag != "" {
			payload = map[string]any{"aps": map[string]any{"content-available": 1}, "sync": "chat", "t": p.Tag}
		} else {
			payload = map[string]any{"aps": map[string]any{"content-available": 1}, "sync": "read"}
		}
	}
	body, _ := json.Marshal(payload)
	r, err := http.NewRequestWithContext(ctx, "POST", e.url+"/3/device/"+url.PathEscape(p.Token), bytes.NewReader(body))
	if err != nil {
		return nil, err
	}
	r.Header.Set("Authorization", "bearer "+bearer)
	r.Header.Set("Content-Type", "application/json")
	r.Header.Set("Apns-Topic", a.topic)
	r.Header.Set("Apns-Push-Type", kind)
	r.Header.Set("Apns-Priority", priority)
	return r, nil
}

// Send sends one push and waits for Apple's answer.
func (a *APNs) Send(ctx context.Context, p Push) Delivery {
	e := a.endpoints[p.Environment]
	if e == nil {
		return Delivery{Outcome: PushNoKey}
	}
	d := a.sendOnce(ctx, e, p)
	if d.Outcome == PushFailed && (d.Status == 0 || d.Status == http.StatusTooManyRequests || d.Status >= 500) {
		select {
		case <-ctx.Done():
			return d
		case <-time.After(a.RetryDelay):
		}
		d = a.sendOnce(ctx, e, p)
	}
	return d
}

func (a *APNs) sendOnce(ctx context.Context, e *apnsEndpoint, p Push) Delivery {
	// An error from the network names the address it was for.
	failed := func(status int, reason string) Delivery {
		return Delivery{Outcome: PushFailed, Status: status, Reason: strings.ReplaceAll(reason, p.Token, "…")}
	}
	for again := false; ; again = true {
		bearer, err := e.bearer(a.now())
		if err != nil {
			return failed(0, err.Error())
		}
		r, err := a.request(ctx, e, p, bearer)
		if err != nil {
			return failed(0, "invalid request")
		}
		res, err := a.http.Do(r)
		if err != nil {
			var ue *url.Error
			if errors.As(err, &ue) {
				err = ue.Err
			}
			return failed(0, err.Error())
		}
		body, _ := io.ReadAll(io.LimitReader(res.Body, 4<<10))
		res.Body.Close()
		if res.StatusCode == http.StatusOK {
			return Delivery{Outcome: PushSent, Status: res.StatusCode, APNsID: res.Header.Get("Apns-Id")}
		}
		var said struct {
			Reason string `json:"reason"`
		}
		if json.Unmarshal(body, &said) != nil || !alphanumeric(said.Reason) {
			said.Reason = http.StatusText(res.StatusCode)
		}
		switch {
		case res.StatusCode == http.StatusGone || res.StatusCode == http.StatusBadRequest && said.Reason == "BadDeviceToken":
			return Delivery{Outcome: PushDead, Status: res.StatusCode, Reason: said.Reason}
		case res.StatusCode == http.StatusForbidden && said.Reason == "ExpiredProviderToken" && !again:
			e.expire(bearer)
		default:
			return failed(res.StatusCode, said.Reason)
		}
	}
}
