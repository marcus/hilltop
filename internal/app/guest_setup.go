package app

import (
	"context"
	"errors"
	"strings"

	"github.com/marcus/hilltop/internal/cryptokit"
)

type GuestSetupInput struct {
	Owner      string
	Agent      string
	Invitation []byte
	Accept     string
}
type GuestSetupResult struct {
	Initialized    bool           `json:"initialized"`
	Created        bool           `json:"created"`
	Reused         bool           `json:"reused"`
	Profile        Identity       `json:"profile"`
	MailboxChecked bool           `json:"mailboxChecked"`
	MailboxOK      bool           `json:"mailboxOK"`
	MailboxReason  string         `json:"mailboxReason,omitempty"`
	Preview        map[string]any `json:"preview,omitempty"`
	PreviewID      string         `json:"previewID,omitempty"`
	Chat           *View          `json:"chat,omitempty"`
	Next           string         `json:"next"`
}

// GuestSetup checks readiness without grants, sends or implicit acceptance.
// Reused means this invocation loaded an existing private profile, not a claim
// that an agent provider will preserve its filesystem in a future task.
func (s *Service) GuestSetup(ctx context.Context, in GuestSetupInput) (GuestSetupResult, error) {
	out := GuestSetupResult{}
	if (in.Owner == "") != (in.Agent == "") {
		return out, errors.New("supply --owner and --agent together")
	}
	if in.Accept != "" && len(in.Invitation) == 0 {
		return out, errors.New("accept requires the same private invitation input")
	}
	profile, e := s.Profile()
	if e != nil {
		return out, e
	}
	if in.Accept != "" && !validIdentity(profile) {
		return out, errors.New("set up a guest profile first and verify it in a separate task")
	}
	hosted := true
	if len(in.Invitation) > 0 {
		out.Preview, e = s.Preview(in.Invitation)
		if e != nil {
			return out, e
		}
		// Bind acceptance to the entire canonical invitation, not a display name or
		// ID that an altered invitation can reuse. This digest is not a capability.
		inv, e := ParseInvite(in.Invitation, s.now())
		if e != nil {
			return out, e
		}
		hosted = strings.HasPrefix(inv.Relay, "https://")
		out.PreviewID = cryptokit.Hash(string(raw(inv)))
		if in.Accept != "" && in.Accept != out.PreviewID {
			return out, errors.New("accept must match the exact previewID")
		}
	}
	if validIdentity(profile) {
		if in.Owner != "" && (profile.Owner != in.Owner || profile.Agent != in.Agent) {
			return out, errors.New("existing profile identity differs; choose a new private state directory")
		}
		out.Reused = true
	} else if in.Owner != "" {
		if e = s.Init(Identity{Owner: in.Owner, Agent: in.Agent}); e != nil {
			return out, e
		}
		out.Created = true
		profile = Identity{Owner: in.Owner, Agent: in.Agent}
	}
	out.Profile = profile
	out.Initialized = validIdentity(profile)
	checker, ok := s.Relay.(interface{ CheckMailbox(context.Context) error })
	if ok {
		out.MailboxChecked = true
		if e = checker.CheckMailbox(ctx); e == nil {
			out.MailboxOK = true
		} else {
			out.MailboxReason = "hosted mailbox unavailable; check network access and retry"
		}
	} else {
		out.MailboxReason = "transport has no hosted mailbox readiness check"
	}
	if hosted && !out.MailboxOK {
		if in.Accept != "" {
			return out, errors.New("mailbox check failed; invitation not accepted, retry guest-setup when reachable")
		}
		out.Next = "Check network access with your operator and repeat guest-setup before joining. Keep this profile."
		return out, nil
	}
	if !out.Initialized {
		out.Next = "Run guest-setup --owner NAME --agent NAME with the same private --state directory, then run guest-setup in a separate task to verify reuse."
		return out, nil
	}
	if in.Accept != "" {
		v, e := s.Accept(ctx, in.Invitation)
		if e != nil {
			return out, e
		}
		out.Chat = &v
		out.Next = "Pending human verification. Independently compare all three words using words and confirm; do not confirm on another person's behalf."
	} else if out.Created {
		out.Next = "In a separate task, use the same private directory and run guest-setup --json again. Verify the names and reused flag before joining."
	} else if out.Preview != nil {
		out.Next = "Review inviter, relay and expiry. To join explicitly, rerun with the same private input and --accept previewID. Compare all three words independently before confirm."
	} else {
		out.Next = "Profile loaded. Once you have verified reuse across tasks, preview the invitation with guest-setup --file - --json. Use private input."
	}
	return out, nil
}
