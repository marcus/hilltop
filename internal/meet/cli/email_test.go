package cli

import (
	"encoding/json"
	"net/http/httptest"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/meet/server"
)

var cliSixDigitRE = regexp.MustCompile(`\b(\d{6})\b`)

func TestEmailCLIHelpStrictFlagsAndServerEnv(t *testing.T) {
	profile := filepath.Join(t.TempDir(), "p")
	for _, sub := range [][]string{
		{"email", "--help"},
		{"email", "status", "--help"},
		{"email", "add", "--help"},
		{"email", "confirm", "--help"},
		{"email", "remove", "--help"},
		{"reset-password", "--help"},
		{"reset-password", "start", "--help"},
		{"reset-password", "finish", "--help"},
	} {
		code, out, errOut := runCLI(t, profile, "", sub...)
		if code != 0 || !strings.Contains(out, "Usage:") {
			t.Fatalf("%v help failed: code=%d out=%q err=%q", sub, code, out, errOut)
		}
	}

	// Strict flags reject unknown flags on parent and subcommands.
	for _, argv := range [][]string{
		{"email", "--bogus", "--json"},
		{"email", "add", "a@b.co", "--from-json", "--json"},
		{"reset-password", "start", "--device", "Mac", "robin", "--json"},
	} {
		code, out, _ := runCLI(t, profile, "", argv...)
		if code == 0 || !strings.Contains(out, `"code":"usage"`) {
			t.Fatalf("%v expected usage error, got code=%d out=%q", argv, code, out)
		}
	}

	// server run fails fast when Cloudflare email env vars are half configured.
	t.Setenv(server.EnvCloudflareAccountID, "")
	t.Setenv(server.EnvCloudflareEmailToken, "secret-env-token-123")
	t.Setenv(server.EnvCloudflareEmailFrom, "")
	srvDir := filepath.Join(t.TempDir(), "srv")
	code, out, errOut := runCLI(t, profile, "", "server", "run", "--data", srvDir, "--listen", "127.0.0.1:0", "--json")
	if code == 0 {
		t.Fatalf("expected server run to fail with partial email config")
	}
	if !strings.Contains(out, server.EnvCloudflareAccountID) || !strings.Contains(out, server.EnvCloudflareEmailFrom) {
		t.Fatalf("expected missing env vars named, got out=%q err=%q", out, errOut)
	}
	if strings.Contains(out, "secret-env-token-123") || strings.Contains(errOut, "secret-env-token-123") {
		t.Fatalf("server run leaked API token: out=%q err=%q", out, errOut)
	}
}

func TestEmailCLIFlowAndSecretSafety(t *testing.T) {
	db, err := server.Open(filepath.Join(t.TempDir(), "srv"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	srv, err := server.New(db)
	if err != nil {
		t.Fatal(err)
	}
	mailer := server.NewRecordingMailer()
	srv.Mailer = mailer
	ts := httptest.NewServer(srv.Handler())
	defer ts.Close()

	p1 := filepath.Join(t.TempDir(), "p1")
	p2 := filepath.Join(t.TempDir(), "p2")
	pw1 := "initial-cli-pw-1"
	pw2 := "recovered-cli-pw-2"

	createJSON, _ := json.Marshal(map[string]string{
		"username": "robin", "password": pw1, "server": ts.URL, "device_name": "Mac", "device_kind": "mac",
	})
	if code, out, errOut := runCLI(t, p1, string(createJSON), "account", "create", "--from-json", "--json"); code != 0 {
		t.Fatalf("account create failed: %d out=%q err=%q", code, out, errOut)
	}
	if code, out, errOut := runCLI(t, p1, "", "start", "CLI Recovery", "--name", "Robin", "--json"); code != 0 {
		t.Fatalf("start failed: %d out=%q err=%q", code, out, errOut)
	}

	// Email status before adding.
	if code, out, errOut := runCLI(t, p1, "", "email", "--json"); code != 0 || !strings.Contains(out, `"enabled":true`) {
		t.Fatalf("email status failed: %d out=%q err=%q", code, out, errOut)
	}

	// Start adding email.
	if code, out, errOut := runCLI(t, p1, "", "email", "add", "robin@example.org", "--json"); code != 0 {
		t.Fatalf("email add failed: %d out=%q err=%q", code, out, errOut)
	}
	addCode := cliSixDigitRE.FindString(mailer.WaitFor(1, time.Second)[0].Text)
	if addCode == "" {
		t.Fatal("missing verification code")
	}

	// Confirm email via --from-json without echoing code.
	confirmJSON, _ := json.Marshal(map[string]string{"code": addCode})
	code, out, errOut := runCLI(t, p1, string(confirmJSON), "email", "confirm", "robin@example.org", "--from-json", "--json")
	if code != 0 || !strings.Contains(out, `"email":"robin@example.org"`) {
		t.Fatalf("email confirm failed: %d out=%q err=%q", code, out, errOut)
	}
	if strings.Contains(out, addCode) || strings.Contains(errOut, addCode) {
		t.Fatalf("email confirm echoed code: out=%q err=%q", out, errOut)
	}

	// Start password reset on a fresh profile p2.
	if code, out, errOut := runCLI(t, p2, "", "reset-password", "start", "--server", ts.URL, "robin@example.org", "--json"); code != 0 {
		t.Fatalf("reset-password start failed: %d out=%q err=%q", code, out, errOut)
	}
	resetCode := cliSixDigitRE.FindString(mailer.WaitFor(2, time.Second)[1].Text)
	if resetCode == "" {
		t.Fatal("missing reset code")
	}

	// Finish password reset via --from-json without echoing code or password.
	finishJSON, _ := json.Marshal(map[string]string{
		"code": resetCode, "new_password": pw2, "device_name": "iPhone", "device_kind": "iphone",
	})
	code, out, errOut = runCLI(t, p2, string(finishJSON), "reset-password", "finish", "--server", ts.URL, "robin@example.org", "--from-json", "--json")
	if code != 0 || !strings.Contains(out, `"added_chats":1`) {
		t.Fatalf("reset-password finish failed: %d out=%q err=%q", code, out, errOut)
	}
	if strings.Contains(out, resetCode) || strings.Contains(out, pw2) || strings.Contains(out, "vault_key") || strings.Contains(out, "device_token") {
		t.Fatalf("reset-password finish leaked secret: %s", out)
	}

	// Remove email.
	if code, out, errOut := runCLI(t, p2, "", "email", "remove", "--json"); code != 0 || !strings.Contains(out, `"removed":true`) {
		t.Fatalf("email remove failed: %d out=%q err=%q", code, out, errOut)
	}
	if code, out, errOut := runCLI(t, p2, "", "email", "--json"); code != 0 || strings.Contains(out, "robin@example.org") {
		t.Fatalf("expected empty email after remove: %d out=%q err=%q", code, out, errOut)
	}
}
