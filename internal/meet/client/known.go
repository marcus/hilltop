package client

import (
	"context"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"slices"
	"strings"

	"github.com/marcus/hilltop/internal/meet/proto"
)

// Someone this person shares a chat with can be asked into another by name. They
// get a link of their own as a message in the chat between the two, with a card
// on it, and join by themselves. Nobody is put in a group they didn't choose, and
// a version that doesn't know the card has the link in words.

// KnownPerson is someone this person shares a chat with.
type KnownPerson struct {
	Name    string `json:"name"`
	Contact string `json:"contact"`
	Icon    string `json:"icon,omitempty"`
}

// GroupInvitation is the card of a message that asks someone into a group.
type GroupInvitation struct {
	Title string `json:"title,omitempty"` // empty for one without a name
	Group string `json:"group"`           // what the group is known by
	URL   string `json:"url"`
	Chat  string `json:"chat,omitempty"` // its first chat, once this person is in it
}

// askedIn is what such a card says besides being an announcement.
type askedIn struct {
	Title string `json:"title,omitempty"`
	Chat  string `json:"chat"`
}

func (r *roster) invitation(tx *sql.Tx, n *news) *GroupInvitation {
	if n.Asked == nil || !proto.ValidID(n.Asked.Chat, 16) {
		return nil
	}
	if _, _, err := proto.ParseLink(n.URL); err != nil {
		return nil
	}
	v := &GroupInvitation{Title: tidied(n.Asked.Title, maxHeadline), Group: groupID(n.Asked.Chat), URL: n.URL}
	tx.QueryRow(`SELECT id FROM chats WHERE id=? AND state='active'`, n.Asked.Chat).Scan(&v.Chat)
	return v
}

// met is one person, and the seats they have in the chats that stand first.
type met struct {
	KnownPerson
	at []Ref // the chat in Agent's place, and their seat in it
}

// people lists everyone this person shares a chat with, by their contact key.
func (c *Client) people(tx *sql.Tx) (out []*met, err error) {
	ids, err := idsOf(tx, `SELECT id FROM chats WHERE grp='' AND state='active' AND person<>'' ORDER BY created, rowid`)
	if err != nil {
		return nil, err
	}
	for _, id := range ids {
		ch, err := scanChat(tx.QueryRow(`SELECT `+chatCols+` FROM chats WHERE id=?`, id))
		if err != nil {
			return nil, err
		}
		r, err := c.loadRoster(tx, ch)
		if err != nil {
			return nil, err
		}
		for _, m := range r.members() {
			if m.Kind != "person" || m.State != "in" || m.Mine || m.Contact == "" || m.Contact == hex.EncodeToString(contactTx(tx)) {
				continue
			}
			i := slices.IndexFunc(out, func(p *met) bool { return p.Contact == m.Contact })
			if i < 0 {
				i, out = len(out), append(out, &met{KnownPerson: KnownPerson{Contact: m.Contact}})
			}
			out[i].Name, out[i].Icon = m.Name, m.Icon // as in the newest chat
			out[i].at = append(out[i].at, Ref{Seat: m.Seat, Agent: id})
		}
	}
	return out, nil
}

func (c *Client) known(tx *sql.Tx, ref string) (hit *met, err error) {
	all, err := c.people(tx)
	if err != nil {
		return nil, err
	}
	for _, p := range all {
		if p.Contact != ref && !strings.EqualFold(p.Name, ref) {
			continue
		}
		if hit != nil {
			return nil, fail("ambiguous", "You know more than one person called "+ref+". Use the contact from `members --json`.")
		}
		hit = p
	}
	if hit == nil {
		return nil, fail("not_known", "You don't share a chat with anyone called "+ref+". Send them a link.")
	}
	return hit, nil
}

// between finds the chat of just this person and another: a direct one in any
// group, or one by itself that only the two are in. Without one, beside is the
// chat to start it in.
func (c *Client) between(tx *sql.Tx, p *met) (chat, beside, seat string, err error) {
	alone := ""
	for _, at := range p.at {
		first, err := scanChat(tx.QueryRow(`SELECT `+chatCols+` FROM chats WHERE id=?`, at.Agent))
		if err != nil {
			return "", "", "", err
		}
		if chat, err := c.direct(tx, first, at.Seat); err != nil || chat != "" {
			return chat, "", "", err
		}
		group := hasOthers(tx, first.ID)
		r, err := c.loadRoster(tx, first)
		if err != nil {
			return "", "", "", err
		}
		n := 0
		for _, m := range r.rows {
			if m.state == "in" && m.card.Person != "" {
				n++
			}
		}
		if !group && n == 2 && alone == "" {
			alone = first.ID
		}
		if beside == "" || group { // rather in a group there is
			beside, seat = first.ID, at.Seat
		}
	}
	return alone, beside, seat, nil
}

// InvitePerson asks someone this person shares a chat with into another chat, or
// into the group it is in. Asking twice is one invitation.
func (c *Client) InvitePerson(ctx context.Context, ref, person, history string) (*SentInvitation, error) {
	ch, err := c.active(ref)
	if err != nil {
		return nil, err
	}
	first, err := c.ofGroup(ch)
	if err != nil {
		return nil, err
	}
	if first.Person == "" || c.onlyAgents() {
		return nil, fail("people_only", "People ask each other into groups. An agent can make a link with `invite CHAT`.")
	}
	if ch.Group != "" && !ch.Open {
		_, err := c.Invite(ctx, ref, "", "") // which says why not
		return nil, err
	}
	enter := ""
	if ch.Group != "" {
		enter = ch.ID
	}
	if history == "" {
		history = "now"
	}
	var who *met
	var chat, beside, seat, id string
	if err := c.Store.View(func(tx *sql.Tx) (err error) {
		if who, err = c.known(tx, person); err != nil {
			return err
		}
		if slices.ContainsFunc(who.at, func(at Ref) bool { return at.Agent == first.ID }) {
			return fail(proto.ErrAlreadyIn, who.Name+" is here already.")
		}
		chat, beside, seat, err = c.between(tx, who)
		return err
	}); err != nil {
		return nil, err
	}
	if chat == "" { // before the link, so that nothing is left over if it can't be
		v, err := c.StartIn(ctx, beside, Starting{With: []string{seat}})
		if err != nil {
			return nil, err
		}
		chat = v.ID
	}
	open := func() (link string, waits bool) {
		c.Store.View(func(tx *sql.Tx) error {
			var secret []byte
			if err := tx.QueryRow(`SELECT id, secret, EXISTS(SELECT 1 FROM outbox WHERE chat=links.chat AND op=? AND ref=links.id) FROM links
				WHERE chat=? AND made_by=? AND for_contact=? AND history=? AND enter=? AND state='open' AND secret IS NOT NULL AND expires>? ORDER BY expires DESC LIMIT 1`,
				opLink, first.ID, first.Seat, who.Contact, history, enter, c.now()+7*24*3600*1000).Scan(&id, &secret, &waits); err != nil {
				return err
			}
			link = proto.FormatLink(first.Server, secret)
			return nil
		})
		return
	}
	link, waits := open()
	if link != "" {
		c.Sync(ctx, first.ID) // it may still wait to go out, or have ended meanwhile
		link, waits = open()
	}
	if link == "" {
		l, err := c.Invite(ctx, ref, history, "")
		if err != nil {
			return nil, err
		}
		raw, _ := json.Marshal(who.KnownPerson)
		if err := c.Store.Update(func(tx *sql.Tx) error {
			_, err := tx.Exec(`UPDATE links SET for_contact=?, for_person=? WHERE chat=? AND id=?`, who.Contact, string(raw), first.ID, l.ID)
			return err
		}); err != nil {
			return nil, err
		}
		link, waits = open()
	}
	if link == "" || waits { // a link that isn't there yet would be the first thing they press
		return nil, fail("offline", "Hilltop could not reach the server, so "+who.Name+" isn't invited yet. Check your connection and try again.")
	}
	title := c.title(first.ID)
	n := Announce{Title: tidied("Join "+title, maxHeadline), Button: "Join", URL: link, asked: &askedIn{Title: title, Chat: first.ID}}
	if title == "" {
		n.Title = "Join a chat"
	}
	h := sha256.Sum256([]byte("hilltop/asked\n" + id))
	m, err := c.Announce(ctx, chat, "", n, Extra{ID: hex.EncodeToString(h[:16])})
	if err != nil {
		return nil, err
	}
	return &SentInvitation{Name: who.Name, Contact: who.Contact, State: "sent", Chat: chat, Message: m.ID}, nil
}
