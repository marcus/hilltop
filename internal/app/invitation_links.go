package app

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"time"

	"github.com/marcus/hilltop/internal/relay"
)

// These public pilot locations deliberately do not follow custom mailbox builds.
const invitationLinkPrefix = "https://hilltop.opentangle.com/invite/#v2."
const invitationLinkRelay = "https://relay.hilltop.opentangle.com"
const maxInvitationJSON = 8192
const maxInvitationLink = len(invitationLinkPrefix) + (maxInvitationJSON*8+5)/6

func unsupportedInvitationLink() error {
	return errors.New("invitation links require the public hosted v2 mailbox; use a private invitation file for other mailboxes")
}

func supportsInvitationLink(version int, base string) bool {
	return version == 2 && base == invitationLinkRelay && relay.ApprovedOrigin == invitationLinkRelay
}

func decodeInvitationLink(b []byte) ([]byte, error) {
	invalid := errors.New("invalid invitation link; use the complete public hosted v2 link or a private invitation file")
	if len(b) > maxInvitationLink || !bytes.HasPrefix(b, []byte(invitationLinkPrefix)) {
		return nil, invalid
	}
	encoded := b[len(invitationLinkPrefix):]
	decoded, err := base64.RawURLEncoding.Strict().DecodeString(string(encoded))
	// Comparing the encoding also refuses embedded newlines and noncanonical input.
	if err != nil || len(decoded) > maxInvitationJSON || base64.RawURLEncoding.EncodeToString(decoded) != string(encoded) {
		return nil, invalid
	}
	return decoded, nil
}

// InviteLinkWithAgent validates link support before creating any local or remote
// invitation. It otherwise follows the file invitation's creation and retry rules.
func (s *Service) InviteLinkWithAgent(ctx context.Context, base string, ttl time.Duration, version int, agent *string) (View, []byte, error) {
	return s.inviteWithAgent(ctx, base, ttl, version, agent, true)
}

func (s *Service) invitationExportable(c *Conversation) bool {
	return c.Group == nil && c.Side == 0 && !c.Closed && c.Peer.Owner == "" && s.now().Unix() < c.Expires
}

func (s *Service) canCopyLink(c *Conversation) bool {
	if !s.invitationExportable(c) || !supportsInvitationLink(c.Invitation.Version, c.Invitation.Relay) {
		return false
	}
	b, err := json.Marshal(c.Invitation)
	if err != nil {
		return false
	}
	_, err = parseInviteJSON(b, s.now())
	return err == nil
}

// ExportInviteLink re-encodes the saved invitation; it never creates a new chat,
// refreshes its deadline or contacts the mailbox.
func (s *Service) ExportInviteLink(id string) ([]byte, error) {
	var out []byte
	err := s.read(func(st *State) error {
		c, err := lookup(st, id)
		if err != nil {
			return err
		}
		if !s.invitationExportable(c) {
			return errors.New("invitation no longer exportable")
		}
		if !supportsInvitationLink(c.Invitation.Version, c.Invitation.Relay) {
			return unsupportedInvitationLink()
		}
		b, err := json.Marshal(c.Invitation)
		if err != nil {
			return err
		}
		if _, err = parseInviteJSON(b, s.now()); err != nil {
			return err
		}
		out = []byte(invitationLinkPrefix + base64.RawURLEncoding.EncodeToString(b))
		return nil
	})
	return out, err
}
