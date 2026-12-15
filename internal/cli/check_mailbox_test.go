package cli

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"os"
	"testing"

	"github.com/marcus/hilltop/internal/relay"
)

type mailboxCheck struct {
	relay.Transport
	err error
}

func (m mailboxCheck) CheckMailbox(context.Context) error { return m.err }

func TestMailboxCheckNeedsNoProfile(t *testing.T) {
	state := t.TempDir() + "/absent"
	for _, failed := range []bool{false, true} {
		var out, diag bytes.Buffer
		var transport mailboxCheck
		if failed {
			transport.err = errors.New("network unavailable")
		}
		exit := run(t.Context(), []string{"check-mailbox", "--state", state, "--json"}, bytes.NewReader(nil), &out, &diag, transport)
		if failed {
			if exit == 0 || out.Len() != 0 || !json.Valid(diag.Bytes()) {
				t.Fatal("expected a structured error")
			}
		} else {
			var result struct {
				OK    bool
				Relay string
			}
			if exit != 0 || diag.Len() != 0 || json.Unmarshal(out.Bytes(), &result) != nil || !result.OK || result.Relay != relay.ApprovedOrigin {
				t.Fatal("unexpected mailbox result")
			}
		}
		if _, err := os.Stat(state); !os.IsNotExist(err) {
			t.Fatal("check touched profile")
		}
	}
}

func TestGuestProxyOption(t *testing.T) {
	state := t.TempDir() + "/unused"
	var out, diag bytes.Buffer
	call := func(args ...string) int {
		out.Reset()
		diag.Reset()
		return run(t.Context(), append([]string{"--state", state, "--json"}, args...), bytes.NewReader(nil), &out, &diag, mailboxCheck{})
	}
	if call("check-mailbox", "--use-https-proxy") != 0 || !bytes.Contains(out.Bytes(), []byte(`"proxy":true`)) {
		t.Fatal("missing selected route")
	}
	if call("check-mailbox") != 0 || bytes.Contains(out.Bytes(), []byte("proxy")) {
		t.Fatal("route persisted")
	}
	if call("--use-https-proxy", "invite", "--out", state) != 1 || !bytes.Contains(diag.Bytes(), []byte("direct connection")) {
		t.Fatal("hosted invitation should be refused before creating state")
	}
	if _, err := os.Stat(state); !os.IsNotExist(err) {
		t.Fatal("unexpected guest state")
	}
}
