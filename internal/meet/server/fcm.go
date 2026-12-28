package server

import (
	"bytes"
	"context"
	"crypto"
	"crypto/rand"
	"crypto/rsa"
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
	"strings"
	"sync"
	"time"

	"github.com/marcus/hilltop/internal/meet/proto"
)

// Google's Firebase Cloud Messaging HTTP v1 API, authenticated with an OAuth
// 2.0 access token minted from a service account JSON key. No Firebase SDK is
// needed. A server without a key sends nothing to Android.

const (
	fcmBaseURL      = "https://fcm.googleapis.com"
	fcmTokenURL     = "https://oauth2.googleapis.com/token"
	fcmScope        = "https://www.googleapis.com/auth/firebase.messaging"
	fcmGrantType    = "urn:ietf:params:oauth:grant-type:jwt-bearer"
	fcmMaxTokenLife = 50 * time.Minute

	EnvFCMKey = "HILLTOP_FCM_KEY"
)

// FCM sends data-only pushes to Android phones through Google's HTTP v1 API.
type FCM struct {
	// RetryDelay is the wait before the one retry after a network failure, a
	// 429 or a 5xx.
	RetryDelay time.Duration

	baseURL  string
	tokenURL string
	key      *fcmKey
	http     *http.Client
	now      func() time.Time

	refreshMu sync.Mutex
	mu        sync.Mutex
	token     string
	issued    time.Time
	expires   time.Time
}

type fcmKey struct {
	projectID string
	email     string
	keyID     string
	private   *rsa.PrivateKey
}

func validProjectID(s string) bool {
	if s == "" || len(s) > 64 {
		return false
	}
	return !strings.ContainsFunc(s, func(r rune) bool {
		return !(r >= '0' && r <= '9' || r >= 'a' && r <= 'z' || r == '-')
	}) && s[0] != '-' && s[len(s)-1] != '-'
}

func fcmReason(s string) bool {
	return s != "" && !strings.ContainsFunc(s, func(r rune) bool {
		return !(r >= '0' && r <= '9' || r >= 'A' && r <= 'Z' || r >= 'a' && r <= 'z' || r == '_')
	})
}

func parseFCMKey(text []byte) (*fcmKey, error) {
	var sa struct {
		Type         string `json:"type"`
		ProjectID    string `json:"project_id"`
		PrivateKeyID string `json:"private_key_id"`
		PrivateKey   string `json:"private_key"`
		ClientEmail  string `json:"client_email"`
	}
	if json.Unmarshal(text, &sa) != nil {
		return nil, errors.New("not a Google service account JSON file")
	}
	if sa.Type != "" && sa.Type != "service_account" {
		return nil, errors.New("not a Google service account key")
	}
	if !validProjectID(sa.ProjectID) {
		return nil, errors.New("missing or invalid project_id")
	}
	if sa.ClientEmail == "" || !strings.Contains(sa.ClientEmail, "@") {
		return nil, errors.New("missing client_email")
	}
	block, _ := pem.Decode([]byte(sa.PrivateKey))
	if block == nil {
		return nil, errors.New("not an RSA private key in PEM form")
	}
	var private *rsa.PrivateKey
	switch block.Type {
	case "PRIVATE KEY":
		parsed, err := x509.ParsePKCS8PrivateKey(block.Bytes)
		var ok bool
		if private, ok = parsed.(*rsa.PrivateKey); err != nil || !ok {
			return nil, errors.New("not an RSA private key in PEM form")
		}
	case "RSA PRIVATE KEY":
		var err error
		if private, err = x509.ParsePKCS1PrivateKey(block.Bytes); err != nil {
			return nil, errors.New("not an RSA private key in PEM form")
		}
	default:
		return nil, errors.New("not an RSA private key in PEM form")
	}
	return &fcmKey{projectID: sa.ProjectID, email: sa.ClientEmail, keyID: sa.PrivateKeyID, private: private}, nil
}

// signAssertion signs the RS256 JWT exchanged for a Google OAuth 2.0 access token.
func (k *fcmKey) signAssertion(aud string, at time.Time) (string, error) {
	hdr := map[string]string{"alg": "RS256", "typ": "JWT"}
	if k.keyID != "" {
		hdr["kid"] = k.keyID
	}
	header, _ := json.Marshal(hdr)
	claims, _ := json.Marshal(map[string]any{
		"iss":   k.email,
		"scope": fcmScope,
		"aud":   aud,
		"iat":   at.Unix(),
		"exp":   at.Add(time.Hour).Unix(),
	})
	text := base64.RawURLEncoding.EncodeToString(header) + "." + base64.RawURLEncoding.EncodeToString(claims)
	sum := sha256.Sum256([]byte(text))
	sig, err := rsa.SignPKCS1v15(rand.Reader, k.private, crypto.SHA256, sum[:])
	if err != nil {
		return "", errors.New("could not sign")
	}
	return text + "." + base64.RawURLEncoding.EncodeToString(sig), nil
}

func newFCM(key *fcmKey) *FCM {
	tr := http.DefaultTransport.(*http.Transport).Clone()
	tr.ForceAttemptHTTP2 = true
	return &FCM{
		RetryDelay: PushRetry,
		baseURL:    fcmBaseURL,
		tokenURL:   fcmTokenURL,
		key:        key,
		now:        time.Now,
		http:       &http.Client{Transport: tr, Timeout: 30 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }},
	}
}

// FCMFromEnv reads the Google service account key path from the environment.
// It returns nil when unset, leaving Android push off. No error repeats a
// secret or file contents.
func FCMFromEnv() (*FCM, error) {
	path := strings.TrimSpace(os.Getenv(EnvFCMKey))
	if path == "" {
		return nil, nil
	}
	text, err := os.ReadFile(path)
	if err != nil {
		var pe *fs.PathError
		if errors.As(err, &pe) {
			err = pe.Err
		}
		return nil, fmt.Errorf("%s: cannot read the key file: %w", EnvFCMKey, err)
	}
	key, err := parseFCMKey(text)
	if err != nil {
		return nil, fmt.Errorf("%s: %w", EnvFCMKey, err)
	}
	return newFCM(key), nil
}

// Environments are those this sender handles.
func (f *FCM) Environments() []string {
	if f == nil {
		return nil
	}
	return []string{proto.PushAndroid}
}

// Describe is one line for the startup message.
func (f *FCM) Describe() string {
	return "fcm, android (project " + f.key.projectID + ")"
}

// bearer returns a cached OAuth 2.0 access token, fetching a fresh one when
// missing, expired, or from the future after a clock jump.
func (f *FCM) bearer(ctx context.Context) (string, int, string) {
	now := f.now()
	f.mu.Lock()
	if f.token != "" && !now.Before(f.issued) && now.Before(f.expires) {
		tok := f.token
		f.mu.Unlock()
		return tok, 0, ""
	}
	f.mu.Unlock()

	f.refreshMu.Lock()
	defer f.refreshMu.Unlock()
	now = f.now()
	f.mu.Lock()
	if f.token != "" && !now.Before(f.issued) && now.Before(f.expires) {
		tok := f.token
		f.mu.Unlock()
		return tok, 0, ""
	}
	f.mu.Unlock()

	tok, life, status, reason := f.fetchToken(ctx, now)
	if reason != "" {
		return "", status, reason
	}
	f.mu.Lock()
	f.token, f.issued, f.expires = tok, now, now.Add(life)
	f.mu.Unlock()
	return tok, 0, ""
}

// expire drops a token Google called expired, unless another push already did.
func (f *FCM) expire(token string) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.token == token {
		f.token = ""
	}
}

func (f *FCM) fetchToken(ctx context.Context, now time.Time) (string, time.Duration, int, string) {
	assertion, err := f.key.signAssertion(f.tokenURL, now)
	if err != nil {
		return "", 0, 0, err.Error()
	}
	form := url.Values{"grant_type": {fcmGrantType}, "assertion": {assertion}}.Encode()
	r, err := http.NewRequestWithContext(ctx, "POST", f.tokenURL, strings.NewReader(form))
	if err != nil {
		return "", 0, 0, "invalid token request"
	}
	r.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	res, err := f.http.Do(r)
	if err != nil {
		var ue *url.Error
		if errors.As(err, &ue) {
			err = ue.Err
		}
		return "", 0, 0, err.Error()
	}
	body, _ := io.ReadAll(io.LimitReader(res.Body, 8<<10))
	res.Body.Close()
	if res.StatusCode != http.StatusOK {
		var said struct {
			Error string `json:"error"`
		}
		if json.Unmarshal(body, &said) != nil || !fcmReason(said.Error) {
			said.Error = http.StatusText(res.StatusCode)
		}
		return "", 0, res.StatusCode, said.Error
	}
	var tok struct {
		AccessToken string `json:"access_token"`
		ExpiresIn   int64  `json:"expires_in"`
	}
	if json.Unmarshal(body, &tok) != nil || tok.AccessToken == "" {
		return "", 0, 0, "invalid token response"
	}
	life := fcmMaxTokenLife
	if tok.ExpiresIn > 0 {
		d := time.Duration(tok.ExpiresIn) * time.Second
		if d > 10*time.Minute {
			d -= 5 * time.Minute
		} else {
			d = max(d/2, time.Second)
		}
		life = min(d, fcmMaxTokenLife)
	}
	return tok.AccessToken, life, http.StatusOK, ""
}

// request builds a data-only FCM HTTP v1 message. No chat, title, sender or
// words ever leave the server.
func (f *FCM) request(ctx context.Context, p Push, bearer string) (*http.Request, error) {
	priority := "HIGH"
	data := map[string]string{"t": p.Tag}
	if p.Background {
		priority = "NORMAL"
		if p.Tag != "" {
			data = map[string]string{"sync": "chat", "t": p.Tag}
		} else {
			data = map[string]string{"sync": "read"}
		}
	}
	body, _ := json.Marshal(map[string]any{
		"message": map[string]any{
			"token":   p.Token,
			"data":    data,
			"android": map[string]string{"priority": priority},
		},
	})
	r, err := http.NewRequestWithContext(ctx, "POST", f.baseURL+"/v1/projects/"+f.key.projectID+"/messages:send", bytes.NewReader(body))
	if err != nil {
		return nil, err
	}
	r.Header.Set("Authorization", "Bearer "+bearer)
	r.Header.Set("Content-Type", "application/json")
	return r, nil
}

// Send sends one push to Google and waits for its answer.
func (f *FCM) Send(ctx context.Context, p Push) Delivery {
	if f == nil || p.Environment != proto.PushAndroid {
		return Delivery{Outcome: PushNoKey}
	}
	d := f.sendOnce(ctx, p)
	if d.Outcome == PushFailed && (d.Status == 0 || d.Status == http.StatusTooManyRequests || d.Status >= 500) {
		select {
		case <-ctx.Done():
			return d
		case <-time.After(f.RetryDelay):
		}
		d = f.sendOnce(ctx, p)
	}
	return d
}

func (f *FCM) sendOnce(ctx context.Context, p Push) Delivery {
	failed := func(status int, reason, bearer string) Delivery {
		reason = strings.ReplaceAll(reason, p.Token, "…")
		if bearer != "" {
			reason = strings.ReplaceAll(reason, bearer, "…")
		}
		return Delivery{Outcome: PushFailed, Status: status, Reason: reason}
	}
	for again := false; ; again = true {
		bearer, st, reason := f.bearer(ctx)
		if reason != "" {
			return failed(st, reason, "")
		}
		r, err := f.request(ctx, p, bearer)
		if err != nil {
			return failed(0, "invalid request", bearer)
		}
		res, err := f.http.Do(r)
		if err != nil {
			var ue *url.Error
			if errors.As(err, &ue) {
				err = ue.Err
			}
			return failed(0, err.Error(), bearer)
		}
		body, _ := io.ReadAll(io.LimitReader(res.Body, 8<<10))
		res.Body.Close()
		if res.StatusCode == http.StatusOK {
			var ok struct {
				Name string `json:"name"`
			}
			json.Unmarshal(body, &ok)
			return Delivery{Outcome: PushSent, Status: res.StatusCode, MessageID: ok.Name}
		}
		fcmCode, statusText, badToken := parseFCMError(body)
		reason = http.StatusText(res.StatusCode)
		if fcmReason(fcmCode) {
			reason = fcmCode
		} else if fcmReason(statusText) {
			reason = statusText
		}
		switch {
		case res.StatusCode == http.StatusNotFound && fcmCode == "UNREGISTERED":
			return Delivery{Outcome: PushDead, Status: res.StatusCode, Reason: reason}
		case res.StatusCode == http.StatusBadRequest && badToken:
			return Delivery{Outcome: PushDead, Status: res.StatusCode, Reason: reason}
		case res.StatusCode == http.StatusUnauthorized && !again:
			f.expire(bearer)
		default:
			return failed(res.StatusCode, reason, bearer)
		}
	}
}

func parseFCMError(body []byte) (fcmCode, status string, badToken bool) {
	var said struct {
		Error struct {
			Message string `json:"message"`
			Status  string `json:"status"`
			Details []struct {
				Type            string `json:"@type"`
				ErrorCode       string `json:"errorCode"`
				FieldViolations []struct {
					Field string `json:"field"`
				} `json:"fieldViolations"`
			} `json:"details"`
		} `json:"error"`
	}
	if json.Unmarshal(body, &said) != nil {
		return "", "", false
	}
	status = said.Error.Status
	if strings.Contains(strings.ToLower(said.Error.Message), "registration token") {
		badToken = true
	}
	for _, d := range said.Error.Details {
		switch d.Type {
		case "type.googleapis.com/google.firebase.fcm.v1.FcmError":
			if d.ErrorCode != "" {
				fcmCode = d.ErrorCode
			}
		case "type.googleapis.com/google.rpc.BadRequest":
			for _, v := range d.FieldViolations {
				if v.Field == "message.token" {
					badToken = true
				}
			}
		}
	}
	return fcmCode, status, badToken
}
