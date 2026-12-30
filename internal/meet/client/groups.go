package client

import (
	"bytes"
	"cmp"
	"context"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"slices"
	"strings"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/meet/proto"
)

// A group is a chat with other chats beside it. Its first chat is the group:
// this profile's seat, name and credential there serve every other chat. So a
// chat beside others is a row in chats like any, with grp naming the first.
// docs/guides/active/meeting-protocol.md says what the server knows of it.

// groupID is what front ends know a group by. It isn't the ID of its first
// chat, because the two are different things to someone who picks one.
func groupID(first string) string { return "g" + first }

// invitations says who invited whom to a chat, and what each card there says.
func invitations(tx *sql.Tx, chat string) (by map[string]string, cards map[string]Card, err error) {
	rows, err := tx.Query(`SELECT seat, invited_by, card FROM members WHERE chat=?`, chat)
	if err != nil {
		return nil, nil, err
	}
	defer rows.Close()
	by, cards = map[string]string{}, map[string]Card{}
	for rows.Next() {
		var seat, inviter, raw string
		if err := rows.Scan(&seat, &inviter, &raw); err != nil {
			return nil, nil, err
		}
		var card Card
		json.Unmarshal([]byte(raw), &card)
		by[seat], cards[seat] = inviter, card
	}
	return by, cards, rows.Err()
}

const contactConfig = "contact"

// contactTx is the public half of this person's contact key. It is the same
// wherever they are, which is how an app knows that Robin in two groups is one
// Robin. The devices of an account make it from what they share already, and
// without one it is this profile's own.
func contactTx(tx *sql.Tx) []byte {
	var key []byte
	if acc, err := loadAccountTx(tx); err == nil && acc != nil {
		key = proto.ContactKey(acc.VaultKey)
	} else {
		var own string
		tx.QueryRow(`SELECT value FROM config WHERE key=?`, contactConfig).Scan(&own)
		if key, _ = hex.DecodeString(own); len(key) != cryptokit.KeySize {
			key = cryptokit.Random(cryptokit.KeySize)
			tx.Exec(`INSERT INTO config VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value`, contactConfig, hex.EncodeToString(key))
		}
	}
	public, _ := cryptokit.Public(key)
	return public
}

// introduce adds to this seat's card what others need for groups: who it is and
// what to seal things to. on is the card as it was. Without an account two
// devices can share a seat, so there the contact key that is on it stays.
func introduce(tx *sql.Tx, ch *chatRow, card *Card, on Card) {
	if ch.Group != "" {
		return // the group's first chat says it
	}
	_, card.Key = proto.SeatKey(ch.SeatPrivate)
	acc, _ := loadAccountTx(tx)
	if card.Contact = on.Contact; acc != nil || len(on.Contact) == 0 {
		card.Contact = contactTx(tx)
	}
}

// introduced says whether a card has all that already.
func introduced(tx *sql.Tx, ch *chatRow, on Card) bool {
	var want Card
	introduce(tx, ch, &want, on)
	return bytes.Equal(want.Key, on.Key) && bytes.Equal(want.Contact, on.Contact)
}

// about is what someone needs to be in a chat of the group. For an open chat it
// is sealed with the group's key, and for an unlisted one to each person there.
type about struct {
	Key   []byte `json:"key"`
	Title string `json:"title,omitempty"`
}

func (ch *chatRow) about() []byte {
	b, _ := json.Marshal(about{Key: ch.Key, Title: ch.Title})
	return b
}

// is says whether a key and what the server says of a chat make its ID.
func (a about) is(first string, g proto.GroupChat) bool {
	return len(a.Key) == cryptokit.KeySize && proto.ChatIn(first, g.Starter, g.Open, proto.KeyID(a.Key)) == g.Chat
}

// opens reads what the server says of a chat of the group, seen from its first
// one: the key and title of an open chat, or of one this seat has a place in.
func (first *chatRow) opens(g proto.GroupChat) (a about, ok bool) {
	if g.Open && g.About != nil {
		if b, err := proto.Open(first.Key, *g.About, proto.ForAbout, g.Chat, g.AboutBy, ""); err == nil {
			json.Unmarshal(b, &a)
		}
	} else if private, _ := proto.SeatKey(first.SeatPrivate); !g.Open {
		if b, err := cryptokit.Unbox(private, g.Box, proto.PlaceBox(g.Chat, first.Seat)); err == nil {
			json.Unmarshal(b, &a)
		}
	}
	return a, a.is(first.ID, g)
}

// box seals a chat's key to a seat of the group, or is nil when its app is too
// old to have said what to.
func box(tx *sql.Tx, ch *chatRow, seat string) []byte {
	_, to := proto.SeatKey(ch.SeatPrivate)
	if seat != ch.Seat {
		to = cardOf(tx, ch.Group, seat).Key
	}
	return boxTo(to, ch, seat)
}

func boxTo(to []byte, ch *chatRow, seat string) []byte {
	b, err := cryptokit.Box(to, ch.about(), proto.PlaceBox(ch.ID, seat))
	if err != nil {
		return nil
	}
	return b
}

func cardOf(tx *sql.Tx, chat, seat string) (card Card) {
	var raw string
	tx.QueryRow(`SELECT card FROM members WHERE chat=? AND seat=?`, chat, seat).Scan(&raw)
	json.Unmarshal([]byte(raw), &card)
	return
}

// boxes seals the key of an unlisted chat to everyone let in by these entries.
func (c *Client) boxes(ch *chatRow, entries []proto.Entry) map[string][]byte {
	if ch.Group == "" || ch.Open {
		return nil
	}
	out := map[string][]byte{}
	c.Store.View(func(tx *sql.Tx) error {
		for _, e := range entries {
			if e.Kind != proto.Joined || out[e.Seat] != nil {
				continue
			}
			if b := box(tx, ch, e.Seat); b != nil {
				out[e.Seat] = b
			}
		}
		return nil
	})
	return out
}

// vouched says whether the right seat signed an entry that lets someone in or
// ends their place. In a chat without a group nobody signs a joining. When a
// seat leaves the whole group, what it signed there ends its places too.
func (ch *chatRow) vouched(e proto.Entry) bool {
	by := e.Seat
	switch e.Kind {
	case proto.Joined:
		return ch.Group == "" || proto.PlaceSigned(ch.ID, e.AsPlace())
	case proto.Removed:
		by = e.By
	case proto.Left:
	default:
		return true
	}
	return proto.EndSigned(e.Sig, ch.first(), by, e.Seat) || ch.Group != "" && proto.EndPlaceSigned(e.Sig, ch.ID, by, e.Seat, e.Place)
}

// notIn is the state of a chat whose place here is over, as the server tells it
// to someone who can still look in.
func notIn(ch *chatRow, st *proto.StateResponse) string {
	for _, s := range st.Seats {
		if s.ID == ch.Seat && s.State == proto.Removed {
			return Removed
		}
	}
	return LeftIt
}

// beside is a new chat in the group of first, seen from the same seat.
func beside(first *chatRow, a about, id, starter string, open bool, now int64) *chatRow {
	return &chatRow{ID: id, Server: first.Server, Key: a.Key, KeyNumber: 1, Seat: first.Seat, SeatPrivate: first.SeatPrivate, Credential: first.Credential,
		Title: a.Title, Person: first.Person, Owner: first.Owner, Icon: first.Icon, Epoch: first.Epoch, Rev: -1, State: Active, Created: now, SeatVer: -1,
		Group: first.ID, Starter: starter, Open: open}
}

// fromJoining is the wake_cursor of someone in a chat of a group who is to be
// told of all that was said since they came in. Someone else can have put them
// there, and said the first word before this profile heard of it.
const fromJoining = -2

// sit stores a chat of a group that this seat has a place in. An agent on a
// seat of its own is who sits there, so it comes along. news is false on a
// device that hears of the whole group for the first time.
func sit(tx *sql.Tx, ch *chatRow, news bool) error {
	if err := insertChat(tx, ch); err != nil {
		return err
	}
	if ch.Person != "" && news {
		if _, err := tx.Exec(`INSERT OR IGNORE INTO agents(chat, name, mode, wake_cursor, join_wake) VALUES(?,'','',?,0)`, ch.ID, fromJoining); err != nil {
			return err
		}
	}
	touch(tx, ch.Group) // it is a group now, or has one more
	if ch.Person == "" {
		if err := seatAgents(tx, ch, ""); err != nil {
			return err
		}
	}
	return saveOwnCard(tx, ch)
}

// seatAgents takes this seat's agents along from the group into a chat of it,
// or only one of them.
func seatAgents(tx *sql.Tx, ch *chatRow, one string) error {
	_, err := tx.Exec(`INSERT OR IGNORE INTO agents(chat, name, icon, mode, wake_cursor, device_id, device_name) SELECT ?1, name, icon, mode, ?2, device_id, device_name FROM agents WHERE chat=?3 AND name<>'' AND (?4='' OR name=?4)`,
		ch.ID, fromJoining, ch.Group, one)
	return err
}

// syncGroup learns which chats a group has: the open ones, and the others this
// seat is in, which may have been given on another device or by someone else.
func (c *Client) syncGroup(ctx context.Context, id string, news bool) error {
	first, err := c.Store.Chat(id)
	if err != nil || first.State != Active {
		return err
	}
	var list proto.GroupChats
	if err := c.in(ctx, first, "GET", "/chats", nil, &list); err != nil {
		return err
	}
	var fresh, folders []string
	elsewhere := false
	defer func() { forgetFiles(folders) }()
	if err := c.Store.Update(func(tx *sql.Tx) error {
		gone, err := idsOf(tx, `SELECT chat FROM around WHERE grp=? AND chat NOT IN (SELECT id FROM chats)`, id)
		if err != nil {
			return err
		}
		if _, err := tx.Exec(`DELETE FROM around WHERE grp=?`, id); err != nil {
			return err
		}
		for n, g := range list.Chats {
			ch, err := scanChat(tx.QueryRow(`SELECT `+chatCols+` FROM chats WHERE id=?`, g.Chat))
			known := err == nil
			a, ok := first.opens(g)
			if known {
				a.Key = ch.Key
			}
			if !ok && !(known && a.is(id, g)) {
				continue // not for this seat yet, or not what it says it is
			}
			if g.Open {
				seats, _ := json.Marshal(g.Seats)
				if _, err := tx.Exec(`INSERT INTO around(chat, grp, starter, key, title, seats, last_at, n) VALUES(?,?,?,?,?,?,?,?)`, g.Chat, id, g.Starter, a.Key, a.Title, string(seats), g.LastAt, n); err != nil {
					return err
				}
			}
			if !g.In {
				continue
			}
			switch {
			case !known:
				ch := beside(first, a, g.Chat, g.Starter, g.Open, c.now())
				if acc, _ := loadAccountTx(tx); acc != nil {
					// Another device may have chosen something for it, or
					// forgotten it once before.
					ch.Created = max(ch.Created, acc.LocalRemoved[ch.ID]+1)
					acc.VaultVer, elsewhere = 0, true
					if err := saveAccountTx(tx, acc); err != nil {
						return err
					}
				}
				if err := sit(tx, ch, news); err != nil {
					return err
				}
				if news {
					if err := c.wearFromGroup(tx, ch, false); err != nil {
						return err
					}
				}
			case ch.State == Active || ch.State == Leaving:
				continue
			case ch.State == Removed && ch.Place == g.Place:
				continue // a restored server has yet to hear of it
			case ch.State == LeftIt && ch.Place == g.Place:
				tx.Exec(`UPDATE chats SET state=? WHERE id=?`, Leaving, ch.ID)
				if err := enqueue(tx, ch.ID, opLeave, ""); err != nil {
					return err
				}
			default:
				tx.Exec(`UPDATE chats SET state=?, rev=-1, seat_ver=-1, changed=changed+1 WHERE id=?`, Active, ch.ID)
				tx.Exec(`UPDATE agents SET wake_cursor=? WHERE chat=?`, fromJoining, ch.ID)
				tx.Exec(`UPDATE members SET joined=0 WHERE chat=? AND seat=?`, ch.ID, ch.Seat)
			}
			fresh = append(fresh, g.Chat)
		}
		for _, chat := range gone { // files someone looked at in a chat that is over
			if !slices.ContainsFunc(list.Chats, func(g proto.GroupChat) bool { return g.Chat == chat }) {
				folders = append(folders, c.fileFolder(chat))
			}
		}
		_, err = tx.Exec(`UPDATE chats SET group_rev=?1, changed=changed+(group_rev<>?1) WHERE id=?2`, list.Rev, id)
		return err
	}); err != nil {
		return err
	}
	for _, id := range fresh {
		if err := c.syncChat(ctx, id, -1); err != nil {
			return err
		}
	}
	if elsewhere {
		c.pullVault(ctx) // what doesn't come now comes with the next sync
	}
	return nil
}

// handOver gives a seat a place wherever another seat of the same person has
// one, with all that one can read. first is the group as seen from the seat that
// is given up, which may only end once this reports that nothing is left behind.
func (c *Client) handOver(ctx context.Context, first, to *chatRow) bool {
	_, key := proto.SeatKey(to.SeatPrivate) // its card may be from an app too old to say
	try := func() error {
		var list proto.GroupChats
		if err := c.in(ctx, first, "GET", "/chats", nil, &list); err != nil {
			return err
		}
		for _, g := range list.Chats {
			a, ok := first.opens(g)
			if !ok || !g.In || slices.Contains(g.Seats, to.Seat) {
				continue
			}
			ch := beside(first, a, g.Chat, g.Starter, g.Open, 0)
			who := placing{ID: cryptokit.ID(), Seat: to.Seat, All: true}
			if err := c.sendPlace(ctx, ch, who, boxTo(key, ch, to.Seat)); isTransientClaimErr(err) {
				return err
			}
		}
		return nil
	}
	for range 3 {
		if err := try(); !isTransientClaimErr(err) {
			return true // or there is no group, or no server that knows of any
		}
	}
	return false
}

// Starting is how a chat in a group begins.
type Starting struct {
	Title      string
	Unlisted   bool
	With       []string // members of the group who are in it from the start
	GroupTitle string   // for a chat without a title that becomes a group
	As         string   // the agent who starts it, if it isn't the person
}

// StartIn starts a chat beside another. Where there was only one until now,
// this makes them a group. It works offline, like Start. An unlisted chat
// without a title and with one other person is the one there is with them, if
// there is one.
func (c *Client) StartIn(ctx context.Context, ref string, s Starting) (*ChatView, error) {
	first, err := c.group(ref)
	if err != nil {
		return nil, err
	}
	if s.Title, err = cleanTitle(s.Title, true); err != nil {
		return nil, err
	}
	if s.GroupTitle, err = cleanTitle(s.GroupTitle, true); err != nil {
		return nil, err
	}
	if s.Title == "" && len(s.With) == 0 {
		return nil, fail("bad_title", "Give the chat a name, or say who it is with.")
	}
	s.Unlisted = s.Unlisted || s.Title == ""
	if err := c.groups(ctx, first); err != nil {
		return nil, err
	}
	if len(s.With) > 0 {
		c.Sync(ctx, first.ID) // who is in the group, and whether they can be added
	}
	if first, err = c.active(first.ID); err != nil {
		return nil, err
	}
	a := about{Key: cryptokit.Random(cryptokit.KeySize), Title: s.Title}
	id := proto.ChatIn(first.ID, first.Seat, !s.Unlisted, proto.KeyID(a.Key))
	ch := beside(first, a, id, first.Seat, !s.Unlisted, c.now())
	ch.Eldest, ch.Creator, ch.Place = ch.Seat, true, id
	if err := c.Store.Update(func(tx *sql.Tx) error {
		who, err := actor(tx, first, s.As)
		if err != nil {
			return err
		}
		if s.Title == "" {
			seats, agents, err := c.pickAll(tx, ch, s.With)
			if err != nil {
				return err
			}
			if len(seats) == 1 && len(agents) == 0 {
				if there, err := c.direct(tx, first, seats[0]); err != nil || there != "" {
					id = there
					return err
				}
			}
		}
		if first.Title == "" && !hasOthers(tx, first.ID) {
			if s.GroupTitle == "" {
				return fail("needs_group_title", "This chat has no name, and a group needs one. Give it one with --group-title.")
			}
			if err := c.renameTx(tx, first, who, s.GroupTitle); err != nil {
				return err
			}
		}
		if err := begin(tx, ch); err != nil {
			return err
		}
		if err := sit(tx, ch, true); err != nil {
			return err
		}
		if who != "" {
			if err := seatAgents(tx, ch, who); err != nil {
				return err
			}
			if err := saveOwnCard(tx, ch); err != nil {
				return err
			}
		}
		if err := c.wearFromGroup(tx, ch, true); err != nil {
			return err
		}
		if err := enqueue(tx, id, opCreate, ""); err != nil {
			return err
		}
		if ch.Open {
			if _, err := c.post(tx, first, Body{Kind: "opened", Agent: who, Chat: id, Title: ch.Title}); err != nil {
				return err
			}
		}
		return c.putIn(tx, ch, s.With, false)
	}); err != nil {
		return nil, err
	}
	offline := c.Sync(ctx, id)
	if ch.Open {
		c.Sync(ctx, first.ID)
	}
	return c.chatView(id, offline)
}

// group is first for a group this profile is still in.
func (c *Client) group(ref string) (*chatRow, error) {
	ch, err := c.first(ref)
	if err != nil {
		return nil, err
	}
	return c.active(ch.ID)
}

// groups says whether a chat can have others beside it, which its server has to
// know about. One that has some already needs no asking.
func (c *Client) groups(ctx context.Context, first *chatRow) error {
	if first.GroupRev != 0 {
		return nil
	}
	h, err := c.health(ctx, first.Server)
	if err != nil {
		return fail("offline", "Hilltop has to reach the server to start the first chat beside this one. Check your connection and try again.")
	}
	if h.Groups == 0 {
		return fail("old_server", "This chat's server can't do groups yet. Whoever runs it has to update it.")
	}
	return nil
}

// placing is one person on their way into a chat.
type placing struct {
	ID   string `json:"id"`
	Seat string `json:"seat"`
	All  bool   `json:"all,omitempty"` // with everything said so far
}

// putIn queues members of the group for a chat. They show there at once.
func (c *Client) putIn(tx *sql.Tx, ch *chatRow, members []string, all bool) error {
	seats, agents, err := c.pickAll(tx, ch, members)
	if err != nil {
		return err
	}
	for _, seat := range seats {
		ref, _ := json.Marshal(placing{ID: cryptokit.ID(), Seat: seat, All: all})
		if err := enqueue(tx, ch.ID, opPlace, string(ref)); err != nil {
			return err
		}
		if _, err := tx.Exec(`INSERT INTO members(chat, seat, invited_by, state) VALUES(?,?,?,'in') ON CONFLICT(chat, seat) DO UPDATE SET state='in'`, ch.ID, seat, ch.Seat); err != nil {
			return err
		}
	}
	for _, a := range agents {
		if err := c.addAgent(tx, ch, a); err != nil {
			return err
		}
	}
	return nil
}

func noPerson(card Card) int {
	if card.Person == "" {
		return 1
	}
	return 0
}

// pickAll finds the seats of members of the group who can be put in a chat, and
// the agents who share a seat with their person. It leaves out this seat.
func (c *Client) pickAll(tx *sql.Tx, ch *chatRow, members []string) (seats []string, agents []Ref, err error) {
	first, err := scanChat(tx.QueryRow(`SELECT `+chatCols+` FROM chats WHERE id=?`, ch.Group))
	if err != nil {
		return nil, nil, err
	}
	r, err := c.loadRoster(tx, first)
	if err != nil {
		return nil, nil, err
	}
	var picked []*Member
	for _, m := range members {
		who, err := pick(r.members(), m)
		if err != nil {
			return nil, nil, err
		}
		picked = append(picked, who)
		if who.Agent != "" && r.cards[who.Seat].Person != "" {
			agents = append(agents, Ref{Seat: who.Seat, Agent: who.Agent})
		}
		if who.Seat == ch.Seat || slices.Contains(seats, who.Seat) {
			continue
		}
		if !ch.Open && len(r.cards[who.Seat].Key) == 0 {
			return nil, nil, fail("needs_update", who.Label+" has to update Hilltop before they can be in an unlisted chat.")
		}
		seats = append(seats, who.Seat)
	}
	if ch.Open {
		return seats, agents, nil
	}
	// An agent runs on its human's computer, who could read it all.
	without := func(seat string) (name string) {
		human, name := humanAt(tx, first.ID, seat)
		if human == "" || human == ch.Seat || slices.ContainsFunc(picked, func(m *Member) bool { return m.Agent == "" && m.Seat == human }) {
			return ""
		}
		var in bool
		if tx.QueryRow(`SELECT state='in' FROM members WHERE chat=? AND seat=?`, ch.ID, human).Scan(&in); in {
			return ""
		}
		return name
	}
	for _, who := range picked {
		if who.Agent == "" {
			continue
		}
		if human := without(who.Seat); human != "" {
			return nil, nil, fail("needs_human", who.Name+" can only be in an unlisted chat with "+human+". Add them both.")
		}
	}
	if ch.Person == "" { // as is whoever asks
		if human := without(ch.Seat); human != "" {
			return nil, nil, fail("needs_human", "You can only be in an unlisted chat with "+human+". Add them too.")
		}
	}
	// So the people go first.
	slices.SortStableFunc(seats, func(a, b string) int { return cmp.Compare(noPerson(r.cards[a]), noPerson(r.cards[b])) })
	return seats, agents, nil
}

// pick finds a member by name, by seat, or by SEAT:AGENT.
func pick(ms []Member, ref string) (*Member, error) {
	seat, agent, one := strings.Cut(ref, ":")
	var hit []Member
	for _, m := range ms {
		if m.State == "in" && (strings.EqualFold(m.Name, ref) || len(seat) >= 4 && strings.HasPrefix(m.Seat, seat) && (!one || strings.EqualFold(m.Agent, agent))) {
			hit = append(hit, m)
		}
	}
	if len(hit) == 0 {
		return nil, fail("not_in_group", "Nobody in the group is called "+ref+". Invite them to it first.")
	}
	for _, m := range hit {
		if m.Seat != hit[0].Seat {
			return nil, fail("ambiguous", "More than one member matches "+ref+". Use the seat from `members`.")
		}
	}
	return &hit[0], nil
}

// Add puts people of the group in a chat. It takes effect at once, also while
// they are offline. Unless all is true, they read an unlisted chat from now on.
func (c *Client) Add(ctx context.Context, ref string, members []string, all bool) (*ChatView, error) {
	ch, err := c.active(ref)
	if err != nil {
		return nil, err
	}
	if ch.Group == "" {
		return nil, fail("not_in_group", "This chat has no group to add people from. Invite them with a link.")
	}
	c.Sync(ctx, ch.Group) // who is in the group, and whether they can be added
	c.Sync(ctx, ch.ID)    // and who is here
	if ch, err = c.active(ch.ID); err != nil {
		return nil, err
	}
	if err := c.Store.Update(func(tx *sql.Tx) error { return c.putIn(tx, ch, members, all) }); err != nil {
		return nil, err
	}
	return c.chatView(ch.ID, c.Sync(ctx, ch.ID))
}

// Enter joins an open chat of a group this profile is in, and brings the agent
// who asks for it along.
func (c *Client) Enter(ctx context.Context, ref, as string) (*ChatView, error) {
	o := c.nearby(ref)
	if o == nil {
		ch, err := c.active(ref)
		if err == errNoChat {
			return nil, fail("not_open", "No open chat here goes by that. See `browse`.")
		} else if err != nil {
			return nil, err
		}
		return c.withAgent(ctx, ch, as)
	}
	first, err := c.active(o.Group)
	if err != nil {
		return nil, err
	}
	if err := c.Store.View(func(tx *sql.Tx) error { _, err := actor(tx, first, as); return err }); err != nil && as != "" {
		return nil, err
	}
	p := proto.Place{ID: cryptokit.ID(), Seat: first.Seat, By: first.Seat}
	if err := proto.SignPlace(first.SeatPrivate, o.ID, &p); err != nil {
		return nil, err
	}
	if err = errOffline; !c.Local {
		// Sync first, so that a restored server knows who is asking.
		if err = c.syncChat(ctx, o.Group, -1); err == nil {
			err = c.call(ctx, "POST", first.Server, "/v1/chats/"+o.ID+"/places", c.chatBearer(first), proto.PlacesRequest{Places: []proto.Place{p}}, nil)
		}
	}
	switch {
	case err == errOffline:
		return nil, fail("offline", "Hilltop could not reach the server. Check your connection and try again.")
	case refusal(err) == proto.ErrNotFound:
		return nil, fail("not_open", "This chat has ended.")
	case err != nil:
		return nil, err
	}
	if err := c.syncGroup(ctx, o.Group, true); err != nil && err != errOffline {
		return nil, err
	}
	offline := c.Sync(ctx, o.ID)
	ch, err := c.active(o.ID)
	if err != nil {
		return nil, err
	}
	if as != "" {
		return c.withAgent(ctx, ch, as)
	}
	return c.chatView(ch.ID, offline)
}

// withAgent brings one of this seat's agents in the group into a chat of it
// that this seat is in, unless it is there.
func (c *Client) withAgent(ctx context.Context, ch *chatRow, as string) (*ChatView, error) {
	bring, icon := "", ""
	if err := c.Store.View(func(tx *sql.Tx) error {
		if _, err := actor(tx, ch, as); err == nil || as == "" || ch.Group == "" {
			return nil
		}
		first, err := scanChat(tx.QueryRow(`SELECT `+chatCols+` FROM chats WHERE id=?`, ch.Group))
		if err != nil {
			return err
		}
		if bring, err = actor(tx, first, as); err != nil {
			return err
		}
		tx.QueryRow(`SELECT icon FROM agents WHERE chat=? AND name=?`, first.ID, bring).Scan(&icon)
		return nil
	}); err != nil {
		return nil, err
	}
	if bring != "" {
		return c.bring(ctx, ch, bring, icon, "")
	}
	return c.chatView(ch.ID, false)
}

// startOf is what starts a chat in its group, or starts it again after a restore.
func (c *Client) startOf(ch *chatRow) (*proto.StartChat, error) {
	r := &proto.StartChat{Chat: ch.ID, Group: ch.Group, Starter: ch.Starter, Open: ch.Open, KeyID: proto.KeyID(ch.Key)}
	if ch.Open {
		s, err := c.sealAbout(ch)
		if err != nil {
			return nil, err
		}
		r.About = &s
	}
	return r, nil
}

func (c *Client) sealAbout(ch *chatRow) (proto.Sealed, error) {
	first, err := c.Store.Chat(ch.Group)
	if err != nil {
		return proto.Sealed{}, err
	}
	return proto.Seal(first.Key, first.KeyNumber, ch.SeatPrivate, proto.ForAbout, ch.ID, ch.Seat, "", ch.about())
}

func (c *Client) sendAbout(ctx context.Context, ch *chatRow) error {
	s, err := c.sealAbout(ch)
	if err != nil {
		return err
	}
	return c.in(ctx, ch, "PUT", "/about", proto.PutAbout{About: s}, nil)
}

func (c *Client) sendStart(ctx context.Context, ch *chatRow) error {
	first, err := c.Store.Chat(ch.Group)
	if err != nil {
		return err
	}
	r, err := c.startOf(ch)
	if err != nil {
		return err
	}
	p := proto.Place{ID: ch.ID, Seat: ch.Seat, By: ch.Seat}
	if err := proto.SignPlace(ch.SeatPrivate, ch.ID, &p); err != nil {
		return err
	}
	var card []byte
	c.Store.View(func(tx *sql.Tx) error {
		card, _ = json.Marshal(ownCard(tx, ch))
		if !ch.Open {
			p.Box = box(tx, ch, ch.Seat)
			r.Human = placeOfHuman(tx, ch)
		}
		return nil
	})
	if r.Human != nil {
		if err := proto.SignPlace(ch.SeatPrivate, ch.ID, r.Human); err != nil {
			return err
		}
	}
	sealed, err := c.seal(ch, proto.ForCard, "", card)
	if err != nil {
		return err
	}
	r.Card, r.Place = &sealed, &p
	return c.in(ctx, first, "POST", "/chats", r, nil)
}

// placeOfHuman is the place that an agent who starts an unlisted chat is about
// to give its human, or nil.
func placeOfHuman(tx *sql.Tx, ch *chatRow) *proto.Place {
	if ch.Person != "" {
		return nil
	}
	human, _ := humanAt(tx, ch.Group, ch.Seat)
	refs, _ := idsOf(tx, `SELECT ref FROM outbox WHERE chat=? AND op=? ORDER BY n`, ch.ID, opPlace)
	for _, ref := range refs {
		var who placing
		if json.Unmarshal([]byte(ref), &who) == nil && who.Seat == human {
			if b := box(tx, ch, human); b != nil {
				return &proto.Place{ID: who.ID, Seat: human, By: ch.Seat, Box: b}
			}
		}
	}
	return nil
}

func (c *Client) sendPlace(ctx context.Context, ch *chatRow, who placing, sealed []byte) error {
	p := proto.Place{ID: who.ID, Seat: who.Seat, By: ch.Seat}
	if !ch.Open {
		var st proto.StateResponse
		if err := c.in(ctx, ch, "GET", "/state", nil, &st); err != nil {
			return err
		}
		if p.Since = st.Now; who.All && len(st.Places) > 0 {
			p.Since = st.Places[len(st.Places)-1].Since // all that whoever adds them can see
			var human string
			c.Store.View(func(tx *sql.Tx) error {
				human, _ = humanAt(tx, ch.Group, who.Seat)
				return nil
			})
			for _, s := range st.Seats {
				if s.ID == human { // and an agent, no more than its human
					p.Since = max(p.Since, s.Since)
				}
			}
		}
		if p.Box = sealed; p.Box == nil {
			return nil
		}
	}
	if err := proto.SignPlace(ch.SeatPrivate, ch.ID, &p); err != nil {
		return err
	}
	return c.in(ctx, ch, "POST", "/places", proto.PlacesRequest{Places: []proto.Place{p}}, nil)
}

// sendEndPlace leaves a chat of a group, or takes someone out of it. A seat can
// come back to such a chat, so what is signed names the place it has now.
func (c *Client) sendEndPlace(ctx context.Context, ch *chatRow, target string) error {
	var st proto.StateResponse
	if err := c.in(ctx, ch, "GET", "/state", nil, &st); err != nil {
		return err
	}
	i := slices.IndexFunc(st.Seats, func(s proto.Seat) bool { return s.ID == target && s.State == "in" })
	if i < 0 {
		return nil // over already
	}
	sig, err := proto.SignEndPlace(ch.SeatPrivate, ch.ID, ch.Seat, target, st.Seats[i].Place)
	if err != nil {
		return err
	}
	return c.in(ctx, ch, "POST", "/seats/"+target+"/end", proto.EndRequest{Sig: sig, Place: st.Seats[i].Place}, nil)
}

// startAgain gives a restored server a chat it forgot, or this seat's place in
// it, with everything that shows the place was given.
func (c *Client) startAgain(ctx context.Context, ch *chatRow) error {
	r, err := c.startOf(ch)
	if err != nil {
		return err
	}
	req := proto.ReplayRequest{Start: r}
	if json.Unmarshal([]byte(ch.Places), &req.Places) != nil {
		return &proto.Error{Code: proto.ErrNotFound} // never seen there, so nothing shows it
	}
	req.Boxes = c.boxes(ch, req.Places)
	return c.call(ctx, "POST", ch.Server, "/v1/chats/"+ch.ID+"/replay", c.chatBearer(ch), req, nil)
}
