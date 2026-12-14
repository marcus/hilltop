package main

import (
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
	"testing"
)

// Only the three fixture executables are on PATH. Each run reopens private state.
func TestCLI(t *testing.T) {
	root := t.TempDir()
	bin := filepath.Join(t.TempDir(), "hilltop-clara")
	build := exec.Command("go", "build", "-p", "2", "-o", bin, ".")
	build.Env = append(os.Environ(), "CGO_ENABLED=0", "GOMAXPROCS=2")
	if data, err := build.CombinedOutput(); err != nil {
		t.Fatalf("build: %s", data)
	}
	dir := filepath.Join(root, "links")
	state := filepath.Join(root, "profile")
	contextFile := filepath.Join(dir, "sender.json")
	t.Setenv("PATH", root)
	t.Setenv("HOME", root)
	t.Setenv("COMMS_AGENT_ID", pine)
	t.Setenv("COMMS_CONTEXT", filepath.Join(root, "ambient.json"))
	t.Setenv("FIXTURE_CONTEXT", contextFile)
	t.Setenv("FIXTURE_PROFILE", state)
	t.Setenv("FIXTURE_SENDER", sender)
	t.Setenv("FIXTURE_DEST", oak)
	t.Setenv("FIXTURE_ID", first)
	t.Setenv("FIXTURE_COUNT", "0")
	write := func(path, data string, mode os.FileMode) {
		t.Helper()
		if err := os.WriteFile(path, []byte(data), mode); err != nil {
			t.Fatal(err)
		}
	}
	write(filepath.Join(root, "hilltop"), `#!/bin/sh
[ "$1" = --state ] && [ "$2" = "$FIXTURE_PROFILE" ] && [ "$4" = "$FIXTURE_ID" ] && [ "$5" = --json ] || exit 1
v='{"id":"'"$4"'","status":"connected","local":{"agent":"Oak"},"messages":'"$FIXTURE_COUNT"'}'
case "$3" in
  status) echo "[$v]" ;;
  sync) echo "$v" ;;
  history) echo '[{"id":"0123456789abcdef0123456789abcdef","outgoing":false}]' ;;
  *) exit 1 ;;
esac
`, 0700)
	write(filepath.Join(root, "clara-ui"), `#!/bin/sh
[ "$*" = "agent comms Oak --json" ] || exit 1
printf '{"comms":{"name":"Oak","handle":"oak","id":"%s"}}' "$FIXTURE_DEST"
`, 0700)
	write(filepath.Join(root, "comms"), `#!/bin/sh
[ "$COMMS_CONTEXT" = "$FIXTURE_CONTEXT" ] && [ -z "$COMMS_AGENT_ID" ] || exit 1
[ "$1 $2 $3 $4" = "--no-auto-start --as $FIXTURE_SENDER --json" ] || exit 1
if [ "$5 $6" = "agent get" ]; then
  printf '{"data":{"id":"%s"}}' "$7"
elif [ "$5 $6" = "send $FIXTURE_DEST" ]; then
  printf '{"data":{"id":"msg_fixture","author_id":"%s","recipient_ids":["%s"]}}' "$FIXTURE_SENDER" "$6"
else
  exit 1
fi
`, 0700)
	invoke := func(wantError bool, args ...string) report {
		t.Helper()
		argv := append([]string{"--dir", dir, "--state", state}, args...)
		data, err := exec.CommandContext(t.Context(), bin, append(argv, "--json")...).CombinedOutput()
		var got report
		if json.Unmarshal(data, &got) != nil || (err != nil) != wantError || (got.Error != "") != wantError {
			t.Fatalf("%s returned unexpected JSON or exit status: %v %+v", args[0], err, got)
		}
		return got
	}
	invoke(false, "bind", first, "Oak")
	invoke(true, "bind", first, "Pine")
	invoke(true, "once", "--as", sender)
	write(contextFile, `{"agent_id":"`+sender+`","client_id":"fixture"}`, 0600)
	invoke(true, "once")
	invoke(true, "once", "--as", oak)
	invoke(true, "once", "--as", "handle")
	t.Setenv("FIXTURE_COUNT", "1")
	if invoke(false, "once", "--as", sender).Delivered[first] != 1 {
		t.Fatal("missing delivery")
	}
	if len(invoke(false, "once", "--as", sender).Delivered) != 0 {
		t.Fatal("duplicate after restart")
	}
	if invoke(false, "status").Links[first].Cursor != 1 {
		t.Fatal("missing progress")
	}
	if err := os.Chmod(contextFile, 0644); err != nil {
		t.Fatal(err)
	}
	invoke(true, "once", "--as", sender)
	invoke(false, "unbind", first)
	data, _ := json.Marshal(invoke(false, "list"))
	if string(data) != `{"links":{}}` {
		t.Fatal("list should be empty")
	}
}
