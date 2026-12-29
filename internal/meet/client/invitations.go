package client

import (
	"context"
	"database/sql"
	"encoding/json"
	"slices"
	"strings"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/meet/proto"
)

// Someone with an account can be invited by username. The app of whoever
// invites them makes a link as for anyone, and leaves it with the server sealed
// to that person's contact key. docs/guides/active/meeting-protocol.md says what
// the server learns.

const (
	invitationsConfig   = "invitations"     // those waiting for an answer, as last heard
	pushDeviceTagConfig = "push_device_tag" // what a push about one of them carries
)

// waitingInvitation is one as this profile keeps it. Its link never leaves it.
type waitingInvitation struct {
	InvitationView
	Secret []byte `json:"secret"`
}

// InvitationView is an invitation by username that waits for an answer. In an
// event it may also be one that no longer does, with State "gone" and only its ID.
type InvitationView struct {
	ID       string `json:"id"`
	Group    string `json:"group_title,omitempty"` // empty for a chat without a title
	From     string `json:"from,omitempty"`
	Username string `json:"username,omitempty"` // whose account it is from, says the server
	Server   string `json:"server,omitempty"`
	At       int64  `json:"at,omitempty"`
	Expires  int64  `json:"expires,omitempty"`
	State    string `json:"state,omitempty"`
}

// SentInvitation is all that whoever invited someone is told.
type SentInvitation struct {
	Username string `json:"username"`
	State    string `json:"state"` // sent
}

// ErrPeopleOnly refuses an agent, which has no username and invites nobody by one.
var ErrPeopleOnly = fail("people_only", "Invitations by username are between people. An agent can make a link with `invite CHAT`.")

// onlyAgents says that this profile is an agent's own: it is in a chat, and
// nobody has said who the person here is.
func (c *Client) onlyAgents() (yes bool) {
	if acc := c.loadAccount(); acc != nil && acc.Name != "" || c.Profile().Name != "" {
		return false
	}
	c.Store.View(func(tx *sql.Tx) error { return tx.QueryRow(`SELECT EXISTS(SELECT 1 FROM chats)`).Scan(&yes) })
	return
}

// invitee is the account of the person here.
func (c *Client) invitee() (*AccountState, error) {
	acc, err := c.requireAccount()
	if err == nil && c.onlyAgents() {
		err = ErrPeopleOnly
	}
	return acc, err
}

func invitationRefusal(err error) error {
	switch refusal(err) {
	case proto.ErrNoUser:
		return fail(proto.ErrNoUser, "Nobody with that username can be invited. Check how it's spelled, or send a link.")
	case proto.ErrAlreadyIn:
		return fail(proto.ErrAlreadyIn, "They are here already.")
	case proto.ErrOnlyChat:
		return errOnlyChat
	case proto.ErrLimited:
		return fail(proto.ErrLimited, "That's a lot of usernames in one hour. Try again later, or send a link.")
	case proto.ErrForbidden:
		return fail("offline", "Hilltop is still adding this chat to your account. Try again in a moment.")
	}
	return accountRefusal(err)
}

// invites checks that a server knows invitations by username.
func (c *Client) invites(ctx context.Context, server string) error {
	h, err := c.health(ctx, server)
	if err != nil {
		return accountRefusal(errOffline)
	}
	if h.Invitations == 0 {
		return fail("old_server", "This server can't do invitations by username yet. Whoever runs it has to update it. A link works.")
	}
	return nil
}

func (c *Client) inviterAccount(ctx context.Context) (*AccountState, error) {
	acc := c.loadAccount()
	if acc == nil {
		return nil, fail("needs_account", "To invite someone by username you need an account too. Create one or sign in, or send a link.")
	}
	return acc, c.invites(ctx, acc.HomeServer)
}

// InviteUser invites someone by username, to a chat or to the group it is in.
// It says that the invitation was sent, and nothing about what became of it.
func (c *Client) InviteUser(ctx context.Context, ref, username, history string) (*SentInvitation, error) {
	return c.InviteUserWith(ctx, ref, username, Inviting{History: history})
}

// InviteUserWith is InviteUser with everything an invitation can have.
func (c *Client) InviteUserWith(ctx context.Context, ref, username string, with Inviting) (*SentInvitation, error) {
	username, err := normalizeAndCheckUsername(username)
	if err != nil {
		return nil, err
	}
	ch, err := c.active(ref)
	if err != nil {
		return nil, err
	}
	enter := ""
	if ch.Group != "" {
		if !ch.Open {
			_, err := c.Invite(ctx, ref, "", "") // which says why not
			return nil, err
		}
		enter = ch.ID
	}
	first, err := c.ofGroup(ch)
	if err != nil {
		return nil, err
	}
	if first.Person == "" || c.onlyAgents() {
		return nil, ErrPeopleOnly
	}
	if err := c.mayBring(ctx, first); err != nil {
		return nil, err
	}
	acc := c.loadAccount()
	if acc != nil && acc.HomeServer != first.Server {
		return nil, fail("needs_account", "Your account is on another server than this chat, and usernames can't be found from one server to another. Send a link.")
	}
	if acc, err = c.inviterAccount(ctx); err != nil {
		return nil, err
	}
	var found proto.FoundUser
	if err := c.call(ctx, "POST", first.Server, "/v1/usernames/find", c.chatBearer(first), proto.FindUser{Username: username, Chat: first.ID}, &found); err != nil {
		return nil, invitationRefusal(err)
	}
	if with.History == "" {
		with.History = "now"
	}
	id := c.linkFor(first, username, enter, with)
	if id != "" {
		c.Sync(ctx, first.ID) // it may still wait to go out, or have ended meanwhile
		id = c.linkFor(first, username, enter, with)
	}
	if id == "" {
		l, err := c.InviteWith(ctx, ref, with)
		if err != nil {
			return nil, err
		}
		id = l.ID
		if err := c.Store.Update(func(tx *sql.Tx) error {
			_, err := tx.Exec(`UPDATE links SET for_username=? WHERE chat=? AND id=?`, username, first.ID, id)
			return err
		}); err != nil {
			return nil, err
		}
	}
	var secret []byte
	var waits bool
	if err := c.Store.View(func(tx *sql.Tx) error {
		return tx.QueryRow(`SELECT secret, EXISTS(SELECT 1 FROM outbox WHERE chat=?1 AND op=?3 AND ref=?2) FROM links WHERE chat=?1 AND id=?2`, first.ID, id, opLink).Scan(&secret, &waits)
	}); err != nil {
		return nil, err
	}
	if waits {
		return nil, accountRefusal(errOffline)
	}
	note, _ := json.Marshal(proto.InvitationNote{Secret: secret, Title: c.title(first.ID), From: inviterName(c, first)})
	box, err := cryptokit.Box(found.Contact, note, proto.InvitationBox(id))
	if err != nil {
		return nil, fail("bad_server", "The server's answer made no sense. Send a link.")
	}
	if err := c.call(ctx, "POST", first.Server, "/v1/chats/"+first.ID+"/invitations", c.chatBearer(first), proto.SendInvitation{ID: id, Username: username, Box: box}, nil); err != nil {
		return nil, invitationRefusal(err)
	}
	return &SentInvitation{Username: username, State: "sent"}, nil
}

// linkFor finds the link this person already made for someone, so that asking
// twice is one invitation. One that ends soon is left alone.
func (c *Client) linkFor(ch *chatRow, username, enter string, with Inviting) (id string) {
	c.Store.View(func(tx *sql.Tx) error {
		return tx.QueryRow(`SELECT id FROM links WHERE chat=? AND made_by=? AND for_username=? AND history=? AND enter=? AND only_chat=? AND state='open' AND secret IS NOT NULL AND expires>? ORDER BY expires DESC LIMIT 1`,
			ch.ID, ch.Seat, username, with.History, enter, with.OnlyChat, c.now()+7*24*3600*1000).Scan(&id)
	})
	return
}

// --- Being invited ---

func invitationsTx(tx *sql.Tx) (list []waitingInvitation) {
	var raw string
	tx.QueryRow(`SELECT value FROM config WHERE key=?`, invitationsConfig).Scan(&raw)
	json.Unmarshal([]byte(raw), &list)
	return
}

func saveInvitationsTx(tx *sql.Tx, list []waitingInvitation) error {
	b, _ := json.Marshal(list)
	_, err := tx.Exec(`INSERT INTO config VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value`, invitationsConfig, string(b))
	return err
}

// waitingInvitations are those this profile knows of that haven't run out.
func (c *Client) waitingInvitations() (list []waitingInvitation) {
	c.Store.View(func(tx *sql.Tx) error { list = invitationsTx(tx); return nil })
	return slices.DeleteFunc(list, func(i waitingInvitation) bool { return i.Expires <= c.now() })
}

// fetchInvitations asks the home server what waits for an answer, and whether
// this account is open to more.
func (c *Client) fetchInvitations(ctx context.Context) error {
	acc, err := c.requireAccount()
	if err != nil {
		return err
	}
	var res proto.InvitationsResponse
	if err := c.call(ctx, "GET", acc.HomeServer, "/v1/invitations", acc.DeviceToken, nil, &res); err != nil {
		return err
	}
	// Restored from a time when this account was open. Its person has closed it
	// since, so it closes again. Nothing opens one that way.
	if closed := acc.InvitationsRev > 0 && !acc.OpenToInvitations && !acc.AskInvitations; closed && res.Open && res.Rev-acc.InvitationsRev > proto.RestoredInvitations/2 {
		res = proto.InvitationsResponse{}
		if err := c.call(ctx, "PUT", acc.HomeServer, "/v1/invitations", acc.DeviceToken, proto.PutInvitations{}, &res); err != nil {
			return err
		}
	}
	return c.keepInvitations(acc, res)
}

func (c *Client) keepInvitations(acc *AccountState, res proto.InvitationsResponse) error {
	list := []waitingInvitation{}
	for _, i := range res.Invitations {
		b, err := cryptokit.Unbox(proto.ContactKey(acc.VaultKey), i.Box, proto.InvitationBox(i.ID))
		var note proto.InvitationNote
		if err != nil || json.Unmarshal(b, &note) != nil {
			continue
		}
		if id, _, _, err := proto.LinkParts(note.Secret); err != nil || id != i.ID {
			continue // the server ends an invitation with its link, so it has to be that one
		}
		list = append(list, waitingInvitation{InvitationView{ID: i.ID, Group: note.Title, From: note.From, Username: i.Username,
			Server: acc.HomeServer, At: i.At, Expires: i.Expires}, note.Secret})
	}
	return c.Store.Update(func(tx *sql.Tx) error {
		now, err := loadAccountTx(tx)
		if err != nil || now == nil || now.DeviceID != acc.DeviceID {
			return err // signed out meanwhile
		}
		if res.Rev <= now.InvitationsRev {
			return nil // an answer that a newer one overtook, or nothing new
		}
		for _, i := range invitationsTx(tx) {
			// Joining got no answer. The server may have let them in, and only
			// this device can finish it.
			var unfinished bool
			tx.QueryRow(`SELECT EXISTS(SELECT 1 FROM config WHERE key=?)`, "join:"+i.ID).Scan(&unfinished)
			if unfinished && !slices.ContainsFunc(list, func(x waitingInvitation) bool { return x.ID == i.ID }) {
				list = append(list, i)
			}
		}
		now.InvitationsRev, now.OpenToInvitations, now.AskInvitations = res.Rev, res.Open, !res.Chosen
		if err := saveAccountTx(tx, now); err != nil {
			return err
		}
		return saveInvitationsTx(tx, list)
	})
}

// Invitations lists what waits for an answer. Without a connection it is what
// this profile last heard.
func (c *Client) Invitations(ctx context.Context) ([]InvitationView, error) {
	if _, err := c.invitee(); err != nil {
		return nil, err
	}
	if !c.Local {
		if err := c.fetchInvitations(ctx); err != nil && err != errOffline {
			return nil, accountRefusal(err)
		}
	}
	out := []InvitationView{}
	for _, i := range c.waitingInvitations() {
		out = append(out, i.InvitationView)
	}
	return out, nil
}

// invitation finds one by its ID or the start of it.
func (c *Client) invitation(ctx context.Context, id string) (*waitingInvitation, *AccountState, error) {
	acc, err := c.invitee()
	if err != nil {
		return nil, nil, err
	}
	for try := range 2 {
		for _, i := range c.waitingInvitations() {
			if i.ID == id || len(id) >= 4 && strings.HasPrefix(i.ID, id) {
				return &i, acc, nil
			}
		}
		if try == 0 {
			if err := c.fetchInvitations(ctx); err != nil {
				return nil, nil, accountRefusal(err)
			}
		}
	}
	return nil, nil, errNoInvitation
}

var errNoInvitation = fail("no_invitation", "This invitation has ended, or was answered on another device.")

// forgetInvitation drops one that has been answered here.
func (c *Client) forgetInvitation(id string) {
	c.Store.Update(func(tx *sql.Tx) error {
		return saveInvitationsTx(tx, slices.DeleteFunc(invitationsTx(tx), func(i waitingInvitation) bool { return i.ID == id }))
	})
}

// Accept joins with an invitation, just as its link would.
func (c *Client) Accept(ctx context.Context, id, name, icon string) (*ChatView, error) {
	i, acc, err := c.invitation(ctx, id)
	if err != nil {
		return nil, err
	}
	v, err := c.Join(ctx, proto.FormatLink(acc.HomeServer, i.Secret), name, "", icon)
	if e, ok := err.(*Error); ok {
		switch e.Code {
		case proto.ErrLinkUsed, proto.ErrLinkRevoked, proto.ErrLinkExpired, "link_unknown":
			c.forgetInvitation(i.ID)
			return nil, errNoInvitation
		case "already_here":
			c.forgetInvitation(i.ID)
		case "offline":
			return nil, fail("offline", "Hilltop could not reach the server. Check your connection and try again. The invitation is still good.")
		}
	}
	if err != nil {
		return nil, err
	}
	c.forgetInvitation(i.ID)
	return v, nil
}

// Ignore turns an invitation down without a word to whoever sent it. That group
// can't ask again.
func (c *Client) Ignore(ctx context.Context, id string) error {
	i, acc, err := c.invitation(ctx, id)
	if err != nil {
		return err
	}
	if err := c.call(ctx, "POST", acc.HomeServer, "/v1/invitations/"+i.ID+"/ignore", acc.DeviceToken, nil, nil); err != nil {
		return accountRefusal(err)
	}
	c.forgetInvitation(i.ID)
	return nil
}

// OpenToInvitations says whether others can invite this account by username.
func (c *Client) OpenToInvitations(ctx context.Context, open bool) (*AccountView, error) {
	acc, err := c.invitee()
	if err != nil {
		return nil, err
	}
	if err := c.invites(ctx, acc.HomeServer); err != nil {
		return nil, err
	}
	var req proto.PutInvitations
	if open {
		req.Contact, _ = cryptokit.Public(proto.ContactKey(acc.VaultKey))
	}
	var res proto.InvitationsResponse
	if err := c.call(ctx, "PUT", acc.HomeServer, "/v1/invitations", acc.DeviceToken, req, &res); err != nil {
		return nil, accountRefusal(err)
	}
	if err := c.keepInvitations(acc, res); err != nil {
		return nil, err
	}
	v := c.Account()
	return &v, nil
}

// toldInvitations is what a listener has said about invitations so far.
type toldInvitations struct {
	waiting          []string
	known, open, ask bool
}

// news compares what the profile knows now with what was told, and remembers it.
func (t *toldInvitations) news(c *Client) (out []Event) {
	acc := c.loadAccount()
	if acc == nil {
		*t = toldInvitations{}
		return nil
	}
	var now []string
	for _, i := range c.waitingInvitations() {
		if now = append(now, i.ID); !slices.Contains(t.waiting, i.ID) {
			v := i.InvitationView
			out = append(out, Event{Type: "invitation", Invitation: &v})
		}
	}
	for _, id := range t.waiting {
		if !slices.Contains(now, id) {
			out = append(out, Event{Type: "invitation", Invitation: &InvitationView{ID: id, State: "gone"}})
		}
	}
	known := acc.InvitationsRev > 0
	if t.known != known || t.open != acc.OpenToInvitations || t.ask != acc.AskInvitations {
		v := acc.view()
		out = append(out, Event{Type: "account", Account: &v})
	}
	*t = toldInvitations{now, known, acc.OpenToInvitations, acc.AskInvitations}
	return out
}

// invitationWake is PushWake for a push that says someone invited this person.
func (c *Client) invitationWake(ctx context.Context, v *PushWakeView) (*PushWakeView, error) {
	v.Found = true
	before := c.waitingInvitations()
	if !c.Local {
		err := c.fetchInvitations(ctx)
		if refusal(err) == proto.ErrDeviceRemoved {
			v.DeviceRemoved = true
			return v, nil
		}
		v.Offline = err != nil
	}
	for _, i := range c.waitingInvitations() {
		if !slices.ContainsFunc(before, func(b waitingInvitation) bool { return b.ID == i.ID }) {
			v.Invitations = append(v.Invitations, i.InvitationView)
		}
	}
	v.ShouldNotify = len(v.Invitations) > 0 || v.Offline
	v.UnreadTotal = c.unreadTotal()
	return v, nil
}
