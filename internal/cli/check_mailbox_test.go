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
