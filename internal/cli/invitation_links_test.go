package cli

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/marcus/hilltop/internal/app"
	"github.com/marcus/hilltop/internal/relay"
	"github.com/marcus/hilltop/internal/storage"
)

type hostedLinkTransport struct {
	service *relay.Service
	calls   int
}

func (r *hostedLinkTransport) Call(_ context.Context, base string, req relay.Request) (relay.Response, error) {
	r.calls++
	if base != relay.ApprovedOrigin {
		return relay.Response{}, context.Canceled
	}
	return r.service.Call(req)
}

func TestCLIHostedInvitationLinks(t *testing.T) {
	root := t.TempDir()
	g, hashes, err := app.NewSenderGrant()
	if err != nil {
		t.Fatal("generate disposable grant")
	}
	r := &hostedLinkTransport{service: &relay.Service{Store: storage.File{Dir: filepath.Join(root, "mailbox")}, Hosted: true, SenderHashes: hashes}}
	var captured []byte
	invoke := func(state string, input []byte, machine, success bool, args ...string) []byte {
		t.Helper()
		argv := append([]string{"--state", filepath.Join(root, state)}, args...)
		if machine {
			argv = append(argv, "--json")
		}
		var out, diagnostic bytes.Buffer
		code := run(t.Context(), argv, bytes.NewReader(input), &out, &diagnostic, r)
		captured = append(captured, out.Bytes()...)
		captured = append(captured, diagnostic.Bytes()...)
		if success {
			if code != 0 || diagnostic.Len() != 0 {
				t.Fatal("unexpected CLI refusal", args[0])
			}
			return bytes.Clone(out.Bytes())
		}
		if code == 0 || out.Len() != 0 || diagnostic.Len() == 0 {
			t.Fatal("expected CLI refusal", args[0])
		}
		if machine {
			var result map[string]string
			if json.Unmarshal(diagnostic.Bytes(), &result) != nil || result["error"] == "" {
				t.Fatal("missing structured CLI error")
			}
		}
		return nil
	}
	grant, _ := json.Marshal(g)
	invoke("host", grant, true, true, "mailbox", "--file", "-")
	for _, side := range []string{"host", "guest", "other"} {
		invoke(side, nil, true, true, "init", "--owner", "Synthetic "+side, "--agent", "Example agent")
	}
	path := filepath.Join(root, "link")
	for _, args := range [][]string{
		{"invite", "--link"},
		{"invite", "--link", "--out", "-"},
		{"invite", "--link", "--out", path, "--relay", "http://127.0.0.1:8787"},
		{"invite", "--out", path, "--link", "--protocol", "1"},
		{"invite", "--link", "--out", path, "--relay", "https://example.invalid"},
		{"preview", "--link", "--file", "-"},
	} {
		invoke("host", nil, true, false, args...)
	}
	if r.calls != 0 || string(invoke("host", nil, true, true, "status")) != "[]\n" {
		t.Fatal("invalid link creation had side effects")
	}
	var host app.View
	creation := invoke("host", nil, true, true, "invite", "--link", "--out", path, "--agent", "Example host agent")
	if json.Unmarshal(creation, &host) != nil || !host.CanCopyLink || host.Local.Agent != "Example host agent" {
		t.Fatal("CLI link capability or agent choice")
	}
	link, err := storage.ReadPrivate(path)
	if err != nil {
		t.Fatal("read private link")
	}
	info, err := os.Stat(path)
	if err != nil || info.Mode().Perm() != 0600 {
		t.Fatal("link file permissions")
	}
	const prefix = "https://hilltop.opentangle.com/invite/#v2."
	if !bytes.HasPrefix(link, []byte(prefix)) {
		t.Fatal("link encoding")
	}
	payload, err := base64.RawURLEncoding.DecodeString(string(link[len(prefix):]))
	var invitation app.Invite
	if err != nil || json.Unmarshal(payload, &invitation) != nil || invitation.ID != host.ID || invitation.Expires != host.Expires || bytes.Contains(payload, []byte(g.Token)) {
		t.Fatal("link invitation or grant isolation")
	}
	calls := r.calls
	copyPath, filePath := filepath.Join(root, "copy"), filepath.Join(root, "file")
	invoke("host", nil, false, true, "invite-file", host.ID, "--link", "--out", copyPath)
	copyLink, err := storage.ReadPrivate(copyPath)
	if err != nil || !bytes.Equal(link, copyLink) {
		t.Fatal("repeated CLI copy changed invitation")
	}
	invoke("host", nil, true, false, "invite-file", host.ID, "--link", "--out", copyPath)
	invoke("host", nil, true, false, "invite-file", host.ID, "--link", "--out", "-")
	invoke("host", nil, true, true, "invite-file", host.ID, "--out", filePath)
	oldFile, err := storage.ReadPrivate(filePath)
	if err != nil || !bytes.Equal(payload, oldFile) {
		t.Fatal("file and link differ")
	}
	// The same private-file and stdin paths serve both formats before setup.
	for _, input := range [][]byte{link, oldFile, append(bytes.Clone(link), '\n')} {
		preview := invoke("uninitialized", input, true, true, "preview", "--file", "-")
		var result struct {
			ID      string       `json:"id"`
			Inviter app.Identity `json:"inviter"`
		}
		if json.Unmarshal(preview, &result) != nil || result.ID != host.ID || result.Inviter != host.Local {
			t.Fatal("CLI preview shape")
		}
	}
	invoke("guest", nil, false, true, "preview", "--file", path)
	if r.calls != calls {
		t.Fatal("CLI copy or preview contacted mailbox")
	}
	if err := os.Chmod(copyPath, 0644); err != nil {
		t.Fatal("change disposable permissions")
	}
	invoke("guest", nil, true, false, "preview", "--file", copyPath)
	invoke("guest", nil, false, false, "accept", "--file", copyPath)
	for _, invalid := range [][]byte{
		bytes.Replace(link, []byte("https:"), []byte("http:"), 1),
		append(bytes.Clone(link), '='),
		[]byte(strings.Repeat("x", 32769)),
	} {
		invoke("guest", invalid, true, false, "preview", "--file", "-")
		invoke("guest", invalid, false, false, "accept", "--file", "-")
	}
	if r.calls != calls || string(invoke("guest", nil, true, true, "status")) != "[]\n" {
		t.Fatal("invalid input had side effects")
	}
	var guest app.View
	if json.Unmarshal(invoke("guest", nil, true, true, "accept", "--file", path, "--agent", "Example guest agent"), &guest) != nil || guest.CanCopyLink || guest.Local.Agent != "Example guest agent" || guest.Peer != host.Local {
		t.Fatal("CLI link acceptance")
	}
	invoke("guest", link, true, true, "accept", "--file", "-")
	invoke("guest", oldFile, false, true, "accept", "--file", "-")
	invoke("other", link, true, false, "accept", "--file", "-")
	invoke("host", nil, true, true, "sync", host.ID)
	var views []map[string]any
	if json.Unmarshal(invoke("host", nil, true, true, "status", host.ID), &views) != nil || len(views) != 1 {
		t.Fatal("status shape")
	}
	if _, present := views[0]["canCopyLink"]; present {
		t.Fatal("consumed link capability must be omitted")
	}
	invoke("host", nil, true, false, "invite-file", host.ID, "--link", "--out", filepath.Join(root, "consumed"))
	for _, private := range [][]byte{link, []byte(invitation.Token), []byte(g.Token)} {
		if bytes.Contains(captured, private) {
			t.Fatal("private invitation or grant in CLI output")
		}
	}
}

func TestCLILoopbackFilesDoNotAdvertiseLinks(t *testing.T) {
	// Run the public entry point for local queries and refusal before transport.
	root := filepath.Join(t.TempDir(), "state")
	invoke := func(input []byte, success bool, args ...string) []byte {
		t.Helper()
		var out, diagnostic bytes.Buffer
		code := Run(t.Context(), append([]string{"--json", "--state", root}, args...), bytes.NewReader(input), &out, &diagnostic)
		if (code == 0) != success {
			t.Fatal("unexpected CLI result", args[0])
		}
		return bytes.Clone(out.Bytes())
	}
	invoke(nil, true, "init", "--owner", "Synthetic host", "--agent", "Example agent")
	invoke(nil, false, "invite", "--link", "--out", filepath.Join(root, "refused"), "--relay", "http://127.0.0.1:8787")
	if string(invoke(nil, true, "status")) != "[]\n" {
		t.Fatal("unsupported link left pending state")
	}
	var help map[string]string
	if json.Unmarshal(invoke(nil, true, "--help"), &help) != nil || !strings.Contains(help["help"], "--link") || !strings.Contains(help["help"], "preview --file FILE|-") {
		t.Fatal("link help missing")
	}
}
