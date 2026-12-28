package cli

import (
	"bytes"
	"context"
	"crypto/rand"
	"crypto/rsa"
	"crypto/x509"
	"encoding/json"
	"encoding/pem"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/meet/proto"
	"github.com/marcus/hilltop/internal/meet/server"
)

func TestPushCLIHelpFlagsAndServerEnv(t *testing.T) {
	profile := filepath.Join(t.TempDir(), "p")
	for _, argv := range [][]string{{"push"}, {"push", "register"}, {"push", "unregister"}, {"push", "sync"}, {"push", "wake"}, {"push", "read-marks"}, {"server", "push-test"}} {
		if code, out, errOut := runCLI(t, profile, "", append(argv, "--help")...); code != 0 || !strings.Contains(out, "Usage:") {
			t.Fatalf("%v --help: %d %q %q", argv, code, out, errOut)
		}
	}
	token := strings.Repeat("ab", 32)
	for _, argv := range [][]string{
		{"push"}, {"push", "bogus"}, {"push", "register", "--token", token}, {"push", "wake"}, {"push", "sync", "--tag", "00"},
		{"server", "push-test", "--token", token}, {"server", "push-test", "--token", "zz", "--env", "production"},
		{"server", "push-test", "--token", token, "--env", "production", "--tag", "short"},
	} {
		if code, out, _ := runCLI(t, profile, "", append(argv, "--json")...); code == 0 || !strings.Contains(out, `"code":"usage"`) {
			t.Fatalf("%v: %d %q", argv, code, out)
		}
	}

	// With no server and no chats, these still answer.
	if code, out, _ := runCLI(t, profile, "", "push", "register", "--token", token, "--env", "production", "--json"); code != 0 || !strings.Contains(out, `"registered":true`) || strings.Contains(out, token) {
		t.Fatalf("register: %d %q", code, out)
	}
	if code, out, _ := runCLI(t, profile, "", "push", "wake", "--tag", strings.Repeat("0", 32), "--json"); code != 0 || !strings.Contains(out, `"found":false`) || !strings.Contains(out, `"should_notify":false`) {
		t.Fatalf("wake: %d %q", code, out)
	}
	if code, out, _ := runCLI(t, profile, "", "push", "wake", "--tag", strings.Repeat("0", 32), "--background", "--json"); code != 0 || !strings.Contains(out, `"found":false`) || !strings.Contains(out, `"should_notify":false`) {
		t.Fatalf("background wake: %d %q", code, out)
	}
	if code, out, _ := runCLI(t, profile, "", "push", "unregister", "--json"); code != 0 || !strings.Contains(out, `"registered":false`) {
		t.Fatalf("unregister: %d %q", code, out)
	}
	fcmToken := "dK3xAbC123:APA91bE-fG_hI0123456789MixedCase"
	if code, out, _ := runCLI(t, profile, "", "push", "register", "--token", fcmToken, "--env", "android", "--json"); code != 0 || !strings.Contains(out, `"environment":"android"`) || strings.Contains(out, fcmToken) {
		t.Fatalf("android register: %d %q", code, out)
	}
	if code, out, _ := runCLI(t, profile, "", "push", "unregister", "--json"); code != 0 || !strings.Contains(out, `"registered":false`) {
		t.Fatalf("android unregister: %d %q", code, out)
	}

	for _, k := range []string{server.EnvAPNsProductionKey, server.EnvAPNsProductionKeyID, server.EnvAPNsSandboxKey, server.EnvAPNsSandboxKeyID, server.EnvAppleTeamID, server.EnvAPNsTopic, server.EnvFCMKey} {
		t.Setenv(k, "")
	}
	if code, out, _ := runCLI(t, profile, "", "server", "push-test", "--token", token, "--env", "production", "--json"); code == 0 || !strings.Contains(out, server.EnvAPNsProductionKey) || strings.Contains(out, token) {
		t.Fatalf("push-test without keys: %d %q", code, out)
	}
	if code, out, _ := runCLI(t, profile, "", "server", "push-test", "--token", fcmToken, "--env", "android", "--json"); code == 0 || !strings.Contains(out, server.EnvFCMKey) || strings.Contains(out, fcmToken) {
		t.Fatalf("android push-test without key: %d %q", code, out)
	}
	// Half set up, the server says so instead of starting without push. A key
	// pasted where its path belongs is not repeated.
	t.Setenv(server.EnvAPNsProductionKey, "pasted-secret-key")
	code, out, errOut := runCLI(t, profile, "", "server", "run", "--data", filepath.Join(t.TempDir(), "srv"), "--listen", "127.0.0.1:0", "--json")
	if code == 0 || !strings.Contains(out, `"code":"push_config"`) || !strings.Contains(out, server.EnvAppleTeamID) || strings.Contains(out+errOut, "pasted-secret-key") {
		t.Fatalf("half set up: %d %q %q", code, out, errOut)
	}
	t.Setenv(server.EnvAPNsProductionKey, "")
	t.Setenv(server.EnvFCMKey, `{"private_key":"pasted-fcm-secret"}`)
	code, out, errOut = runCLI(t, profile, "", "server", "run", "--data", filepath.Join(t.TempDir(), "srv2"), "--listen", "127.0.0.1:0", "--json")
	if code == 0 || !strings.Contains(out, `"code":"push_config"`) || !strings.Contains(out, server.EnvFCMKey) || strings.Contains(out+errOut, "pasted-fcm-secret") {
		t.Fatalf("bad fcm key: %d %q %q", code, out, errOut)
	}

	// With a valid Google service account key, server run reports fcm on its
	// startup line and /v1/health lists "android".
	rsaKey, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	der, _ := x509.MarshalPKCS8PrivateKey(rsaKey)
	sa, _ := json.Marshal(map[string]string{
		"type":         "service_account",
		"project_id":   "tiny-kart",
		"private_key":  string(pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: der})),
		"client_email": "hilltop@tiny-kart.iam.gserviceaccount.com",
	})
	saPath := filepath.Join(t.TempDir(), "fcm.json")
	if err := os.WriteFile(saPath, sa, 0600); err != nil {
		t.Fatal(err)
	}
	t.Setenv(server.EnvFCMKey, saPath)
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	var stdout, stderr bytes.Buffer
	ready := make(chan string, 1)
	done := make(chan int, 1)
	go func() {
		w := lineTap{buf: &stdout, first: ready}
		done <- Run(ctx, "hilltop", []string{"server", "run", "--data", filepath.Join(t.TempDir(), "srv3"), "--listen", "127.0.0.1:0"}, strings.NewReader(""), &w, &stderr)
	}()
	var firstLine string
	select {
	case firstLine = <-ready:
	case <-time.After(5 * time.Second):
		t.Fatalf("server did not start: %q %q", stdout.String(), stderr.String())
	}
	var started map[string]string
	if err := json.Unmarshal([]byte(firstLine), &started); err != nil || started["push"] != "fcm, android (project tiny-kart)" {
		t.Fatalf("startup line: %q (%v)", firstLine, err)
	}
	res, err := http.Get(started["listening"] + "/v1/health")
	if err != nil {
		t.Fatal(err)
	}
	var health proto.Health
	json.NewDecoder(res.Body).Decode(&health)
	res.Body.Close()
	if len(health.Push) != 1 || health.Push[0] != "android" {
		t.Fatalf("health push: %v", health.Push)
	}
	cancel()
	if rc := <-done; rc != 0 {
		t.Fatalf("server exited %d: %q", rc, stderr.String())
	}
}

type lineTap struct {
	buf   *bytes.Buffer
	first chan string
	sent  bool
}

func (l *lineTap) Write(p []byte) (int, error) {
	n, err := l.buf.Write(p)
	if !l.sent {
		if line, _, ok := strings.Cut(l.buf.String(), "\n"); ok {
			l.sent = true
			l.first <- line
		}
	}
	return n, err
}
