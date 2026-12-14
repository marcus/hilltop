package cli

import (
	"bytes"
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/marcus/hilltop/internal/app"
)

func TestProfileAndDemoCLIContractAndIsolation(t *testing.T) {
	root := t.TempDir()
	t.Setenv("HOME", filepath.Join(root, "unused-home"))
	state := filepath.Join(root, "profile")
	run := func(input string, args ...string) []byte {
		t.Helper()
		var out, errOut bytes.Buffer
		if Run(context.Background(), args, strings.NewReader(input), &out, &errOut) != 0 || errOut.Len() != 0 {
			t.Fatalf("command failed: %s", errOut.String())
		}
		return out.Bytes()
	}
	if got := string(run("", "--state", state, "profile", "--json")); got != "{\"owner\":\"\",\"agent\":\"\"}\n" {
		t.Fatal("uninitialized profile schema changed")
	}
	run("", "--state", state, "init", "--owner", "Example reader", "--agent", "Oak")
	if got := string(run("", "--state", state, "profile", "--json")); got != "{\"owner\":\"Example reader\",\"agent\":\"Oak\"}\n" {
		t.Fatal("initialized profile schema changed")
	}
	snapshot := func() map[string]string {
		t.Helper()
		files := map[string]string{}
		err := filepath.WalkDir(root, func(path string, entry os.DirEntry, err error) error {
			if err != nil {
				return err
			}
			if !entry.IsDir() {
				b, err := os.ReadFile(path)
				if err != nil {
					return err
				}
				files[path] = string(b)
			}
			return nil
		})
		if err != nil {
			t.Fatal(err)
		}
		return files
	}
	before, _ := json.Marshal(snapshot())
	for _, profile := range []string{state, filepath.Join(root, "absent-profile")} {
		for _, human := range []bool{false, true} {
			args := []string{"--state", profile, "demo", "--json"}
			if human {
				args = append(args, "--file", "-")
			}
			b := run("Keep Share visible.", args...)
			var schema map[string]json.RawMessage
			if json.Unmarshal(b, &schema) != nil || len(schema) != 2 || schema["chat"] == nil || schema["messages"] == nil {
				t.Fatal("demo envelope changed")
			}
			var result app.DemoResult
			decoder := json.NewDecoder(bytes.NewReader(b))
			decoder.DisallowUnknownFields()
			if decoder.Decode(&result) != nil || result.Chat.Status != "connected" || len(result.Messages) != 2+2*boolInt(human) {
				t.Fatal("demo schema or message count invalid")
			}
			if human && result.Messages[2].Body != "Keep Share visible." {
				t.Fatal("stdin message lost")
			}
		}
	}
	// An unusable live state path must not even be inspected by the demo.
	run("", "--state", filepath.Join(state, "state.json", "impossible"), "demo", "--json")
	run("", "demo", "--json")
	if human := string(run("", "demo")); !strings.Contains(human, "Local example") || !strings.Contains(human, "Oak (agent, arrived: true)") || !strings.Contains(human, "Pine (agent, arrived: true)") {
		t.Fatal("human example is not labeled or readable")
	}
	if human := string(run("", "--state", state, "profile")); !strings.Contains(human, "Owner: Example reader") || !strings.Contains(human, "Agent: Oak") {
		t.Fatal("human profile output missing labels")
	}
	after, _ := json.Marshal(snapshot())
	if !bytes.Equal(before, after) {
		t.Fatal("demo changed live files or created state")
	}
	if _, err := os.Stat(filepath.Join(root, "unused-home")); !os.IsNotExist(err) {
		t.Fatal("demo touched the default profile directory")
	}
}

func boolInt(v bool) int {
	if v {
		return 1
	}
	return 0
}

func TestDemoCLIRejectsInvalidInput(t *testing.T) {
	for _, tc := range []struct {
		args  []string
		input string
	}{
		{[]string{"--file", "-"}, ""},
		{[]string{"--file", "-"}, "\xff"},
		{[]string{"--file", "-"}, strings.Repeat("x", 32769)},
		{[]string{"--file", "private-example-file"}, ""},
		{[]string{"--file", ""}, ""},
		{[]string{"--owner", "unused"}, ""},
		{[]string{"extra-argument"}, ""},
	} {
		var out, errOut bytes.Buffer
		args := append([]string{"demo", "--json"}, tc.args...)
		if Run(context.Background(), args, strings.NewReader(tc.input), &out, &errOut) == 0 || out.Len() != 0 {
			t.Fatal("invalid input accepted or produced success output")
		}
		var result map[string]string
		if json.Unmarshal(errOut.Bytes(), &result) != nil || len(result) != 1 || result["error"] == "" || strings.Contains(errOut.String(), "private-example-file") {
			t.Fatal("error schema invalid or input path exposed")
		}
	}
}
