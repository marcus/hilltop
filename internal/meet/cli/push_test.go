package cli

import (
	"path/filepath"
	"strings"
	"testing"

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

	for _, k := range []string{server.EnvAPNsProductionKey, server.EnvAPNsProductionKeyID, server.EnvAPNsSandboxKey, server.EnvAPNsSandboxKeyID, server.EnvAppleTeamID, server.EnvAPNsTopic} {
		t.Setenv(k, "")
	}
	if code, out, _ := runCLI(t, profile, "", "server", "push-test", "--token", token, "--env", "production", "--json"); code == 0 || !strings.Contains(out, server.EnvAPNsProductionKey) || strings.Contains(out, token) {
		t.Fatalf("push-test without keys: %d %q", code, out)
	}
	// Half set up, the server says so instead of starting without push. A key
	// pasted where its path belongs is not repeated.
	t.Setenv(server.EnvAPNsProductionKey, "pasted-secret-key")
	code, out, errOut := runCLI(t, profile, "", "server", "run", "--data", filepath.Join(t.TempDir(), "srv"), "--listen", "127.0.0.1:0", "--json")
	if code == 0 || !strings.Contains(out, `"code":"push_config"`) || !strings.Contains(out, server.EnvAppleTeamID) || strings.Contains(out+errOut, "pasted-secret-key") {
		t.Fatalf("half set up: %d %q %q", code, out, errOut)
	}
}
