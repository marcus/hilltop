package cli

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/meet/client"
	"github.com/marcus/hilltop/internal/meet/server"
)

func runCLI(t *testing.T, profile, stdin string, argv ...string) (code int, out, errOut string) {
	t.Helper()
	var stdout, stderr bytes.Buffer
	full := append([]string{"--profile", profile}, argv...)
	code = Run(context.Background(), "hilltop", full, strings.NewReader(stdin), &stdout, &stderr)
	return code, stdout.String(), stderr.String()
}

func TestAccountsCLIHelpAndStrictFlags(t *testing.T) {
	profile := filepath.Join(t.TempDir(), "p")
	for _, sub := range [][]string{
		{"account", "--help"},
		{"account", "create", "--help"},
		{"account", "delete", "--help"},
		{"devices", "--help"},
		{"sign-in", "--help"},
		{"sign-out", "--help"},
		{"pair", "--help"},
		{"pair", "start", "--help"},
		{"pair", "status", "--help"},
		{"pair", "approve", "--help"},
		{"pair", "join", "--help"},
		{"remove-device", "--help"},
		{"password", "--help"},
	} {
		code, out, errOut := runCLI(t, profile, "", sub...)
		if code != 0 || !strings.Contains(out, "Usage:") {
			t.Fatalf("%v help failed: code=%d out=%q err=%q", sub, code, out, errOut)
		}
	}

	// Unknown flags must fail strictly, including on top-level `account`.
	code, out, _ := runCLI(t, profile, "", "account", "--bogus", "--json")
	if code == 0 || !strings.Contains(out, `"code":"usage"`) {
		t.Fatalf("expected usage error for unknown flag, got code=%d out=%q", code, out)
	}
	code, out, _ = runCLI(t, profile, "", "account", "--username", "robin", "--json")
	if code == 0 || !strings.Contains(out, `"code":"usage"`) {
		t.Fatalf("expected usage error for `account --username`, got code=%d out=%q", code, out)
	}
	// Password command refuses missing --from-json.
	code, out, _ = runCLI(t, profile, "", "password", "--json")
	if code == 0 || !strings.Contains(out, `"code":"usage"`) {
		t.Fatalf("expected usage error for password without --from-json, got code=%d out=%q", code, out)
	}
}

func TestAccountsCLIFlowAndSecretSafety(t *testing.T) {
	db, err := server.Open(filepath.Join(t.TempDir(), "srv"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	srv, err := server.New(db)
	if err != nil {
		t.Fatal(err)
	}
	ts := httptest.NewServer(srv.Handler())
	defer ts.Close()

	p1 := filepath.Join(t.TempDir(), "p1")
	p2 := filepath.Join(t.TempDir(), "p2")
	p3 := filepath.Join(t.TempDir(), "p3")
	pw1 := "super-secret-pw-1"
	pw2 := "super-secret-pw-2"

	// Status before sign-in.
	code, out, errOut := runCLI(t, p1, "", "account", "--json")
	if code != 0 || !strings.Contains(out, `"signed_in":false`) {
		t.Fatalf("account status failed: code=%d out=%q err=%q", code, out, errOut)
	}

	// Create account with --from-json.
	createJSON, _ := json.Marshal(map[string]string{
		"username": "robin", "password": pw1, "server": ts.URL, "device_name": "Mac", "device_kind": "mac",
	})
	code, out, errOut = runCLI(t, p1, string(createJSON), "account", "create", "--from-json", "--json")
	if code != 0 {
		t.Fatalf("account create failed: code=%d out=%q err=%q", code, out, errOut)
	}
	if strings.Contains(out, pw1) || strings.Contains(out, "vault_key") || strings.Contains(out, "device_token") {
		t.Fatalf("account create leaked secret: %s", out)
	}

	// Start a chat on p1.
	code, out, errOut = runCLI(t, p1, "", "start", "CLI Room", "--name", "Robin", "--json")
	if code != 0 {
		t.Fatalf("start failed: code=%d out=%q err=%q", code, out, errOut)
	}
	var chat client.ChatView
	json.Unmarshal([]byte(out), &chat)

	// Pair p2 via QR pairing (pair start -> pair join in goroutine -> pair status -> pair approve).
	code, out, errOut = runCLI(t, p1, "", "pair", "start", "--json")
	if code != 0 {
		t.Fatalf("pair start failed: code=%d out=%q err=%q", code, out, errOut)
	}
	var sess client.PairingSession
	json.Unmarshal([]byte(out), &sess)

	joinDone := make(chan string, 1)
	go func() {
		payload, _ := json.Marshal(map[string]string{
			"url": sess.URL, "device_name": "iPhone", "device_kind": "iphone",
		})
		c, o, eo := runCLI(t, p2, string(payload), "pair", "join", "--from-json", "--timeout", "10s", "--json")
		if c != 0 {
			joinDone <- "ERR:" + o + eo
			return
		}
		joinDone <- o
	}()

	// Wait for pair status to report requested, however busy the machine is.
	var st client.PairingStatusView
	for end := time.Now().Add(10 * time.Second); time.Now().Before(end); time.Sleep(20 * time.Millisecond) {
		code, out, _ = runCLI(t, p1, "", "pair", "status", sess.ID, "--json")
		if code == 0 {
			json.Unmarshal([]byte(out), &st)
			if st.State == "requested" {
				break
			}
		}
	}
	if st.State != "requested" {
		t.Fatalf("pairing did not reach requested state: %+v", st)
	}

	code, out, errOut = runCLI(t, p1, "", "pair", "approve", sess.ID, "--json")
	if code != 0 {
		t.Fatalf("pair approve failed: code=%d out=%q err=%q", code, out, errOut)
	}
	var app client.ApprovePairingResult
	json.Unmarshal([]byte(out), &app)

	joinedOut := <-joinDone
	if strings.HasPrefix(joinedOut, "ERR:") {
		t.Fatalf("pair join failed: %s", joinedOut)
	}
	if strings.Contains(joinedOut, "vault_key") || strings.Contains(joinedOut, "device_token") {
		t.Fatalf("pair join leaked secret: %s", joinedOut)
	}

	// p2 lists devices.
	code, out, errOut = runCLI(t, p2, "", "devices", "--json")
	if code != 0 {
		t.Fatalf("devices failed: code=%d out=%q err=%q", code, out, errOut)
	}
	var devs client.DevicesView
	json.Unmarshal([]byte(out), &devs)
	if len(devs.Devices) != 2 {
		t.Fatalf("expected 2 devices, got %+v", devs)
	}
	// Non-JSON `devices` prints full 32-hex device IDs.
	code, textOut, errOut := runCLI(t, p2, "", "devices")
	if code != 0 || !strings.Contains(textOut, devs.Devices[0].ID) {
		t.Fatalf("devices text output missing full ID: code=%d out=%q err=%q", code, textOut, errOut)
	}

	// p1 changes password via --from-json.
	chgJSON, _ := json.Marshal(map[string]string{"password": pw1, "new_password": pw2})
	code, out, errOut = runCLI(t, p1, string(chgJSON), "password", "--from-json", "--json")
	if code != 0 || strings.Contains(out, pw1) || strings.Contains(out, pw2) {
		t.Fatalf("password failed or leaked: code=%d out=%q err=%q", code, out, errOut)
	}

	// p1 removes p2.
	remJSON, _ := json.Marshal(map[string]string{"device_id": app.DeviceID, "password": pw2})
	code, out, errOut = runCLI(t, p1, string(remJSON), "remove-device", "--from-json", "--json")
	if code != 0 || strings.Contains(out, pw2) {
		t.Fatalf("remove-device failed or leaked: code=%d out=%q err=%q", code, out, errOut)
	}

	// p3 signs in with pw2 and sees the chat.
	inJSON, _ := json.Marshal(map[string]string{
		"username": "robin", "password": pw2, "server": ts.URL, "device_name": "Linux", "device_kind": "linux",
	})
	code, out, errOut = runCLI(t, p3, string(inJSON), "sign-in", "--from-json", "--json")
	if code != 0 || strings.Contains(out, pw2) {
		t.Fatalf("sign-in failed or leaked: code=%d out=%q err=%q", code, out, errOut)
	}
	code, out, errOut = runCLI(t, p3, "", "chats", "--json")
	if code != 0 || !strings.Contains(out, chat.ID) {
		t.Fatalf("p3 missing chat after sign-in: code=%d out=%q err=%q", code, out, errOut)
	}

	// p3 signs out without a password.
	code, out, errOut = runCLI(t, p3, "", "sign-out", "--json")
	if code != 0 || !strings.Contains(out, `"signed_out":true`) {
		t.Fatalf("sign-out failed: code=%d out=%q err=%q", code, out, errOut)
	}

	// p1 deletes account via --from-json (wrong password fails, valid succeeds and wipes local state).
	badDel, _ := json.Marshal(map[string]string{"password": "wrong"})
	code, out, _ = runCLI(t, p1, string(badDel), "account", "delete", "--from-json", "--json")
	if code == 0 || strings.Contains(out, "wrong") {
		t.Fatalf("account delete with wrong password should fail without echoing secret: code=%d out=%q", code, out)
	}
	delJSON, _ := json.Marshal(map[string]string{"password": pw2})
	code, out, errOut = runCLI(t, p1, string(delJSON), "account", "delete", "--from-json", "--json")
	if code != 0 || !strings.Contains(out, `"deleted":true`) || strings.Contains(out, pw2) {
		t.Fatalf("account delete failed or leaked: code=%d out=%q err=%q", code, out, errOut)
	}
	code, out, _ = runCLI(t, p1, "", "account", "--json")
	if code != 0 || !strings.Contains(out, `"signed_in":false`) {
		t.Fatalf("account should be signed out after delete: code=%d out=%q", code, out)
	}

	// Also verify --password-stdin works on a fresh account reusing the freed username "robin".
	code, out, errOut = runCLI(t, p1, string(createJSON), "account", "create", "--from-json", "--json")
	if code != 0 {
		t.Fatalf("recreating username robin failed: code=%d out=%q err=%q", code, out, errOut)
	}
	code, out, errOut = runCLI(t, p1, pw1+"\n", "account", "delete", "--password-stdin")
	if code != 0 || !strings.Contains(out, "Account deleted.") || strings.Contains(out, pw1) {
		t.Fatalf("account delete --password-stdin failed or leaked: code=%d out=%q err=%q", code, out, errOut)
	}
}
