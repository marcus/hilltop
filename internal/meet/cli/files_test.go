package cli

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/marcus/hilltop/internal/meet/client"
	"github.com/marcus/hilltop/internal/meet/server"
)

// An agent sends a file and fetches one with nothing but the command, and what
// it reads says how.
func TestFilesFromTheCommand(t *testing.T) {
	data := filepath.Join(t.TempDir(), "server")
	db, err := server.Open(data)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	s, _ := server.New(db)
	h := httptest.NewServer(s.Handler())
	defer h.Close()
	root := t.TempDir()
	try := func(who, stdin string, args ...string) (int, string, string) {
		var out, errs bytes.Buffer
		code := Run(context.Background(), "hilltop", append([]string{"--profile", filepath.Join(root, who)}, args...), strings.NewReader(stdin), &out, &errs)
		return code, out.String(), errs.String()
	}
	run := func(who, stdin string, args ...string) string {
		t.Helper()
		code, out, errs := try(who, stdin, args...)
		if code != 0 {
			t.Fatalf("%q: %s%s", args, out, errs)
		}
		return out
	}
	into := func(out string, v any) {
		t.Helper()
		if err := json.Unmarshal([]byte(out), v); err != nil {
			t.Fatalf("%v: %s", err, out)
		}
	}
	run("robin", "", "server", "use", h.URL)
	run("sam", "", "server", "use", h.URL)
	var chat client.ChatView
	into(run("robin", "", "start", "Tiny Kart", "--name", "Robin", "--json"), &chat)
	var link client.LinkView
	into(run("robin", "", "invite", chat.ID, "--json"), &link)
	run("sam", "", "join", link.URL, "--name", "Sam")
	run("sam", "", "bring", chat.ID, "--agent", "Scout")

	one, two := filepath.Join(root, "laps one.csv"), filepath.Join(root, "two.txt")
	os.WriteFile(one, []byte("lap,time\n"), 0644)
	os.WriteFile(two, []byte("two"), 0644)
	var m client.Message
	into(run("robin", "", "send", chat.ID, "Lap times", "--file", one, "--file="+two, "--json"), &m)
	if m.Pending || len(m.Files) != 2 || m.Files[0].Name != "laps one.csv" || m.Files[1].Name != "two.txt" {
		t.Fatalf("%+v", m)
	}

	out := run("sam", "", "catch-up", chat.ID, "--as", "Scout")
	want := "    Lap times\n    File: laps one.csv, 9 bytes\n    File: two.txt, 3 bytes\n    To get it: fetch " + chat.ID[:8] + " " + m.ID[:8] + "\n"
	if !strings.Contains(out, want) {
		t.Fatalf("catch-up printed:\n%s\nwant in it:\n%s", out, want)
	}
	// The command it was given, as it was given.
	paths := strings.Split(strings.TrimSpace(run("sam", "", "fetch", chat.ID[:8], m.ID[:8])), "\n")
	if len(paths) != 2 {
		t.Fatalf("fetch printed %q", paths)
	}
	if b, _ := os.ReadFile(paths[0]); string(b) != "lap,time\n" {
		t.Fatalf("the first file reads %q", b)
	}
	if out := run("sam", "", "messages", chat.ID); !strings.Contains(out, "File: two.txt, 3 bytes, at "+paths[1]+"\n") || strings.Contains(out, "To get it") {
		t.Errorf("after fetching:\n%s", out)
	}
	if out := run("sam", "", "prompt", chat.ID); !strings.Contains(out, "--file PATH") || !strings.Contains(out, "fetch "+chat.ID+" MESSAGE") {
		t.Errorf("the prompt does not say how:\n%s", out)
	}

	// As an app does it: nothing in the process list, and lines of progress.
	chosenID := "0123456789abcdef0123456789abcdef"
	in, _ := json.Marshal(map[string]any{"id": chosenID, "files": []string{two}})
	into(run("sam", string(in), "send", chat.ID, "--from-json", "--json"), &m)
	if m.ID != chosenID || m.Text != "" || m.Summary != "two.txt" {
		t.Errorf("from JSON: %+v", m)
	}
	textID := "fedcba9876543210fedcba9876543210"
	into(run("sam", "", "send", chat.ID, "Hello by ID", "--id", textID, "--json"), &m)
	if m.ID != textID || m.Text != "Hello by ID" {
		t.Errorf("--id: %+v", m)
	}
	if code, out, _ := try("sam", "", "send", chat.ID, "Bad ID", "--id", "not-hex", "--json"); code != 1 || !strings.Contains(out, `"bad_id"`) {
		t.Errorf("bad --id: %d %s", code, out)
	}
	if code, out, _ := try("sam", `{"id":"`+textID+`","text":"hi"}`, "send", chat.ID, "--from-json", "--id", chosenID, "--json"); code != 1 || !strings.Contains(out, `"usage"`) {
		t.Errorf("mismatched ids: %d %s", code, out)
	}
	in, _ = json.Marshal(map[string]any{"text": "no id"})
	into(run("sam", string(in), "send", chat.ID, "--from-json", "--json"), &m)
	if m.Text != "no id" || m.ID == "" {
		t.Errorf("from JSON without id: %+v", m)
	}
	// Re-assign m to the file message before the fetch check below.
	var ms0 []client.Message
	into(run("sam", "", "messages", chat.ID, "--json"), &ms0)
	for _, x := range ms0 {
		if x.ID == chosenID {
			m = x
		}
	}
	lines := strings.Split(strings.TrimSpace(run("robin", "", "sync")+run("robin", "", "fetch", chat.ID, m.ID, m.Files[0].ID, "--progress", "--json")), "\n")
	var p struct{ Progress client.Progress }
	into(lines[1], &p)
	var files []client.File
	into(lines[len(lines)-1], &files)
	if p.Progress.Total != 3 || p.Progress.File != m.Files[0].ID || len(files) != 1 || files[0].Path == "" {
		t.Errorf("progress printed %q", lines)
	}

	// What went wrong is said where the message is.
	s.FilesSpace = 1
	code, out, errs := try("robin", "", "send", chat.ID, "--file", one)
	if code != 1 || errs != "" || !strings.Contains(out, "Not sent. There’s no room") || !strings.Contains(out, "`retry`") {
		t.Errorf("no room: %d %s%s", code, out, errs)
	}
	var ms []client.Message
	into(run("robin", "", "messages", chat.ID, "--json"), &ms)
	failed := ms[len(ms)-1]
	if out := run("robin", "", "messages", chat.ID); !strings.Contains(out, "(not sent. There’s no room") {
		t.Errorf("the list hides a failure:\n%s", out)
	}
	run("robin", "", "take-back", chat.ID, failed.ID)
	s.FilesSpace = 1 << 30
	run("robin", "", "send", chat.ID, "--file", one)

	// An operator can delete what a chat holds while the server runs.
	// It says how many, and isn't taken in by a wrong ID or folder.
	elsewhere := filepath.Join(root, "elsewhere")
	for _, args := range [][]string{{strings.Repeat("ab", 16), "--data", data}, {chat.ID, "--data", elsewhere}} {
		if code, out, _ := try("robin", "", append([]string{"server", "delete-files"}, args...)...); code != 1 {
			t.Errorf("%q: %s", args, out)
		}
	}
	if _, err := os.Stat(elsewhere); err == nil {
		t.Error("it made a server in the wrong folder")
	}
	if out := run("robin", "", "server", "delete-files", chat.ID, "--data", data); out != "Deleted 4 files. The chat carries on.\n" {
		t.Errorf("deleting: %s", out)
	}
	run("sam", "", "sync")
	into(run("sam", "", "messages", chat.ID, "--json"), &ms)
	if code, out, _ := try("sam", "", "fetch", chat.ID, ms[len(ms)-1].ID, "--json"); code != 1 || !strings.Contains(out, `"file_gone"`) {
		t.Errorf("fetching what was deleted: %s", out)
	}
	for _, args := range [][]string{{"send", chat.ID}, {"fetch", chat.ID}, {"fetch", chat.ID, m.ID, "--preview", "huge"}, {"retry", chat.ID}, {"server", "delete-files", "--data", data}} {
		if code, out, _ := try("sam", "", append(args, "--json")...); code != 1 || !strings.Contains(out, `"usage"`) {
			t.Errorf("%q: %s", args, out)
		}
	}
}

func TestSpace(t *testing.T) {
	for in, want := range map[string]int64{"0": 0, "20GB": 20 << 30, "1.5 gb": 3 << 29, "500MB": 500 << 20, "1TB": 1 << 40} {
		if got, err := space(in); err != nil || got != want {
			t.Errorf("%q is %d %v", in, got, err)
		}
	}
	for _, in := range []string{"", "20", "-1GB", "lots", "NaN GB", "inf TB", "99999999999TB"} {
		if got, err := space(in); err == nil {
			t.Errorf("%q was taken as %d", in, got)
		}
	}
}
