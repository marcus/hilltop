package cli

import (
	"bytes"
	"context"
	"io"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/marcus/hilltop/internal/meet/server"
)

// An operator copies the secret somewhere else and can put it back.
func TestTheSecretCanBeKeptAndPutBack(t *testing.T) {
	data := filepath.Join(t.TempDir(), "server")
	run := func(stdin string, args ...string) (int, string) {
		var out bytes.Buffer
		code := Run(context.Background(), "hilltop", append([]string{"server"}, args...), strings.NewReader(stdin), &out, io.Discard)
		return code, out.String()
	}
	if code, out := run("", "secret", "--data", data); code != 1 {
		t.Errorf("a server that never ran has a secret: %s", out)
	}
	db, err := server.Open(data)
	if err != nil {
		t.Fatal(err)
	}
	db.Close()
	code, secret := run("", "secret", "--data", data)
	if code != 0 || len(strings.TrimSpace(secret)) != 64 {
		t.Fatal(code, len(secret))
	}
	// runs says what server run prints before it is stopped.
	runs := func() string {
		ctx, stop := context.WithCancel(context.Background())
		stop()
		var out bytes.Buffer
		if code := Run(ctx, "hilltop", []string{"server", "run", "--data", data, "--listen", "127.0.0.1:0"}, strings.NewReader(""), &out, io.Discard); code != 0 {
			t.Errorf("server run exits with %d", code)
		}
		return out.String()
	}
	if out := runs(); !strings.HasPrefix(out, `{"listening":`) || strings.Contains(out, "warning") {
		t.Errorf("a whole server says %s", out)
	}
	// A snapshot restored elsewhere, with the secret put back before it first runs.
	_, snapshot := run("", "snapshot", "--data", data)
	data = filepath.Join(t.TempDir(), "new")
	for _, x := range [][2]string{{"restore", snapshot}, {"restore-secret", secret}} {
		if code, out := run(x[1], x[0], "--data", data); code != 0 {
			t.Fatalf("%s: %s", x[0], out)
		}
	}
	if out := runs(); strings.Contains(out, "warning") {
		t.Errorf("a restored server says %s", out)
	}
	if err := os.Remove(filepath.Join(data, "secret")); err != nil {
		t.Fatal(err)
	}
	if out := runs(); !strings.HasPrefix(out, `{"listening":`) || !strings.Contains(out, `{"warning":`) {
		t.Errorf("without its secret it says %s", out)
	}
	if code, out := run(strings.Repeat("0", 64), "restore-secret", "--data", data, "--json"); code != 1 || !strings.Contains(out, `"bad_secret"`) {
		t.Errorf("another one is taken: %d %s", code, out)
	}
	if code, out := run(secret, "restore-secret", "--data", data, "--json"); code != 0 || strings.Contains(out, strings.TrimSpace(secret)) {
		t.Errorf("%d %s", code, out)
	}
	if out := runs(); strings.Contains(out, "warning") {
		t.Errorf("with it back it says %s", out)
	}
}
