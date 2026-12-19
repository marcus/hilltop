package server

import (
	"bytes"
	"context"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"regexp"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/meet/proto"
)

var sixDigitRE = regexp.MustCompile(`\b(\d{6})\b`)

func extractCode(t *testing.T, msg Email) string {
	t.Helper()
	m := sixDigitRE.FindStringSubmatch(msg.Text)
	if len(m) < 2 {
		t.Fatalf("no 6-digit code in email text %q", msg.Text)
	}
	return m[1]
}

type failingMailer struct{ err error }

func (f failingMailer) Send(context.Context, Email) error { return f.err }
func (f failingMailer) Describe() string                  { return "failing (tests)" }

func newEmailWorld(t *testing.T) (*accountWorld, *RecordingMailer) {
	t.Helper()
	w := newAccountWorld(t)
	m := NewRecordingMailer()
	w.srv.Mailer = m
	t.Cleanup(func() { w.srv.stopMail(time.Second) })
	return w, m
}

func makeAccountWithKey(t *testing.T, w *accountWorld, username, password string) (auth proto.AccountAuthResponse, vaultKey []byte) {
	t.Helper()
	salt := cryptokit.Random(cryptokit.PasswordSaltSize)
	proof, wrapKey, err := cryptokit.StretchPassword(password, salt, fastTestKDF)
	if err != nil {
		t.Fatal(err)
	}
	vaultKey = cryptokit.Random(cryptokit.KeySize)
	wrapped, err := cryptokit.Seal(wrapKey, vaultKey, "test-wrap")
	if err != nil {
		t.Fatal(err)
	}
	st, code := w.req("POST", "/v1/accounts", "", "198.51.100.1", proto.CreateAccountRequest{
		Username:        username,
		Salt:            salt,
		KDF:             fastTestKDF.Encode(),
		Proof:           hex.EncodeToString(proof),
		WrappedVaultKey: wrapped,
		DeviceKind:      "mac",
	}, &auth)
	if st != http.StatusOK {
		t.Fatalf("create account %s failed: %d %s", username, st, code)
	}
	return auth, vaultKey
}

func TestCloudflareMailerRequestAndErrors(t *testing.T) {
	var gotMethod, gotPath, gotAuth string
	var gotBody map[string]any
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		gotMethod = r.Method
		gotPath = r.URL.Path
		gotAuth = r.Header.Get("Authorization")
		b, _ := io.ReadAll(r.Body)
		_ = json.Unmarshal(b, &gotBody)
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`{"success":true,"errors":[],"result":{}}`))
	}))
	defer ts.Close()

	m := NewCloudflareMailer("acct123", "secret-token-xyz", "noreply@example.org", "Hilltop", "help@example.org").WithBaseURL(ts.URL)
	if err := m.Send(context.Background(), Email{
		To:      "robin@example.org",
		Subject: "Code",
		Text:    "123456",
		HTML:    "<p>123456</p>",
	}); err != nil {
		t.Fatalf("Send failed: %v", err)
	}
	if gotMethod != http.MethodPost || gotPath != "/accounts/acct123/email/sending/send" {
		t.Fatalf("unexpected request: %s %s", gotMethod, gotPath)
	}
	if gotAuth != "Bearer secret-token-xyz" {
		t.Fatalf("unexpected auth header: %q", gotAuth)
	}
	from, ok := gotBody["from"].(map[string]any)
	if !ok || from["address"] != "noreply@example.org" || from["name"] != "Hilltop" {
		t.Fatalf("unexpected from: %#v", gotBody["from"])
	}
	to, ok := gotBody["to"].([]any)
	if !ok || len(to) != 1 || to[0] != "robin@example.org" {
		t.Fatalf("unexpected to: %#v", gotBody["to"])
	}
	if gotBody["reply_to"] != "help@example.org" {
		t.Fatalf("reply_to must be a plain string, got %#v", gotBody["reply_to"])
	}
	if strings.Contains(m.Describe(), "secret-token-xyz") {
		t.Fatalf("Describe leaked token: %s", m.Describe())
	}

	// Account ID is path-escaped in request URL.
	var escapedPath string
	ps := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		escapedPath = r.URL.EscapedPath()
		_, _ = w.Write([]byte(`{"success":true,"errors":[],"result":{}}`))
	}))
	defer ps.Close()
	pm := NewCloudflareMailer("acct/one", "tok", "noreply@example.org", "Hilltop", "").WithBaseURL(ps.URL)
	if err := pm.Send(context.Background(), Email{To: "robin@example.org", Subject: "s", Text: "t", HTML: "h"}); err != nil {
		t.Fatalf("Send with special accountID failed: %v", err)
	}
	if escapedPath != "/accounts/acct%2Fone/email/sending/send" {
		t.Fatalf("expected path-escaped account ID, got %q", escapedPath)
	}

	// Without reply_to, field is omitted.
	noReply := NewCloudflareMailer("a", "t", "f@example.org", "", "")
	if b, _ := json.Marshal(noReply.body(Email{To: "r@example.org"})); strings.Contains(string(b), "reply_to") {
		t.Fatalf("expected reply_to omitted, got %s", b)
	}

	// Non-2xx and success:false both fail without leaking token or recipient.
	for _, tc := range []struct {
		name   string
		status int
		body   string
	}{
		{"http_400", 400, `{"success":false,"errors":[{"message":"bad recipient robin@example.org with secret-token-xyz"}]}`},
		{"http_200_success_false", 200, `{"success":false,"errors":[{"message":"email.sending.error.denied"}]}`},
		{"http_200_bad_json", 200, `not-json`},
	} {
		t.Run(tc.name, func(t *testing.T) {
			es := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				w.WriteHeader(tc.status)
				_, _ = w.Write([]byte(tc.body))
			}))
			defer es.Close()
			em := NewCloudflareMailer("acct", "secret-token-xyz", "f@example.org", "Hilltop", "").WithBaseURL(es.URL)
			err := em.Send(context.Background(), Email{To: "robin@example.org", Subject: "s", Text: "654321", HTML: "h"})
			if err == nil {
				t.Fatal("expected error")
			}
			var me *MailError
			if !errors.As(err, &me) || me.Status != tc.status {
				t.Fatalf("expected MailError status %d, got %v", tc.status, err)
			}
			for _, secret := range []string{"secret-token-xyz", "robin@example.org", "654321"} {
				if strings.Contains(me.Error(), secret) || strings.Contains(me.ForLog(), secret) {
					t.Fatalf("error leaked %q: err=%q log=%q", secret, me.Error(), me.ForLog())
				}
			}
		})
	}
}

func TestCloudflareMailerFromEnv(t *testing.T) {
	t.Setenv(EnvCloudflareAccountID, "")
	t.Setenv(EnvCloudflareEmailToken, "")
	t.Setenv(EnvCloudflareEmailFrom, "")
	t.Setenv(EnvEmailFromName, "")
	t.Setenv(EnvEmailReplyTo, "")

	m, err := CloudflareMailerFromEnv()
	if err != nil || m != nil {
		t.Fatalf("expected (nil, nil), got (%v, %v)", m, err)
	}

	t.Setenv(EnvCloudflareEmailToken, "super-secret-token")
	_, err = CloudflareMailerFromEnv()
	if err == nil || !strings.Contains(err.Error(), EnvCloudflareAccountID) || !strings.Contains(err.Error(), EnvCloudflareEmailFrom) {
		t.Fatalf("expected missing vars error, got %v", err)
	}
	if strings.Contains(err.Error(), "super-secret-token") {
		t.Fatalf("error leaked token: %v", err)
	}

	t.Setenv(EnvCloudflareAccountID, "acct1")
	t.Setenv(EnvCloudflareEmailFrom, "hi@example.org")
	m, err = CloudflareMailerFromEnv()
	if err != nil || m == nil {
		t.Fatalf("expected mailer, got (%v, %v)", m, err)
	}
	if m.fromName != "Hilltop" || m.replyTo != "" {
		t.Fatalf("unexpected defaults: %+v", m)
	}

	t.Setenv(EnvEmailFromName, "Team Room")
	t.Setenv(EnvEmailReplyTo, "reply@example.org")
	m, err = CloudflareMailerFromEnv()
	if err != nil || m.fromName != "Team Room" || m.replyTo != "reply@example.org" {
		t.Fatalf("unexpected custom config: %+v %v", m, err)
	}

	// Invalid CLOUDFLARE_EMAIL_FROM and HILLTOP_EMAIL_REPLY_TO fail fast without echoing values.
	t.Setenv(EnvCloudflareEmailFrom, "not-an-email-secret")
	if _, err := CloudflareMailerFromEnv(); err == nil || !strings.Contains(err.Error(), EnvCloudflareEmailFrom) || strings.Contains(err.Error(), "not-an-email-secret") {
		t.Fatalf("expected invalid from error without value leak, got %v", err)
	}
	t.Setenv(EnvCloudflareEmailFrom, "hi@example.org")
	t.Setenv(EnvEmailReplyTo, "bad-reply-secret")
	if _, err := CloudflareMailerFromEnv(); err == nil || !strings.Contains(err.Error(), EnvEmailReplyTo) || strings.Contains(err.Error(), "bad-reply-secret") {
		t.Fatalf("expected invalid reply_to error without value leak, got %v", err)
	}
}

func TestHealthAndDisabledEmail(t *testing.T) {
	w := newAccountWorld(t)
	var raw map[string]any
	st, _ := w.req("GET", "/v1/health", "", "198.51.100.1", nil, &raw)
	if st != 200 {
		t.Fatalf("health failed: %d", st)
	}
	if _, exists := raw["email"]; exists {
		t.Fatalf("expected email omitted from health when disabled, got %#v", raw)
	}

	auth, vk := makeAccountWithKey(t, w, "robin", "pw-1")
	// Status works and reports enabled: false.
	var status proto.EmailStatusResponse
	if st, code := w.req("GET", "/v1/accounts/email", auth.DeviceToken, "198.51.100.1", nil, &status); st != 200 || status.Enabled {
		t.Fatalf("expected 200 enabled=false, got %d %s %+v", st, code, status)
	}
	// Mutating/sending endpoints return 503 email_unavailable.
	for _, tc := range []struct {
		path string
		body any
	}{
		{"/v1/accounts/email/start", proto.EmailStartRequest{Email: "robin@example.org"}},
		{"/v1/accounts/email/confirm", proto.EmailConfirmRequest{Email: "robin@example.org", Code: "123456", VaultKey: vk}},
		{"/v1/accounts/reset/start", proto.ResetStartRequest{Identifier: "robin"}},
		{"/v1/accounts/reset/verify", proto.ResetVerifyRequest{Identifier: "robin", Code: "123456"}},
		{"/v1/accounts/reset/finish", proto.ResetFinishRequest{ResetToken: cryptokit.Token()}},
	} {
		st, code := w.req("POST", tc.path, auth.DeviceToken, "198.51.100.1", tc.body, nil)
		if st != http.StatusServiceUnavailable || code != proto.ErrEmailUnavailable {
			t.Fatalf("%s expected 503 email_unavailable, got %d %s", tc.path, st, code)
		}
	}

	// Pre-populate email + recovery key directly, verify DELETE works even when mailer is nil.
	if _, err := w.db.db.Exec(`UPDATE accounts SET email='robin@example.org', recovery_vault_key=? WHERE id=?`, vk, auth.AccountID); err != nil {
		t.Fatal(err)
	}
	if st, code := w.req("DELETE", "/v1/accounts/email", auth.DeviceToken, "198.51.100.1", nil, nil); st != 200 {
		t.Fatalf("DELETE email when disabled failed: %d %s", st, code)
	}
	var gotEmail string
	var gotKey []byte
	if err := w.db.db.QueryRow(`SELECT email, recovery_vault_key FROM accounts WHERE id=?`, auth.AccountID).Scan(&gotEmail, &gotKey); err != nil {
		t.Fatal(err)
	}
	if gotEmail != "" || len(gotKey) != 0 {
		t.Fatalf("expected email and recovery key cleared, got %q len=%d", gotEmail, len(gotKey))
	}

	// Enabling mailer sets health.email = true.
	w.srv.Mailer = NewRecordingMailer()
	var h proto.Health
	if st, _ := w.req("GET", "/v1/health", "", "198.51.100.1", nil, &h); st != 200 || !h.Email {
		t.Fatalf("expected health email=true, got %d %+v", st, h)
	}
}

func TestEmailSchemaMigrationFromOlderAccountsTable(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "srv")
	dbPath := filepath.Join(dir, "server.db")
	db, err := Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	db.Close()

	// Recreate accounts without email or recovery_vault_key, and drop email_codes.
	raw, err := sql.Open("sqlite", dsn(dbPath, false))
	if err != nil {
		t.Fatal(err)
	}
	for _, q := range []string{
		`DROP TABLE IF EXISTS email_codes`,
		`DROP TABLE accounts`,
		`CREATE TABLE accounts(
			id TEXT PRIMARY KEY,
			username TEXT UNIQUE NOT NULL,
			salt BLOB NOT NULL,
			kdf TEXT NOT NULL,
			proof_hash TEXT NOT NULL,
			wrapped_vault_key BLOB NOT NULL,
			vault BLOB,
			vault_ver INTEGER NOT NULL DEFAULT 0,
			devices_rev INTEGER NOT NULL DEFAULT 0,
			created_at INTEGER NOT NULL
		)`,
	} {
		if _, err := raw.Exec(q); err != nil {
			t.Fatal(err)
		}
	}
	raw.Close()

	reopened, err := Open(dir)
	if err != nil {
		t.Fatalf("reopen migration failed: %v", err)
	}
	defer reopened.Close()
	hasEmail, err := hasColumn(reopened.db, "accounts", "email")
	if err != nil || !hasEmail {
		t.Fatalf("expected email column after migration: %v %v", hasEmail, err)
	}
	hasRecKey, err := hasColumn(reopened.db, "accounts", "recovery_vault_key")
	if err != nil || !hasRecKey {
		t.Fatalf("expected recovery_vault_key column after migration: %v %v", hasRecKey, err)
	}
	hasCodes, err := hasColumn(reopened.db, "email_codes", "id")
	if err != nil || !hasCodes {
		t.Fatalf("expected email_codes table after migration: %v %v", hasCodes, err)
	}
}

func TestEmailLifecycleNonDisclosureLimitsAndRestore(t *testing.T) {
	w, mailer := newEmailWorld(t)
	alice, aliceVK := makeAccountWithKey(t, w, "alice", "alice-pw")
	bob, bobVK := makeAccountWithKey(t, w, "bob", "bob-pw")

	// Start adding email for Alice (mixed case + spaces normalized).
	if st, code := w.req("POST", "/v1/accounts/email/start", alice.DeviceToken, "198.51.100.1", proto.EmailStartRequest{Email: "  Alice@Example.ORG "}, nil); st != 200 {
		t.Fatalf("email start failed: %d %s", st, code)
	}
	sent := mailer.WaitFor(1, time.Second)
	if len(sent) != 1 || sent[0].To != "alice@example.org" {
		t.Fatalf("unexpected sent mail: %+v", sent)
	}
	code1 := extractCode(t, sent[0])

	// Attempt limit: 5 wrong guesses invalidate the code even if the 6th is right.
	for i := range EmailCodeMaxAttempts {
		st, code := w.req("POST", "/v1/accounts/email/confirm", alice.DeviceToken, "198.51.100.2", proto.EmailConfirmRequest{
			Email: "alice@example.org", Code: "000000", VaultKey: aliceVK,
		}, nil)
		if code1 == "000000" {
			t.Skip("unlikely random code collision")
		}
		if st != http.StatusBadRequest || code != proto.ErrInvalidCode {
			t.Fatalf("attempt %d expected 400 invalid_code, got %d %s", i+1, st, code)
		}
	}
	if st, code := w.req("POST", "/v1/accounts/email/confirm", alice.DeviceToken, "198.51.100.3", proto.EmailConfirmRequest{
		Email: "alice@example.org", Code: code1, VaultKey: aliceVK,
	}, nil); st != http.StatusBadRequest || code != proto.ErrInvalidCode {
		t.Fatalf("expected invalidated code after %d failures, got %d %s", EmailCodeMaxAttempts, st, code)
	}

	// Start again and confirm cleanly.
	if st, code := w.req("POST", "/v1/accounts/email/start", alice.DeviceToken, "198.51.100.1", proto.EmailStartRequest{Email: "alice@example.org"}, nil); st != 200 {
		t.Fatalf("second email start failed: %d %s", st, code)
	}
	code2 := extractCode(t, mailer.WaitFor(2, time.Second)[1])
	var conf proto.EmailConfirmResponse
	if st, code := w.req("POST", "/v1/accounts/email/confirm", alice.DeviceToken, "198.51.100.1", proto.EmailConfirmRequest{
		Email: "ALICE@example.org", Code: code2, VaultKey: aliceVK,
	}, &conf); st != 200 || conf.Email != "alice@example.org" {
		t.Fatalf("email confirm failed: %d %s %+v", st, code, conf)
	}

	// Bob cannot claim Alice's verified email.
	if st, code := w.req("POST", "/v1/accounts/email/start", bob.DeviceToken, "198.51.100.4", proto.EmailStartRequest{Email: "alice@example.org"}, nil); st != http.StatusConflict || code != proto.ErrEmailTaken {
		t.Fatalf("expected 409 email_taken for bob, got %d %s", st, code)
	}

	// Non-disclosure on reset/start: unknown user, user with no email (bob), and
	// user with email (alice) all return identical 200 OK {}.
	for _, id := range []string{"nobody", "bob", "alice"} {
		st, code := w.req("POST", "/v1/accounts/reset/start", "", "198.51.100.10", proto.ResetStartRequest{Identifier: id}, nil)
		if st != 200 || code != "" {
			t.Fatalf("reset/start for %s expected 200, got %d %s", id, st, code)
		}
	}
	sent = mailer.WaitFor(3, time.Second)
	if len(sent) != 3 || sent[2].To != "alice@example.org" {
		t.Fatalf("expected exactly one reset email to alice, got %d: %+v", len(sent), sent)
	}
	resetCode := extractCode(t, sent[2])

	// Non-disclosure on reset/verify: unknown, no-email, wrong code all return 401 no_match.
	for _, tc := range []struct{ id, code string }{
		{"nobody", "123456"},
		{"bob", "123456"},
		{"alice", "999999"},
	} {
		if tc.id == "alice" && tc.code == resetCode {
			tc.code = "888888"
		}
		st, code := w.req("POST", "/v1/accounts/reset/verify", "", "198.51.100.11", proto.ResetVerifyRequest{Identifier: tc.id, Code: tc.code}, nil)
		if st != http.StatusUnauthorized || code != proto.ErrNoMatch {
			t.Fatalf("reset/verify %+v expected 401 no_match, got %d %s", tc, st, code)
		}
	}

	// Verify by email succeeds and returns one-time reset_token + recovery vault_key.
	var vres proto.ResetVerifyResponse
	if st, code := w.req("POST", "/v1/accounts/reset/verify", "", "198.51.100.12", proto.ResetVerifyRequest{
		Identifier: "ALICE@EXAMPLE.ORG", Code: resetCode,
	}, &vres); st != 200 || vres.AccountID != alice.AccountID || vres.Username != "alice" || !bytes.Equal(vres.VaultKey, aliceVK) {
		t.Fatalf("reset/verify failed: %d %s %+v", st, code, vres)
	}
	// Reset code is consumed immediately.
	if st, code := w.req("POST", "/v1/accounts/reset/verify", "", "198.51.100.12", proto.ResetVerifyRequest{
		Identifier: "alice", Code: resetCode,
	}, nil); st != http.StatusUnauthorized || code != proto.ErrNoMatch {
		t.Fatalf("expected consumed reset code to fail, got %d %s", st, code)
	}

	// Finish reset sets new password and creates a new device.
	newSalt := cryptokit.Random(cryptokit.PasswordSaltSize)
	newProof, newWrap, err := cryptokit.StretchPassword("alice-new-pw", newSalt, fastTestKDF)
	if err != nil {
		t.Fatal(err)
	}
	newWrapped, _ := cryptokit.Seal(newWrap, vres.VaultKey, "new-wrap")
	var finished proto.AccountAuthResponse
	if st, code := w.req("POST", "/v1/accounts/reset/finish", "", "198.51.100.12", proto.ResetFinishRequest{
		ResetToken:      vres.ResetToken,
		Salt:            newSalt,
		KDF:             fastTestKDF.Encode(),
		NewProof:        hex.EncodeToString(newProof),
		WrappedVaultKey: newWrapped,
		DeviceKind:      "iphone",
	}, &finished); st != 200 || finished.AccountID != alice.AccountID || finished.DeviceID == alice.DeviceID {
		t.Fatalf("reset/finish failed: %d %s %+v", st, code, finished)
	}
	// Reset token cannot be replayed.
	if st, code := w.req("POST", "/v1/accounts/reset/finish", "", "198.51.100.12", proto.ResetFinishRequest{
		ResetToken:      vres.ResetToken,
		Salt:            newSalt,
		KDF:             fastTestKDF.Encode(),
		NewProof:        hex.EncodeToString(newProof),
		WrappedVaultKey: newWrapped,
	}, nil); st != http.StatusUnauthorized || code != proto.ErrNoMatch {
		t.Fatalf("expected replayed reset token to fail, got %d %s", st, code)
	}

	// Expiry + Sweep + Restore wiping email_codes.
	if st, code := w.req("POST", "/v1/accounts/reset/start", "", "198.51.100.13", proto.ResetStartRequest{Identifier: "alice"}, nil); st != 200 {
		t.Fatalf("reset/start failed: %d %s", st, code)
	}
	expCode := extractCode(t, mailer.WaitFor(4, time.Second)[3])
	// Snapshot while a reset code is pending.
	var snap bytes.Buffer
	if err := Snapshot(w.dir, &snap); err != nil {
		t.Fatal(err)
	}
	restoreDir := filepath.Join(t.TempDir(), "restored")
	if _, err := Restore(restoreDir, &snap); err != nil {
		t.Fatal(err)
	}
	rdb, err := Open(restoreDir)
	if err != nil {
		t.Fatal(err)
	}
	defer rdb.Close()
	var n int
	if err := rdb.db.QueryRow(`SELECT COUNT(*) FROM email_codes`).Scan(&n); err != nil || n != 0 {
		t.Fatalf("expected Restore to wipe email_codes, got count=%d err=%v", n, err)
	}

	// Advance clock past expiry and verify code fails and Sweep removes it.
	w.now = w.now.Add(EmailCodeLife + time.Second)
	if st, code := w.req("POST", "/v1/accounts/reset/verify", "", "198.51.100.14", proto.ResetVerifyRequest{Identifier: "alice", Code: expCode}, nil); st != http.StatusUnauthorized || code != proto.ErrNoMatch {
		t.Fatalf("expected expired code to fail, got %d %s", st, code)
	}
	// Create another expired row and verify Sweep removes it.
	if _, err := w.db.db.Exec(`INSERT INTO email_codes(id,purpose,account_id,email,code_hash,attempts,expires_at) VALUES(?,?,?,?,?,0,?)`,
		cryptokit.ID(), codePurposeAddEmail, bob.AccountID, "bob@example.org", cryptokit.Hash("111111"), w.now.Add(-time.Minute).UnixMilli()); err != nil {
		t.Fatal(err)
	}
	if err := w.db.Sweep(w.now.UnixMilli()); err != nil {
		t.Fatal(err)
	}
	if err := w.db.db.QueryRow(`SELECT COUNT(*) FROM email_codes`).Scan(&n); err != nil || n != 0 {
		t.Fatalf("expected Sweep to clear expired email_codes, got count=%d err=%v", n, err)
	}

	// Send failure on email/start cleans up the pending code and returns 502.
	w.srv.Mailer = failingMailer{err: &MailError{Status: 500, Message: "boom"}}
	if st, code := w.req("POST", "/v1/accounts/email/start", bob.DeviceToken, "198.51.100.15", proto.EmailStartRequest{Email: "bob@example.org"}, nil); st != http.StatusBadGateway || code != proto.ErrEmailFailed {
		t.Fatalf("expected 502 email_failed, got %d %s", st, code)
	}
	if err := w.db.db.QueryRow(`SELECT COUNT(*) FROM email_codes WHERE account_id=?`, bob.AccountID).Scan(&n); err != nil || n != 0 {
		t.Fatalf("expected failed email/start to delete pending code, got count=%d err=%v", n, err)
	}

	// Remove email clears recovery_vault_key, email, and any pending codes.
	_ = bobVK
	if _, err := w.db.db.Exec(`INSERT INTO email_codes(id,purpose,account_id,email,code_hash,attempts,expires_at) VALUES(?,?,?,?,?,0,?)`,
		cryptokit.ID(), codePurposeResetCode, alice.AccountID, "alice@example.org", cryptokit.Hash("222222"), w.now.Add(time.Hour).UnixMilli()); err != nil {
		t.Fatal(err)
	}
	if st, code := w.req("DELETE", "/v1/accounts/email", finished.DeviceToken, "198.51.100.16", nil, nil); st != 200 {
		t.Fatalf("remove email failed: %d %s", st, code)
	}
	var status proto.EmailStatusResponse
	if st, code := w.req("GET", "/v1/accounts/email", finished.DeviceToken, "198.51.100.16", nil, &status); st != 200 || status.Email != "" {
		t.Fatalf("expected empty email after delete, got %d %s %+v", st, code, status)
	}
	if err := w.db.db.QueryRow(`SELECT COUNT(*) FROM email_codes WHERE account_id=?`, alice.AccountID).Scan(&n); err != nil || n != 0 {
		t.Fatalf("expected DELETE email to clear pending codes, got count=%d err=%v", n, err)
	}
}

func TestStartAddEmailRateLimitsTakenProbes(t *testing.T) {
	w, mailer := newEmailWorld(t)
	alice, aliceVK := makeAccountWithKey(t, w, "alice", "alice-pw")
	bob, _ := makeAccountWithKey(t, w, "bob", "bob-pw")
	carol, _ := makeAccountWithKey(t, w, "carol", "carol-pw")
	dave, _ := makeAccountWithKey(t, w, "dave", "dave-pw")
	eve, _ := makeAccountWithKey(t, w, "eve", "eve-pw")

	// Verify Alice's email first.
	if st, code := w.req("POST", "/v1/accounts/email/start", alice.DeviceToken, "198.51.100.1", proto.EmailStartRequest{Email: "alice@example.org"}, nil); st != 200 {
		t.Fatalf("alice start failed: %d %s", st, code)
	}
	code := extractCode(t, mailer.WaitFor(1, time.Second)[0])
	if st, c := w.req("POST", "/v1/accounts/email/confirm", alice.DeviceToken, "198.51.100.1", proto.EmailConfirmRequest{
		Email: "alice@example.org", Code: code, VaultKey: aliceVK,
	}, nil); st != 200 {
		t.Fatalf("alice confirm failed: %d %s", st, c)
	}

	// Per-account limit: Bob hits email_taken EmailStartsPerAccountPerHour times, then 429.
	for i := range EmailStartsPerAccountPerHour {
		st, c := w.req("POST", "/v1/accounts/email/start", bob.DeviceToken, "203.0.113.1", proto.EmailStartRequest{Email: "alice@example.org"}, nil)
		if st != http.StatusConflict || c != proto.ErrEmailTaken {
			t.Fatalf("bob probe %d expected 409 email_taken, got %d %s", i+1, st, c)
		}
	}
	if st, c := w.req("POST", "/v1/accounts/email/start", bob.DeviceToken, "203.0.113.2", proto.EmailStartRequest{Email: "alice@example.org"}, nil); st != http.StatusTooManyRequests || c != proto.ErrLimited {
		t.Fatalf("bob probe %d expected 429 rate_limited, got %d %s", EmailStartsPerAccountPerHour+1, st, c)
	}

	// Per-IP limit across accounts: Carol (5) + Dave (5) fill EmailStartsPerHour (10), Eve hits 429.
	sharedIP := "203.0.113.8"
	for _, acc := range []proto.AccountAuthResponse{carol, dave} {
		for i := range EmailStartsPerAccountPerHour {
			st, c := w.req("POST", "/v1/accounts/email/start", acc.DeviceToken, sharedIP, proto.EmailStartRequest{Email: "alice@example.org"}, nil)
			if st != http.StatusConflict || c != proto.ErrEmailTaken {
				t.Fatalf("shared-ip probe %d expected 409 email_taken, got %d %s", i+1, st, c)
			}
		}
	}
	if st, c := w.req("POST", "/v1/accounts/email/start", eve.DeviceToken, sharedIP, proto.EmailStartRequest{Email: "alice@example.org"}, nil); st != http.StatusTooManyRequests || c != proto.ErrLimited {
		t.Fatalf("eve shared-ip probe expected 429 rate_limited, got %d %s", st, c)
	}
}

type blockingMailer struct {
	started    chan struct{}
	once       sync.Once
	cancelled  atomic.Bool
	sendExited atomic.Bool
}

func (b *blockingMailer) Send(ctx context.Context, _ Email) error {
	b.once.Do(func() { close(b.started) })
	<-ctx.Done()
	b.cancelled.Store(true)
	time.Sleep(30 * time.Millisecond)
	b.sendExited.Store(true)
	return ctx.Err()
}

func (b *blockingMailer) Describe() string { return "blocking (tests)" }

func TestAsyncResetEmailShutdownAndBounds(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "server")
	db, err := Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	srv, err := New(db)
	if err != nil {
		t.Fatal(err)
	}
	srv.TrustProxy = true
	bm := &blockingMailer{started: make(chan struct{})}
	srv.Mailer = bm

	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithCancel(context.Background())
	serveDone := make(chan error, 1)
	go func() { serveDone <- srv.Serve(ctx, ln) }()

	baseURL := "http://" + ln.Addr().String()
	doPost := func(path, ip string, body any) int {
		b, _ := json.Marshal(body)
		req, _ := http.NewRequest(http.MethodPost, baseURL+path, bytes.NewReader(b))
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("X-Forwarded-For", ip)
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			return 0
		}
		defer resp.Body.Close()
		_, _ = io.ReadAll(resp.Body)
		return resp.StatusCode
	}

	// Create an account with verified email + recovery_vault_key directly.
	salt := cryptokit.Random(cryptokit.PasswordSaltSize)
	proof, wrapKey, err := cryptokit.StretchPassword("pw", salt, fastTestKDF)
	if err != nil {
		t.Fatal(err)
	}
	vk := cryptokit.Random(cryptokit.KeySize)
	wrapped, _ := cryptokit.Seal(wrapKey, vk, "w")
	auth, err := db.CreateAccount(proto.CreateAccountRequest{
		Username: "alice", Salt: salt, KDF: fastTestKDF.Encode(),
		Proof: hex.EncodeToString(proof), WrappedVaultKey: wrapped,
	}, time.Now().UnixMilli())
	if err != nil {
		t.Fatal(err)
	}
	if _, err := db.db.Exec(`UPDATE accounts SET email='alice@example.org', recovery_vault_key=? WHERE id=?`, vk, auth.AccountID); err != nil {
		t.Fatal(err)
	}

	// 1. Semaphore saturation drops cleanly and deletes codeID.
	for range MaxConcurrentResetEmails {
		srv.mailSem <- struct{}{}
	}
	if st := doPost("/v1/accounts/reset/start", "198.51.100.1", proto.ResetStartRequest{Identifier: "alice"}); st != http.StatusOK {
		t.Fatalf("saturated reset/start expected 200, got %d", st)
	}
	var n int
	if err := db.db.QueryRow(`SELECT COUNT(*) FROM email_codes WHERE account_id=?`, auth.AccountID).Scan(&n); err != nil || n != 0 {
		t.Fatalf("expected saturated reset/start to delete code row, got count=%d err=%v", n, err)
	}
	for range MaxConcurrentResetEmails {
		<-srv.mailSem
	}

	// 2. Slow in-flight reset send during concurrent requests + Serve() shutdown.
	if st := doPost("/v1/accounts/reset/start", "198.51.100.2", proto.ResetStartRequest{Identifier: "alice"}); st != http.StatusOK {
		t.Fatalf("reset/start expected 200, got %d", st)
	}
	select {
	case <-bm.started:
	case <-time.After(2 * time.Second):
		t.Fatal("blockingMailer never started")
	}

	var reqWG sync.WaitGroup
	for i := range 3 {
		reqWG.Add(1)
		go func(i int) {
			defer reqWG.Done()
			doPost("/v1/accounts/reset/start", "198.51.100."+string(rune('3'+i)), proto.ResetStartRequest{Identifier: "alice"})
		}(i)
	}
	time.Sleep(15 * time.Millisecond)
	cancel()
	if err := <-serveDone; err != nil {
		t.Fatalf("Serve returned error: %v", err)
	}
	reqWG.Wait()

	if !bm.cancelled.Load() {
		t.Fatal("expected Serve shutdown to cancel in-flight mailer context")
	}
	if !bm.sendExited.Load() {
		t.Fatal("expected Serve to wait for in-flight mailer goroutine to exit before returning")
	}
	if err := db.db.QueryRow(`SELECT COUNT(*) FROM email_codes WHERE account_id=?`, auth.AccountID).Scan(&n); err != nil || n != 0 {
		t.Fatalf("expected failed async reset send to delete code row, got count=%d err=%v", n, err)
	}
}
