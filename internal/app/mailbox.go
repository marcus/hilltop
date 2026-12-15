package app

import (
	"encoding/hex"
	"encoding/json"
	"errors"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/relay"
)

// SenderGrant is a private, installation-local creation capability. It is never
// copied into invitations or attached to requests other than hosted creation.
type SenderGrant struct {
	Relay string `json:"relay"`
	Token string `json:"token"`
}
type MailboxView struct {
	Configured    bool   `json:"configured"`
	Relay         string `json:"relay"`
	SupportsLinks bool   `json:"supportsLinks,omitempty"`
}

func NewSenderGrant() (SenderGrant, []string, error) {
	if !relay.ValidApprovedOrigin() {
		return SenderGrant{}, nil, errors.New("invalid approved mailbox origin")
	}
	g := SenderGrant{Relay: relay.ApprovedOrigin, Token: cryptokit.Token()}
	return g, []string{cryptokit.Hash(g.Token)}, nil
}
func (s *Service) Mailbox() (MailboxView, error) {
	var v MailboxView
	err := s.read(func(st *State) error {
		if st.Mailbox != nil {
			v.Configured = true
			v.Relay = st.Mailbox.Relay
			v.SupportsLinks = supportsInvitationLink(2, v.Relay)
		}
		return nil
	})
	return v, err
}
func (s *Service) ImportMailbox(b []byte) (MailboxView, error) {
	var g SenderGrant
	if len(b) > 4096 || json.Unmarshal(b, &g) != nil || g.Relay != relay.ApprovedOrigin || !relay.ValidApprovedOrigin() {
		return MailboxView{}, errors.New("invalid sender grant or mailbox origin")
	}
	token, err := hex.DecodeString(g.Token)
	if err != nil || len(token) != 32 {
		return MailboxView{}, errors.New("invalid sender grant")
	}
	err = s.update(func(st *State) error { st.Mailbox = &g; return nil })
	if err != nil {
		return MailboxView{}, err
	}
	return s.Mailbox()
}
