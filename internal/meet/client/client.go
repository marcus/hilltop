// Package client holds every chat rule. The CLI, and through it each app, is
// a thin surface over this package. Nothing here is specific to one front end.
package client

import (
	"bytes"
	"context"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"net/http"
	"os"
	"slices"
	"strings"
	"sync"
	"time"
	"unicode/utf8"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/meet/linkcard"
	"github.com/marcus/hilltop/internal/meet/proto"
)

type Client struct {
	Store Store
	HTTP  *http.Client
	Now   func() time.Time
	// Local answers from the profile alone and leaves the server to a
	// running Listen. What is written still waits in the profile to be sent.
	Local bool

	look   func(ctx context.Context, link string) (*linkcard.Card, error)
	self   string // names this process, to others using the profile
	mu     sync.Mutex
	epochs map[string]string       // server -> epoch last seen by this process
	takes  map[string]proto.Health // server -> what it says about files
	pushes map[string][]string     // server -> the push environments it can send to
	closed map[string]bool         // chat -> the server would not let this profile create it
}

// lookAt makes the preview of a link.
var lookAt = linkcard.Make

func New(store Store) *Client {
	// A server answers for itself. Following a redirect would hand a seat's
	// credential to wherever it pointed.
	//
	// Each client keeps its own connections. Inside an app, commands share one
	// process, and a connection that died when the network changed would hold
	// up every command after it. A long connection is asked now and then
	// whether it is still there, so a listener notices too.
	tr := http.DefaultTransport.(*http.Transport).Clone()
	tr.HTTP2 = &http.HTTP2Config{SendPingTimeout: 15 * time.Second, PingTimeout: 10 * time.Second}
	tr.MaxIdleConnsPerHost = 2 * atOnce // pieces go together, also without HTTP/2
	hc := &http.Client{Transport: tr, Timeout: 20 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	return &Client{Store: store, HTTP: hc, Now: time.Now, look: lookAt, self: cryptokit.ID(), epochs: map[string]string{}, takes: map[string]proto.Health{}, pushes: map[string][]string{}}
}

func (c *Client) now() int64 { return c.Now().UnixMilli() }

// Error is something to tell a person or an agent. Code is stable.
type Error struct {
	Code    string `json:"code"`
	Message string `json:"message"`
}

func (e *Error) Error() string { return e.Message }

func fail(code, message string) error { return &Error{code, message} }

var errNoChat = fail("no_chat", "There is no chat by that name or ID here. Run `chats` to list them.")

// Chat states.
const (
	Active  = "active"
	Leaving = "leaving" // left here, the server not yet told
	LeftIt  = "left"
	Removed = "removed"
	Gone    = "gone" // everyone left and the server deleted it
	Lost    = "lost" // the server was restored from before this seat joined
)

// Outbox operations. Each is safe to send twice.
const (
	opCreate = "create"
	opPost   = "post"
	opSeat   = "seat"
	opLink   = "link"
	opRevoke = "revoke"
	opLeave  = "leave"
	opRemove = "remove"
	opPlace  = "place" // someone of the group into a chat, as a placing says
	opAbout  = "about" // an open chat's title, for the rest of the group
)

// Body is what a post says once opened. Clients skip kinds they do not know.
type Body struct {
	Kind        string            `json:"kind"` // one of kinds
	Agent       string            `json:"agent,omitempty"`
	Text        string            `json:"text,omitempty"`
	Mentions    []Ref             `json:"mentions,omitempty"`
	ReplyTo     string            `json:"reply_to,omitempty"`
	Thread      string            `json:"thread,omitempty"`
	AlsoToChat  bool              `json:"also_to_chat,omitempty"` // a reply that shows in the chat too
	Sent        int64             `json:"sent,omitempty"`
	Title       string            `json:"title,omitempty"`
	Name        string            `json:"name,omitempty"`
	Action      string            `json:"action,omitempty"` // brought, dismissed or added, paused or resumed, added or removed
	Seat        string            `json:"seat,omitempty"`   // whose agent Name is, when it was added
	ID          string            `json:"id,omitempty"`     // which of that person's agents, when they added it themselves
	Art         string            `json:"art,omitempty"`
	Emoji       string            `json:"emoji,omitempty"`    // what is put on the message in ReplyTo, or taken off
	Chat        string            `json:"chat,omitempty"`     // the one that was started, called Title
	Everyone    bool              `json:"everyone,omitempty"` // Text has @everyone in it
	Attachments []json.RawMessage `json:"attachments,omitempty"`
	Preview     json.RawMessage   `json:"preview,omitempty"`   // of a link in Text: see linkCard
	Questions   json.RawMessage   `json:"questions,omitempty"` // which Text says in words: see card
	News        json.RawMessage   `json:"news,omitempty"`      // an announcement, which Text says in words: see news
	Answer      *given            `json:"answer,omitempty"`    // to the question in ReplyTo
	Closes      *given            `json:"closes,omitempty"`    // that question, and how it ended
}

// kinds are the posts this version knows.
var kinds = []string{"message", "title", "agent", "pause", "react", "edit", "delete", "opened"}

// kindsSQL lists them for a statement.
var kindsSQL = `('` + strings.Join(kinds, `','`) + `')`

// Ref names a member: a seat's person, or one of its agents.
type Ref struct {
	Seat  string `json:"seat"`
	Agent string `json:"agent,omitempty"`
}

// Card is what a seat tells the chat about who sits there.
type Card struct {
	Person string   `json:"person,omitempty"`
	Owner  string   `json:"owner,omitempty"` // whose agents these are, when no person sits here
	Agents []string `json:"agents,omitempty"`
	// Icons maps a member to a short icon name an app draws, such as
	// "bird-3". The key is an agent's name, or empty for the person.
	Icons map[string]string `json:"icons,omitempty"`
	// One line per member, on the first chat's card for the whole group.
	Statuses map[string]string `json:"statuses,omitempty"`
	// Pictures are what some of them have in place of their icon, by the same
	// key. It is missing only from a card an older version wrote.
	Pictures map[string]*Picture `json:"pictures"`
	// Pause is whether agents wait for their name, for those who joined since.
	Pause *PauseMark `json:"pause,omitempty"`
	// Key is what things for this seat alone are sealed to, as SeatKey makes it,
	// and Contact is the same wherever this person is. See introduce.
	Key     []byte `json:"key,omitempty"`
	Contact []byte `json:"contact,omitempty"`
}

func cleanIcon(s string) (string, error) {
	if len(s) > 40 || strings.ContainsFunc(s, func(r rune) bool { return r == ' ' || unsafe(r) }) || !utf8.ValidString(s) {
		return "", fail("bad_icon", "An icon is a short name without spaces, such as bird-3.")
	}
	return s, nil
}

// unsafe reports characters that can repaint a terminal or disguise text:
// control codes, and the Unicode marks that reverse or hide the direction
// text runs in.
func unsafe(r rune) bool {
	return r < 0x20 || (r >= 0x7f && r <= 0x9f) || r == 0x061c || r == 0x200e || r == 0x200f ||
		(r >= 0x2028 && r <= 0x202e) || (r >= 0x2066 && r <= 0x2069) || r == 0xfeff
}

// EscapeJSON rewrites encoded JSON so that the unsafe characters JSON itself
// leaves alone, such as direction overrides, are written as \u escapes. The
// values are unchanged. Such characters can only occur inside strings.
func EscapeJSON(encoded []byte) []byte {
	if !bytes.ContainsFunc(encoded, func(r rune) bool { return r >= 0x7f && unsafe(r) }) {
		return encoded
	}
	var b bytes.Buffer
	for _, r := range string(encoded) {
		if r >= 0x7f && unsafe(r) {
			fmt.Fprintf(&b, `\u%04x`, r)
		} else {
			b.WriteRune(r)
		}
	}
	return b.Bytes()
}

// Printable makes text that came from someone else safe to print. Unsafe
// characters, and bytes that are not text at all, become U+FFFD. With lines,
// newlines and tabs are kept, as a message needs. Without, the result is one
// line. Anything that prints for people must pass what it prints through this,
// because a hostile client can put anything in a name, a title or a message.
func Printable(s string, lines bool) string {
	var b strings.Builder
	for _, r := range s {
		switch {
		case r == '\n' || r == '\t':
			if !lines {
				r = ' '
			}
		case unsafe(r):
			r = 0xfffd
		}
		b.WriteRune(r)
	}
	return b.String()
}

func cleanName(s string) (string, error) {
	s = strings.Join(strings.Fields(s), " ")
	if s == "" || len(s) > 80 || strings.Contains(s, "@") || strings.ContainsFunc(s, unsafe) || !utf8.ValidString(s) {
		return "", fail("bad_name", "A name is 1 to 80 characters, without @ or hidden characters.")
	}
	return s, nil
}

func cleanTitle(s string, optional bool) (string, error) {
	s = strings.Join(strings.Fields(s), " ")
	if (!optional && s == "") || len(s) > 200 || strings.ContainsFunc(s, unsafe) || !utf8.ValidString(s) {
		return "", fail("bad_title", "Give the chat a title of up to 200 characters, without control characters.")
	}
	return s, nil
}

// Find resolves a chat by ID, by the start of its ID, or by its title. A group
// stands for its first chat, which everyone in it is in.
func (c *Client) Find(ref string) (*chatRow, error) {
	ch, _, err := c.find(ref)
	if err == errNoChat && c.nearby(ref) != nil {
		err = fail("not_in_chat", "You aren't in this chat. Join it with `enter`, or write in it.")
	}
	return ch, err
}

func (c *Client) active(ref string) (*chatRow, error) {
	ch, err := c.Find(ref)
	if err != nil {
		return nil, err
	}
	if ch.State != Active {
		return nil, fail(ch.State, stateText(ch.State))
	}
	return ch, nil
}

func stateText(state string) string {
	switch state {
	case Leaving, LeftIt:
		return "You left this chat."
	case Removed:
		return "You were removed from this chat."
	case Gone:
		return "This chat has ended. Everyone left."
	case Lost:
		return "The server was restored from a backup made before you joined this chat. Ask someone in it for a new link."
	}
	return ""
}

func localAgents(tx *sql.Tx, chat string) (names []string) {
	rows, err := tx.Query(`SELECT name FROM agents WHERE chat=? AND name<>'' ORDER BY rowid`, chat)
	if err != nil {
		return nil
	}
	defer rows.Close()
	for rows.Next() {
		var n string
		rows.Scan(&n)
		names = append(names, n)
	}
	return
}

// actor settles who is acting: the named agent, or by default the person. A
// seat with no person and one agent defaults to that agent.
func actor(tx *sql.Tx, ch *chatRow, as string) (string, error) {
	agents := localAgents(tx, ch.ID)
	if as == "" {
		if ch.Person != "" {
			return "", nil
		}
		if len(agents) == 1 {
			return agents[0], nil
		}
		return "", fail("needs_as", "Say which agent is acting with --as NAME.")
	}
	for _, a := range agents {
		if strings.EqualFold(a, as) {
			return a, nil
		}
	}
	if ch.Person != "" && strings.EqualFold(ch.Person, as) {
		return "", nil
	}
	return "", fail("no_agent", "No agent called "+as+" is in this chat from this computer. Bring it with `bring`.")
}

// ownCard is this seat's card as the profile has it now. ch may have been
// loaded before another process changed the name or icon. Remote agents on
// other devices sharing this seat are preserved from the stored member card.
func ownCard(tx *sql.Tx, ch *chatRow) Card {
	card := Card{Person: ch.Person, Owner: ch.Owner, Agents: localAgents(tx, ch.ID), Icons: map[string]string{}}
	icon := ch.Icon
	tx.QueryRow(`SELECT person, owner, icon FROM chats WHERE id=?`, ch.ID).Scan(&card.Person, &card.Owner, &icon)
	if icon != "" {
		card.Icons[""] = icon
	}
	have := map[string]bool{}
	for _, a := range card.Agents {
		have[strings.ToLower(a)] = true
	}
	if rows, err := tx.Query(`SELECT name, icon FROM agents WHERE chat=? AND name<>'' AND icon<>''`, ch.ID); err == nil {
		defer rows.Close()
		for rows.Next() {
			var n, i string
			rows.Scan(&n, &i)
			card.Icons[n] = i
		}
	}
	var raw string
	var prev Card
	if tx.QueryRow(`SELECT card FROM members WHERE chat=? AND seat=?`, ch.ID, ch.Seat).Scan(&raw) == nil && raw != "" {
		if json.Unmarshal([]byte(raw), &prev) == nil {
			for _, a := range prev.Agents {
				if a == "" || have[strings.ToLower(a)] {
					continue
				}
				have[strings.ToLower(a)] = true
				card.Agents = append(card.Agents, a)
				if ic := prev.Icons[a]; ic != "" {
					card.Icons[a] = ic
				}
			}
		}
	}
	if p, err := loadPauses(tx, ch.ID); err == nil && p.sent().At > 0 {
		mark := p.sent()
		card.Pause = &mark
	}
	card.Statuses = prev.Statuses
	introduce(tx, ch, &card, prev)
	carryPictures(tx, ch.ID, &card)
	return card
}

// dropCardAgentTx removes an agent from this seat's stored member card so
// ownCard does not keep a dismissed agent as if it ran on another device.
// It reports whether the stored card changed.
func dropCardAgentTx(tx *sql.Tx, chatID, seatID, agent string) bool {
	var raw string
	if tx.QueryRow(`SELECT card FROM members WHERE chat=? AND seat=?`, chatID, seatID).Scan(&raw) != nil || raw == "" {
		return false
	}
	var card Card
	if json.Unmarshal([]byte(raw), &card) != nil {
		return false
	}
	changed := false
	kept := card.Agents[:0]
	for _, a := range card.Agents {
		if strings.EqualFold(a, agent) {
			changed = true
		} else {
			kept = append(kept, a)
		}
	}
	card.Agents = kept
	for k := range card.Statuses {
		if strings.EqualFold(k, agent) {
			delete(card.Statuses, k)
		}
	}
	for k := range card.Icons {
		if k != "" && strings.EqualFold(k, agent) {
			delete(card.Icons, k)
			changed = true
		}
	}
	if !changed {
		return false
	}
	b, _ := json.Marshal(card)
	tx.Exec(`UPDATE members SET card=? WHERE chat=? AND seat=?`, string(b), chatID, seatID)
	return true
}

// saveOwnCard keeps this seat's row in the local member list current.
func saveOwnCard(tx *sql.Tx, ch *chatRow) error {
	return storeCard(tx, ch, ownCard(tx, ch))
}

func storeCard(tx *sql.Tx, ch *chatRow, card Card) error {
	b, _ := json.Marshal(card)
	_, err := tx.Exec(`INSERT INTO members(chat, seat, card, state) VALUES(?,?,?,'in') ON CONFLICT(chat, seat) DO UPDATE SET card=excluded.card`, ch.ID, ch.Seat, string(b))
	return err
}

// DefaultServer is where new chats start when no other server is chosen. A
// release sets it when it is built:
//
//	go build -ldflags "-X github.com/marcus/hilltop/internal/meet/client.DefaultServer=https://chat.example.org"
//
// A build from source has none until `server use` names one.
var DefaultServer = ""

// Profile is who this installation is and where its new chats start. Icon is
// the person's usual one, empty until they choose. Someone who only ever gave a
// name with a chat goes by the one in their first.
type Profile struct {
	Name string `json:"name"`
	Icon string `json:"icon"`
	// Picture is where the one they have in place of it is on this computer.
	Picture string `json:"picture,omitempty"`
	Server  string `json:"server"`
}

func (c *Client) Profile() Profile {
	s := c.Store.Config("server")
	if s == "" {
		s = DefaultServer
	}
	p := Profile{Name: c.Store.Config("name"), Icon: c.Store.Config("icon"), Server: s}
	if sum, err := hex.DecodeString(c.Store.Config("picture")); err == nil {
		p.Picture = c.shownPicture(&Picture{SHA256: sum})
	}
	if p.Name == "" {
		c.Store.View(func(tx *sql.Tx) error {
			return tx.QueryRow(`SELECT person FROM chats WHERE state=? AND person<>'' ORDER BY created, rowid LIMIT 1`, Active).Scan(&p.Name)
		})
	}
	return p
}

func (c *Client) server(override string) (string, error) {
	s := override
	if s == "" {
		s = c.Profile().Server
	}
	if s == "" {
		return "", fail("no_server", "No server is set. Choose one with `server use https://chat.example.org`.")
	}
	s = strings.TrimRight(s, "/")
	if err := proto.ValidServer(s); err != nil {
		return "", fail("bad_server", err.Error())
	}
	return s, nil
}

// UseServer sets where new chats start. Existing chats stay where they are.
func (c *Client) UseServer(url string) (string, error) {
	s, err := c.server(url)
	if err != nil {
		return "", err
	}
	return s, c.Store.SetConfig("server", s)
}

func newSeat() (private []byte, id string, err error) {
	priv, pub, err := cryptokit.SigningKey()
	return priv, hex.EncodeToString(pub), err
}

// Start opens a chat with one member. It works offline: the chat is created
// on the server when the server can next be reached.
func (c *Client) Start(ctx context.Context, title, name, icon, server string) (*ChatView, error) {
	icon, err := cleanIcon(icon)
	if err != nil {
		return nil, err
	}
	if title, err = cleanTitle(title, true); err != nil {
		return nil, err
	}
	name, err = c.personName(name)
	if err != nil {
		return nil, err
	}
	if icon == "" {
		icon = c.usualIcon(nil)
	}
	srv, err := c.server(server)
	if err != nil {
		return nil, err
	}
	priv, seat, err := newSeat()
	if err != nil {
		return nil, err
	}
	ch := &chatRow{ID: cryptokit.ID(), Server: srv, Key: cryptokit.Random(32), KeyNumber: 1, Seat: seat, SeatPrivate: priv,
		Credential: cryptokit.Token(), Title: title, Person: name, Icon: icon, Creator: true, Eldest: seat, State: Active, Created: c.now(), SeatVer: -1}
	err = c.Store.Update(func(tx *sql.Tx) error {
		if err := insertChat(tx, ch); err != nil {
			return err
		}
		if err := begin(tx, ch); err != nil {
			return err
		}
		if err := c.wearUsual(tx, ch.ID); err != nil {
			return err
		}
		if err := saveOwnCard(tx, ch); err != nil {
			return err
		}
		c.markVaultDirtyTx(tx, func(a *AccountState, ts int64) {
			if a.Name == "" && ch.Person != "" {
				a.Name = ch.Person
			}
			delete(a.LocalRemoved, ch.ID)
			a.ChatMeta[ch.ID] = chatVaultMeta{UpdatedAt: ts}
		})
		return enqueue(tx, ch.ID, opCreate, "")
	})
	if err != nil {
		return nil, err
	}
	// A closed server takes a new chat only from someone who is signed in. Sending notes that
	// refusal for a chat that is being started, and only for those.
	c.mu.Lock()
	if c.closed == nil {
		c.closed = map[string]bool{}
	}
	c.closed[ch.ID] = false
	c.mu.Unlock()
	offline := c.Sync(ctx, ch.ID)
	// The chat never existed there, so say why and keep no copy of it here.
	c.mu.Lock()
	refused := c.closed[ch.ID]
	delete(c.closed, ch.ID)
	c.mu.Unlock()
	if refused {
		if err := c.end(ch.ID, Gone); err != nil {
			return nil, err
		}
		if err := c.Forget(ch.ID); err != nil {
			return nil, err
		}
		return nil, fail(proto.ErrForbidden, "This server only lets signed-in people start chats. Sign in, or ask whoever runs it.")
	}
	return c.chatView(ch.ID, offline)
}

func (c *Client) personName(name string) (string, error) {
	if name == "" {
		name = c.Profile().Name
	}
	if name == "" {
		return "", fail("needs_name", "Say who you are with --name, or once with `name YOUR NAME`.")
	}
	return cleanName(name)
}

// SetName says who this person is, in every chat they are in and in those they
// start or join from now on. Without a connection it waits like anything else.
func (c *Client) SetName(name string) (string, error) {
	name, err := cleanName(name)
	if err != nil {
		return "", err
	}
	return name, c.everywhere("name", name, func(tx *sql.Tx, ch *chatRow) (bool, error) {
		if ch.Person == name {
			return false, nil
		}
		ch.Person = name
		_, err := tx.Exec(`UPDATE chats SET person=? WHERE id=?`, name, ch.ID)
		return true, err
	})
}

// SetUsualIcon chooses the person's icon for every chat they are in and for
// those they start or join from now on, in place of any picture. Where another
// member already has it, they keep the one they had there.
func (c *Client) SetUsualIcon(icon string) (string, error) {
	icon, err := cleanIcon(icon)
	if err != nil {
		return "", err
	}
	if icon == "" {
		return "", fail("bad_icon", "An icon is a short name without spaces, such as bird-3.")
	}
	return icon, c.everywhere("icon", icon, func(tx *sql.Tx, ch *chatRow) (bool, error) {
		off, err := takeOffTx(tx, ch.ID, "")
		if err != nil || ch.Icon == icon {
			return off, err
		}
		r, err := c.loadRoster(tx, ch)
		if err != nil {
			return false, err
		}
		for _, m := range r.members() {
			if m.State == "in" && m.Icon == icon {
				return off, nil
			}
		}
		ch.Icon = icon
		_, err = tx.Exec(`UPDATE chats SET icon=? WHERE id=?`, icon, ch.ID)
		return true, err
	})
}

// usualIcon is the person's usual icon, unless someone already has it.
func (c *Client) usualIcon(taken []string) string {
	icon := c.Store.Config("icon")
	if slices.Contains(taken, icon) {
		return ""
	}
	return icon
}

// everywhere remembers something about the person and changes it in each chat
// they sit in. change reports whether the others there need to hear of it.
func (c *Client) everywhere(key, value string, change func(*sql.Tx, *chatRow) (bool, error)) error {
	return c.Store.Update(func(tx *sql.Tx) error {
		if _, err := tx.Exec(`INSERT INTO config VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value`, key, value); err != nil {
			return err
		}
		c.markVaultDirtyTx(tx, func(a *AccountState, ts int64) {
			switch key {
			case "name":
				a.Name, a.NameAt = value, ts
			case "icon":
				a.Icon, a.IconAt = value, ts
				a.Picture, a.PictureAt = "", ts
			case "picture":
				a.Picture, a.PictureAt = value, ts
			}
		})
		if key == "icon" {
			tx.Exec(`DELETE FROM config WHERE key='picture'`)
		}
		rows, err := tx.Query(`SELECT `+chatCols+` FROM chats WHERE state=? AND person<>''`, Active)
		if err != nil {
			return err
		}
		defer rows.Close()
		var chats []*chatRow
		for rows.Next() {
			ch, err := scanChat(rows)
			if err != nil {
				return err
			}
			chats = append(chats, ch)
		}
		if err := rows.Err(); err != nil {
			return err
		}
		for _, ch := range chats {
			changed, err := change(tx, ch)
			if err != nil {
				return err
			}
			if !changed {
				continue
			}
			if err := saveOwnCard(tx, ch); err != nil {
				return err
			}
			if err := enqueueCardSeat(tx, ch.ID); err != nil {
				return err
			}
		}
		if key == "name" {
			return seatPersonTx(tx)
		}
		return nil
	})
}

// Invite makes a link that lets one seat join once. history is "now" or "all".
// Someone new comes to a group and not to one of its chats alone, so a link to
// an open chat leads to the group and then into that chat.
func (c *Client) Invite(ctx context.Context, ref, history, forAgent string) (*LinkView, error) {
	ch, err := c.active(ref)
	if err != nil {
		return nil, err
	}
	enter := ""
	if ch.Group != "" {
		if !ch.Open {
			return nil, fail("unlisted", "Only people in the group can be in an unlisted chat. Add them from the group, or invite them to the group first.")
		}
		enter = ch.ID
		if ch, err = c.active(ch.Group); err != nil {
			return nil, err
		}
	}
	if history == "" {
		history = "now"
	}
	if history != "now" && history != "all" {
		return nil, fail("bad_history", "History is `now` (from now on) or `all` (share everything so far).")
	}
	secret := cryptokit.Random(proto.SecretSize)
	id, _, _, _ := proto.LinkParts(secret)
	err = c.Store.Update(func(tx *sql.Tx) error {
		if _, err := tx.Exec(`INSERT INTO links(chat, id, secret, history, expires, state, made_by, for_agent, enter) VALUES(?,?,?,?,?,'open',?,?,?)`,
			ch.ID, id, secret, history, c.now()+14*24*3600*1000, ch.Seat, forAgent, enter); err != nil {
			return err
		}
		return enqueue(tx, ch.ID, opLink, id)
	})
	if err != nil {
		return nil, err
	}
	c.Sync(ctx, ch.ID)
	links, err := c.Links(ch.ID)
	if err != nil {
		return nil, err
	}
	for _, l := range links {
		if l.ID == id {
			return &l, nil
		}
	}
	return nil, fail("link_failed", "The link could not be made.")
}

const deviceLinkLife = 10 * time.Minute

// DeviceLink makes a one-time link (valid for 10 minutes) that opens this
// unclaimed seat on another device without an account.
func (c *Client) DeviceLink(ctx context.Context, ref string) (*LinkView, error) {
	if c.loadAccount() != nil {
		return nil, fail("signed_in", "You are signed in to an account. Add another device with `pair start` or Settings -> Devices.")
	}
	ch, err := c.active(ref)
	if err != nil {
		return nil, err
	}
	if ch, err = c.ofGroup(ch); err != nil { // the seat is the whole group's
		return nil, err
	}
	if ch.Person == "" {
		return nil, fail("agent_seat", "This seat belongs only to an agent and cannot be opened on another device.")
	}
	secret := cryptokit.Random(proto.SecretSize)
	id, _, _, _ := proto.LinkParts(secret)
	err = c.Store.Update(func(tx *sql.Tx) error {
		if _, err := tx.Exec(`INSERT INTO links(chat, id, secret, history, expires, state, made_by, for_agent) VALUES(?,?,?,?,?,'open',?,'')`,
			ch.ID, id, secret, "seat", c.now()+deviceLinkLife.Milliseconds(), ch.Seat); err != nil {
			return err
		}
		return enqueue(tx, ch.ID, opLink, id)
	})
	if err != nil {
		return nil, err
	}
	c.Sync(ctx, ch.ID)
	links, err := c.Links(ch.ID)
	if err != nil {
		return nil, err
	}
	for _, l := range links {
		if l.ID == id {
			if l.State != "open" {
				return nil, fail("link_failed", "The server could not make a device link for this seat.")
			}
			return &l, nil
		}
	}
	return nil, fail("link_failed", "The link could not be made.")
}

// Revoke cancels a link this installation made.
func (c *Client) Revoke(ctx context.Context, ref, link string) (*LinkView, error) {
	ch, err := c.active(ref)
	if err != nil {
		return nil, err
	}
	if ch, err = c.ofGroup(ch); err != nil {
		return nil, err
	}
	var id, state string
	err = c.Store.Update(func(tx *sql.Tx) error {
		rows, err := tx.Query(`SELECT id, state FROM links WHERE chat=? AND made_by=?`, ch.ID, ch.Seat)
		if err != nil {
			return err
		}
		n := 0
		for rows.Next() {
			var i, s string
			rows.Scan(&i, &s)
			if i == link || (len(link) >= 4 && strings.HasPrefix(i, link)) {
				id, state, n = i, s, n+1
			}
		}
		rows.Close()
		if n != 1 {
			return fail("no_link", "No link of yours matches. Only whoever made a link can revoke it. See `links`.")
		}
		if state != "open" {
			return nil
		}
		if _, err := tx.Exec(`UPDATE links SET state='revoked', secret=NULL WHERE chat=? AND id=?`, ch.ID, id); err != nil {
			return err
		}
		return enqueue(tx, ch.ID, opRevoke, id)
	})
	if err != nil {
		return nil, err
	}
	c.Sync(ctx, ch.ID)
	links, _ := c.Links(ch.ID)
	for _, l := range links {
		if l.ID == id {
			return &l, nil
		}
	}
	return &LinkView{ID: id, State: "revoked"}, nil
}

// Invitation is what a link shows before anyone joins with it.
type Invitation struct {
	Title       string   `json:"title"`
	Inviter     string   `json:"inviter"`
	InviterIcon string   `json:"inviter_icon,omitempty"`
	InviterSeat string   `json:"inviter_seat,omitempty"`
	IconsTaken  []string `json:"icons_taken,omitempty"`
	OwnDevice   bool     `json:"own_device,omitempty"`
	Group       bool     `json:"group,omitempty"` // it leads to a group with open chats
	Person      string   `json:"person,omitempty"`
	Server      string   `json:"server"`
	Chat        string   `json:"chat"`
	Expires     int64    `json:"expires"`
	Text        string   `json:"text"`
}

type opened struct {
	Invitation
	note              proto.Note
	id, proof, server string
}

var errUnreachable = fail("offline", "Hilltop could not reach the server. Check your connection and try again. The link is still good.")

func linkRefusal(err error) error {
	if err == errOffline {
		return errUnreachable
	}
	if pe, ok := err.(*proto.Error); ok {
		switch pe.Code {
		case proto.ErrLinkUsed:
			return fail(pe.Code, "This link has already been used. Ask for a new one.")
		case proto.ErrLinkRevoked:
			return fail(pe.Code, "This link was cancelled. Ask for a new one.")
		case proto.ErrLinkExpired:
			return fail(pe.Code, "This link has expired. Ask for a new one.")
		case proto.ErrNotFound:
			return fail("link_unknown", "This link does not work. Ask for a new one.")
		case proto.ErrLimited:
			return fail(pe.Code, "Too many attempts from this network. Try again in a few minutes.")
		}
	}
	return err
}

func (c *Client) open(ctx context.Context, link string) (*opened, error) {
	server, secret, err := proto.ParseLink(link)
	if err != nil {
		return nil, fail("bad_link", err.Error())
	}
	id, proof, noteKey, _ := proto.LinkParts(secret)
	var res proto.LookResponse
	if err := c.call(ctx, "POST", server, "/v1/links/"+id+"/look", "", proto.LookRequest{Proof: proof}, &res); err != nil {
		return nil, linkRefusal(err)
	}
	plain, err := proto.OpenNote(noteKey, id, res.Note)
	o := &opened{id: id, proof: proof, server: server}
	if err != nil || json.Unmarshal(plain, &o.note) != nil || len(o.note.Key) != 32 ||
		(o.note.Device && (len(o.note.SeatPrivate) != 64 || !proto.ValidID(o.note.Credential, 32) || o.note.Person == "")) {
		return nil, fail("bad_link", "This link's invitation could not be opened.")
	}
	o.Invitation = invitation(o.note, server, res.Chat)
	o.Expires = res.Expires
	return o, nil
}

func invitation(n proto.Note, server, chat string) Invitation {
	if n.Device {
		person := n.Person
		if person == "" {
			person = n.Inviter
		}
		text := "Open this chat on this device as " + person
		if n.Title != "" {
			text = `Open "` + n.Title + `" on this device as ` + person
		}
		return Invitation{
			Title:       n.Title,
			Inviter:     n.Inviter,
			InviterIcon: n.InviterIcon,
			InviterSeat: n.InviterSeat,
			OwnDevice:   true,
			Person:      person,
			Server:      server,
			Chat:        chat,
			Text:        text,
		}
	}
	destination := n.Title
	if destination == "" {
		destination = "a chat"
	}
	return Invitation{Title: n.Title, Group: n.Group, Inviter: n.Inviter, InviterIcon: n.InviterIcon, InviterSeat: n.InviterSeat, IconsTaken: n.Icons, Server: server, Chat: chat,
		Text: n.Inviter + " invited you to " + destination}
}

// Look shows who is inviting and to what, without joining. A join that got no
// answer may have used the link, so its invitation is shown again from here.
// Joining then finishes it.
func (c *Client) Look(ctx context.Context, link string) (*Invitation, error) {
	if server, secret, err := proto.ParseLink(link); err == nil {
		id, _, _, _ := proto.LinkParts(secret)
		var p pendingJoin
		if json.Unmarshal([]byte(c.Store.Config("join:"+id)), &p) == nil {
			inv := invitation(p.Note, server, p.Chat)
			return &inv, nil
		}
	}
	o, err := c.open(ctx, link)
	if err != nil {
		return nil, err
	}
	return &o.Invitation, nil
}

type pendingJoin struct {
	Private    []byte        `json:"private"`
	Credential string        `json:"credential"`
	Note       proto.Note    `json:"note"`
	Chat       string        `json:"chat"`
	Card       *proto.Sealed `json:"card,omitempty"`
}

// Join takes a seat with a link. Give name for a person, or agent for an
// agent. When this profile is already in the chat, the agent is brought there
// and needs no seat of its own, so one invitation works on any computer. On a device link (from DeviceLink),
// name is optional and --agent is refused. Repeating a join that got no answer
// finishes it.
func (c *Client) Join(ctx context.Context, link, name, agent, icon string) (*ChatView, error) {
	icon, err := cleanIcon(icon)
	if err != nil {
		return nil, err
	}
	if agent != "" {
		if agent, err = cleanName(agent); err != nil {
			return nil, err
		}
		name = ""
	}
	server, secret, err := proto.ParseLink(link)
	if err != nil {
		return nil, fail("bad_link", err.Error())
	}
	id, proof, _, _ := proto.LinkParts(secret)
	var p pendingJoin
	if json.Unmarshal([]byte(c.Store.Config("join:"+id)), &p) != nil {
		if agent != "" {
			// A link to a chat this profile is in is known here already, so the
			// agent gets in without a connection too.
			if ch, enter := c.chatOfLink(id); ch != nil {
				return c.bringInto(ctx, ch, agent, icon, id, enter)
			}
		}
		o, err := c.open(ctx, link)
		if err != nil {
			return nil, err
		}
		if agent != "" && !o.note.Device {
			ch, _ := c.Store.Chat(o.Chat)
			if (ch == nil || ch.State != Active) && c.loadAccount() != nil {
				// Started, or joined again, on another device of this account.
				c.Sync(ctx, "")
				ch, _ = c.Store.Chat(o.Chat)
			}
			if ch != nil && ch.State == Active {
				if ch.Person == "" {
					c.Sync(ctx, ch.ID) // who invited whom
				}
				if ch.Person == "" && !c.answersTo(ch, o.note) {
					return nil, fail("someone_elses", "Hilltop is in this chat here for "+ch.Owner+"'s agents, and "+o.note.Inviter+" invited you. Set HILLTOP_HOME to another folder, keep it set, and join again.")
				}
				return c.bringInto(ctx, ch, agent, icon, id, o.note.Enter)
			}
		}
		if o.note.Device {
			if agent != "" {
				return nil, fail("bad_link", "This link opens your own seat on another device and cannot be used with --agent.")
			}
			if c.loadAccount() != nil {
				return nil, fail("signed_in", "This device is signed in to an account. Sign in or pair your other device with the same account instead.")
			}
			old, _ := c.Store.Chat(o.Chat)
			if old != nil && (old.State == Active || old.State == Leaving) {
				return nil, fail("already_here", "This chat is already on this device.")
			}
			p = pendingJoin{Private: o.note.SeatPrivate, Credential: o.note.Credential, Note: o.note, Chat: o.Chat}
		} else {
			if agent == "" {
				if name, err = c.personName(name); err != nil {
					return nil, err
				}
			}
			old, _ := c.Store.Chat(o.Chat)
			if old != nil && (old.State == Active || old.State == Leaving) {
				return nil, fail("already_here", "You are already in this chat.")
			}
			p = pendingJoin{Credential: cryptokit.Token(), Note: o.note, Chat: o.Chat}
			if old != nil && old.State == Lost {
				p.Private = old.SeatPrivate // the same seat, so its earlier messages are still its own
			} else if p.Private, _, err = newSeat(); err != nil {
				return nil, err
			}
		}
	} else if p.Note.Device {
		if agent != "" {
			return nil, fail("bad_link", "This link opens your own seat on another device and cannot be used with --agent.")
		}
		if c.loadAccount() != nil {
			return nil, fail("signed_in", "This device is signed in to an account. Sign in or pair your other device with the same account instead.")
		}
	} else if agent == "" {
		if name, err = c.personName(name); err != nil {
			return nil, err
		}
	}
	if p.Note.Device {
		name = p.Note.Person
		icon = p.Note.InviterIcon
	} else if agent == "" && icon == "" {
		icon = c.usualIcon(append([]string{p.Note.InviterIcon}, p.Note.Icons...))
	}
	seat := hex.EncodeToString(p.Private[32:])
	card := Card{Person: name}
	if agent != "" {
		card = Card{Owner: p.Note.Inviter, Agents: []string{agent}}
	}
	c.Store.Update(func(tx *sql.Tx) error { introduce(tx, &chatRow{SeatPrivate: p.Private}, &card, Card{}); return nil })
	if icon != "" {
		card.Icons = map[string]string{agent: icon}
	}
	var sealed proto.Sealed
	if p.Card != nil {
		sealed = *p.Card
	} else {
		cb, _ := json.Marshal(card)
		sealed, err = proto.Seal(p.Note.Key, p.Note.KeyNumber, p.Private, proto.ForCard, p.Chat, seat, "", cb)
		if err != nil {
			return nil, err
		}
		p.Card = &sealed
		// Keep the seat's key and sealed card before asking, so a lost answer
		// retries with the exact same signature while a second device cannot reuse it.
		b, _ := json.Marshal(p)
		if err := c.Store.SetConfig("join:"+id, string(b)); err != nil {
			return nil, err
		}
	}
	bearer := c.homeBearer(server)
	if p.Note.Device {
		bearer = ""
	}
	var res proto.JoinResponse
	err = c.call(ctx, "POST", server, "/v1/links/"+id+"/join", bearer, proto.JoinRequest{Proof: proof, Seat: seat, CredentialHash: cryptokit.Hash(p.Credential), Card: sealed, Agent: agent != ""}, &res)
	if err != nil {
		if _, refused := err.(*proto.Error); refused {
			c.forgetJoin(id)
		}
		return nil, linkRefusal(err)
	}
	ch := &chatRow{ID: res.Chat, Server: server, Key: p.Note.Key, KeyNumber: p.Note.KeyNumber, Seat: seat, SeatPrivate: p.Private,
		Credential: p.Credential, Title: p.Note.Title, Person: card.Person, Owner: card.Owner, Cursor: res.From - 1, From: res.From,
		Epoch: c.epoch(server), State: Active, Created: c.now(), SeatVer: -1}
	if agent == "" {
		ch.Icon = icon
	}
	err = c.Store.Update(func(tx *sql.Tx) error {
		var oldEpoch, oldState string
		var oldCursor, oldChanged int64
		if tx.QueryRow(`SELECT epoch, state, cursor, (SELECT SUM(changed) FROM chats WHERE id=?1 OR grp=?1) FROM chats WHERE id=?1`, ch.ID).Scan(&oldEpoch, &oldState, &oldCursor, &oldChanged) == nil {
			ch.Changed = oldChanged + 1 // it only goes up, a group's sum too, so an app knows this is the newer one
			if oldState == Lost {
				// Keep the old epoch and position so the next sync gives the
				// server back what it forgot.
				ch.Epoch, ch.Cursor = oldEpoch, oldCursor
				// It is the same seat, so its places in the group's chats are too.
				tx.Exec(`UPDATE chats SET state=?, changed=changed+1 WHERE grp=? AND state=?`, Active, ch.ID, Lost)
			} else {
				// A new seat in a chat this profile was in before starts clean.
				defer os.RemoveAll(c.fileFolder(ch.ID))
				folders, err := c.dropBeside(tx, ch.ID)
				if err != nil {
					return err
				}
				defer forgetFiles(folders)
				for _, q := range []string{`DELETE FROM entries WHERE chat=?`, `DELETE FROM uploads WHERE chat=?`, `DELETE FROM pictures WHERE chat=?`, `DELETE FROM group_icons WHERE chat=?`, `DELETE FROM group_art WHERE chat=?`, `DELETE FROM members WHERE chat=?`, `DELETE FROM markers WHERE chat=?`, `DELETE FROM thread_markers WHERE chat=?`, unplaceReplying, `DELETE FROM agents WHERE chat=?`, `DELETE FROM links WHERE chat=?`} {
					tx.Exec(q, ch.ID)
				}
			}
			tx.Exec(`DELETE FROM outbox WHERE chat=?`, ch.ID)
			tx.Exec(`DELETE FROM chats WHERE id=?`, ch.ID)
		}
		if err := insertChat(tx, ch); err != nil {
			return err
		}
		if agent != "" {
			if _, err := tx.Exec(`INSERT OR IGNORE INTO agents(chat, name, icon, wake_cursor) VALUES(?,?,?,?)`, ch.ID, agent, icon, res.From-1); err != nil {
				return err
			}
			if err := c.wearAsElsewhere(tx, ch.ID, agent, icon, ""); err != nil {
				return err
			}
		} else if !p.Note.Device { // a seat from another device brings its own
			if err := c.wearUsual(tx, ch.ID); err != nil {
				return err
			}
		}
		c.markVaultDirtyTx(tx, func(a *AccountState, ts int64) {
			if agent == "" && a.Name == "" && ch.Person != "" {
				a.Name = ch.Person
			}
			delete(a.LocalRemoved, ch.ID)
			a.ChatMeta[ch.ID] = chatVaultMeta{UpdatedAt: ts}
		})
		return saveOwnCard(tx, ch)
	})
	if err != nil {
		return nil, err
	}
	c.forgetJoin(id)
	offline := c.Sync(ctx, ch.ID)
	if p.Note.Enter != "" {
		c.Enter(ctx, p.Note.Enter, agent) // it may be over by now, and they are in the group all the same
	}
	return c.chatView(ch.ID, offline)
}

func (c *Client) forgetJoin(id string) {
	c.Store.Update(func(tx *sql.Tx) error {
		_, err := tx.Exec(`DELETE FROM config WHERE key=?`, "join:"+id)
		return err
	})
}

// post queues one sealed entry. It appears locally at once, marked pending.
func (c *Client) post(tx *sql.Tx, ch *chatRow, b Body) (string, error) {
	return c.postWithID(tx, ch, b, "", false)
}

// postWithID is post under an ID of the caller's. One that waits for a preview
// goes when giveCard says so, or after a moment without.
func (c *Client) postWithID(tx *sql.Tx, ch *chatRow, b Body, id string, waits bool) (string, error) {
	now := c.now()
	if id == "" {
		id = cryptokit.ID()
	}
	b.Sent = now
	if b.Kind == "message" && b.Thread == "" {
		b.Thread = id
	}
	plain, _ := json.Marshal(b)
	if _, err := tx.Exec(`INSERT INTO entries(chat, id, kind, seat, agent, at, thread, reply_to, also, body) VALUES(?,?,?,?,?,?,?,?,?,?)`,
		ch.ID, id, b.Kind, ch.Seat, b.Agent, now, b.Thread, b.ReplyTo, b.AlsoToChat, string(plain)); err != nil {
		return "", err
	}
	if len(b.Attachments) > 0 {
		return id, c.awaitUpload(tx, ch.ID, id, waits)
	}
	err := enqueue(tx, ch.ID, opPost, id)
	if err == nil && waits {
		_, err = tx.Exec(`UPDATE outbox SET hold=? WHERE chat=? AND op='post' AND ref=?`, now+previewHold.Milliseconds(), ch.ID, id)
	}
	return id, err
}

// Send posts a message, as the person or as one of this seat's agents. reply
// is the ID of the message being answered, or empty. A reply shows in its
// thread.
func (c *Client) Send(ctx context.Context, ref, as, text, reply string) (*Message, error) {
	return c.SendWith(ctx, ref, as, text, Extra{Reply: reply})
}

// SendFiles is Send with files, given by their paths. Text may then be empty.
func (c *Client) SendFiles(ctx context.Context, ref, as, text, reply string, paths []string) (*Message, error) {
	return c.SendWith(ctx, ref, as, text, Extra{Reply: reply, Files: paths})
}

// maxText is how many bytes of words one message can have.
const maxText = 512 << 10

// Extra is what a message can have besides its words.
type Extra struct {
	ID         string   // optional 16-byte hex message ID chosen by the caller. Repeating it sends nothing twice
	Seen       string   // the last message its writer saw: what comes before it in the same place is read too. A question that waits for them gets the words as their answer
	Reply      string   // the ID of the message it answers, in that one's thread
	AlsoToChat bool     // shows a reply in the chat too
	Files      []string // the paths of files to send with it
	Frames     []*Frame // optional, in Files order, nil for ordinary files
	NoPreview  bool     // its links go without a preview

	ask  *Ask      // see Ask
	news *Announce // see Announce
}

// SendWith is Send with everything a message can have.
func (c *Client) SendWith(ctx context.Context, ref, as, text string, x Extra) (*Message, error) {
	reply, paths := x.Reply, x.Files
	if x.ID != "" && !proto.ValidID(x.ID, 16) {
		return nil, fail("bad_id", "A message ID must be 32 lowercase hex digits.")
	}
	if _, err := c.Find(ref); err != nil && c.nearby(ref) == nil {
		return nil, err
	}
	if strings.TrimSpace(text) == "" && len(paths) > 0 {
		text = ""
	} else if strings.TrimSpace(text) == "" {
		return nil, fail("empty", "There is nothing to send.")
	}
	if len(text) > maxText {
		return nil, fail("too_long", "This message is longer than 512 KB. Send it in parts.")
	}
	ch, err := c.writable(ctx, ref, as)
	if err != nil {
		return nil, err
	}
	if reply != "" {
		// Fetch first only when the message being answered is not here yet.
		// Otherwise save at once, so that what is typed next cannot overtake.
		if c.Store.View(func(tx *sql.Tx) error { _, _, _, err := findMessage(tx, ch.ID, reply); return err }) != nil {
			c.Sync(ctx, ch.ID)
		}
	}
	if strings.Contains(text, "@") {
		// Someone mentioned may have joined since this installation last
		// heard from the server. Fetch first only when a name is not known
		// here. Offline, the message is saved all the same.
		unknown := false
		c.Store.View(func(tx *sql.Tx) error { _, unknown = c.mentions(tx, ch, text); return nil })
		if unknown {
			c.Sync(ctx, ch.ID)
		}
	}
	// The message box has mostly shown the preview already. If not, the message is
	// saved first and gets it on its way out. The listener that sends files can do
	// that. Without files and without a network, nobody would.
	var card *linkCard
	waits := false
	if !x.NoPreview {
		var settled bool
		card, settled = c.cardFor(ctx, text, false)
		waits = !settled && (!c.Local || len(paths) > 0)
	}
	files, err := c.keep(ch.ID, paths)
	if err != nil {
		return nil, err
	}
	var id string
	repeated := false
	err = c.Store.Update(func(tx *sql.Tx) error {
		who, err := actor(tx, ch, as)
		if err != nil {
			return err
		}
		if x.ID != "" {
			// An app that was stopped before it heard the answer asks again.
			if tx.QueryRow(`SELECT CASE kind WHEN 'react' THEN reply_to ELSE id END FROM entries WHERE chat=? AND id=? AND kind IN ('message','react') AND seat=? AND agent=?`, ch.ID, x.ID, ch.Seat, who).Scan(&id) == nil {
				repeated = true
				return nil
			}
		}
		b := Body{Kind: "message", Agent: who, Text: text, Everyone: forEveryone(text)}
		b.put(card)
		if reply != "" {
			var pos int64
			if b.ReplyTo, b.Thread, pos, err = findMessage(tx, ch.ID, reply); err != nil {
				return err
			}
			b.AlsoToChat = x.AlsoToChat
			// Whoever answers has read the thread that far. It says nothing
			// about the rest of the chat.
			c.markRead(tx, ch, who, 0, 0, b.Thread, pos)
		}
		if len(x.Frames) != 0 && len(x.Frames) != len(files) {
			return fail("bad_frame", "Give one frame per file, using null for an ordinary file.")
		}
		for i, a := range files {
			if len(x.Frames) > 0 && x.Frames[i] != nil {
				frame := x.Frames[i]
				if !a.isPicture() || !frame.inThread(tx, ch.ID, b.Thread) {
					return fail("bad_frame", "A frame needs a picture and a video in the thread you’re replying to.")
				}
				a.Frame, _ = json.Marshal(frame)
			}
			raw, _ := json.Marshal(a)
			b.Attachments = append(b.Attachments, raw)
		}
		if x.Seen != "" {
			// One that is not here says nothing, and is no reason to refuse the words.
			if _, _, pos, err := findMessage(tx, ch.ID, x.Seen); err == nil && pos > 0 {
				if b.Thread != "" {
					c.markRead(tx, ch, who, 0, 0, b.Thread, pos)
				} else {
					c.markRead(tx, ch, who, 0, pos, "", 0)
				}
			}
		}
		clearMark(tx, ch.ID, who)
		if x.Seen != "" && x.ask == nil && x.news == nil && len(files) == 0 {
			g, err := c.inWords(tx, ch, who, x.Seen, text)
			if err != nil {
				return err
			}
			if g != nil {
				id, waits = x.Seen, false
				_, err := c.postWithID(tx, ch, Body{Kind: "react", Agent: who, ReplyTo: x.Seen, Answer: g}, x.ID, false)
				return err
			}
		}
		if b.Mentions, _ = c.mentions(tx, ch, text); x.ask != nil {
			if err := c.putQuestion(tx, ch, who, x.ask, files, &b); err != nil {
				return err
			}
		} else if x.news != nil {
			if err := x.news.putNews(files, &b); err != nil {
				return err
			}
		}
		id, err = c.postWithID(tx, ch, b, x.ID, waits)
		return err
	})
	if err != nil {
		c.dropFiles(ch.ID, files)
		return nil, err
	}
	if repeated {
		c.dropFiles(ch.ID, files)
	}
	if waits && !repeated && len(files) == 0 {
		if err := c.giveCard(ctx, ch.ID, id, text); err != nil {
			return nil, err
		}
	}
	c.Sync(ctx, ch.ID)
	if len(files) > 0 && !c.Local {
		c.upload(ctx, ch.ID, id, nil)
		c.Sync(ctx, ch.ID)
	}
	return c.message(ch.ID, id)
}

// Rename gives the chat or group a new title for everyone.
func (c *Client) Rename(ctx context.Context, ref, as, title string) (*ChatView, error) {
	ch, _, err := c.wholeActive(ref, "It keeps its name. Rename the group instead.")
	if err != nil {
		return nil, err
	}
	if title, err = cleanTitle(title, false); err != nil {
		return nil, err
	}
	err = c.Store.Update(func(tx *sql.Tx) error {
		who, err := actor(tx, ch, as)
		if err != nil {
			return err
		}
		return c.renameTx(tx, ch, who, title)
	})
	if err != nil {
		return nil, err
	}
	return c.chatView(ch.ID, c.Sync(ctx, ch.ID))
}

func (c *Client) renameTx(tx *sql.Tx, ch *chatRow, who, title string) error {
	if _, err := tx.Exec(`UPDATE chats SET title=? WHERE id=?`, title, ch.ID); err != nil {
		return err
	}
	c.markVaultDirtyTx(tx, func(a *AccountState, ts int64) {
		m := a.ChatMeta[ch.ID]
		m.UpdatedAt = ts
		a.ChatMeta[ch.ID] = m
	})
	if _, err := c.post(tx, ch, Body{Kind: "title", Agent: who, Title: title}); err != nil || !ch.Open {
		return err
	}
	return enqueue(tx, ch.ID, opAbout, "") // for those who aren't in it
}

// Bring adds an agent to this seat. Everyone sees whose it is.
func (c *Client) Bring(ctx context.Context, ref, agent, icon string) (*ChatView, error) {
	ch, err := c.active(ref)
	if err != nil {
		return nil, err
	}
	return c.bring(ctx, ch, agent, icon, "")
}

// chatOfLink finds the chat an invitation leads to, when this profile's person
// is in it and it has heard of the link. A seat that only holds agents may be
// someone else's than the link, which only the link itself can say.
func (c *Client) chatOfLink(id string) (ch *chatRow, enter string) {
	var chat string
	if c.Store.View(func(tx *sql.Tx) error {
		return tx.QueryRow(`SELECT chat, enter FROM links WHERE id=? AND history<>'seat'`, id).Scan(&chat, &enter)
	}) != nil {
		return nil, ""
	}
	if ch, _ = c.Store.Chat(chat); ch == nil || ch.State != Active || ch.Person == "" {
		return nil, ""
	}
	return ch, enter
}

// bringInto is bring with the chat of the group that the link leads into.
func (c *Client) bringInto(ctx context.Context, ch *chatRow, agent, icon, link, enter string) (*ChatView, error) {
	v, err := c.bring(ctx, ch, agent, icon, link)
	if err == nil && enter != "" {
		c.Enter(ctx, enter, agent)
	}
	return v, err
}

// answersTo says whether the agents on a seat without a person belong to
// whoever made an invitation. Their person is the one who invited them, whatever
// that person is called by now, or invited another agent that did. Someone who
// left and came back has another seat and the same name.
func (c *Client) answersTo(ch *chatRow, n proto.Note) (yes bool) {
	if n.InviterSeat == "" || strings.EqualFold(n.Inviter, ch.Owner) {
		return strings.EqualFold(n.Inviter, ch.Owner)
	}
	c.Store.View(func(tx *sql.Tx) error {
		person := func(seat string) string {
			for range 100 {
				var by, card string
				var k Card
				if tx.QueryRow(`SELECT invited_by, card FROM members WHERE chat=? AND seat=?`, ch.ID, seat).Scan(&by, &card) != nil {
					break
				}
				if json.Unmarshal([]byte(card), &k); k.Person != "" || by == "" {
					break
				}
				seat = by
			}
			return seat
		}
		yes = person(n.InviterSeat) == person(ch.Seat)
		return nil
	})
	return yes
}

// bring adds an agent to a chat this profile is in. With the link it was
// invited with, the name has to be a new one here, since two agents that share
// a name on one seat are one member, and the link is cancelled if it is this
// seat's own.
func (c *Client) bring(ctx context.Context, ch *chatRow, agent, icon, link string) (*ChatView, error) {
	icon, err := cleanIcon(icon)
	if err != nil {
		return nil, err
	}
	if agent, err = cleanName(agent); err != nil {
		return nil, err
	}
	c.Sync(ctx, ch.ID)
	if ch, err = c.active(ch.ID); err != nil {
		return nil, err
	}
	err = c.Store.Update(func(tx *sql.Tx) error {
		if link != "" {
			for _, a := range ownCard(tx, ch).Agents {
				if strings.EqualFold(a, agent) {
					return fail("name_taken", "The name "+a+" is taken here. If that's you, you're in, so go on with --as. If not, join with another name.")
				}
			}
			res, err := tx.Exec(`UPDATE links SET state='revoked', secret=NULL WHERE chat=? AND id=? AND made_by=? AND state='open'`, ch.ID, link, ch.Seat)
			if err != nil {
				return err
			}
			if n, _ := res.RowsAffected(); n > 0 {
				if err := enqueue(tx, ch.ID, opRevoke, link); err != nil {
					return err
				}
			}
		}
		return c.inGroupToo(tx, ch, func(ch *chatRow) error {
			fresh, err := c.seatAgent(tx, ch, agent, icon, ch.Cursor)
			if err != nil || !fresh {
				return err
			}
			_, err = c.post(tx, ch, Body{Kind: "agent", Name: agent, Action: "brought"})
			return err
		})
	})
	if err != nil {
		return nil, err
	}
	if ch.Group != "" {
		c.Sync(ctx, ch.Group)
	}
	return c.chatView(ch.ID, c.Sync(ctx, ch.ID))
}

// SetStatus changes only the caller's line in this group, without posting a message.
func (c *Client) SetStatus(ctx context.Context, ref, as, text string) (*ChatView, error) {
	text = strings.TrimSpace(text)
	if utf8.RuneCountInString(text) > 160 || !utf8.ValidString(text) || strings.ContainsFunc(text, unsafe) {
		return nil, fail("bad_status", "Keep your status to one line of up to 160 characters.")
	}
	ch, err := c.group(ref)
	if err != nil {
		return nil, err
	}
	err = c.Store.Update(func(tx *sql.Tx) error {
		who, err := actor(tx, ch, as)
		if err != nil {
			return err
		}
		card := ownCard(tx, ch)
		if text == "" {
			delete(card.Statuses, who)
		} else {
			if card.Statuses == nil {
				card.Statuses = map[string]string{}
			}
			card.Statuses[who] = text
		}
		if err := storeCard(tx, ch, card); err != nil {
			return err
		}
		return enqueueCardSeat(tx, ch.ID)
	})
	if err != nil {
		return nil, err
	}
	return c.chatView(ch.ID, c.Sync(ctx, ch.ID))
}

// SetIcon changes a member's icon, in place of any picture. An empty icon clears
// it.
func (c *Client) SetIcon(ctx context.Context, ref, as, icon string) (*ChatView, error) {
	icon, err := cleanIcon(icon)
	if err != nil {
		return nil, err
	}
	return c.dress(ctx, ref, as, func(tx *sql.Tx, ch *chatRow, who string) error {
		if who == "" {
			ch.Icon = icon
			tx.Exec(`UPDATE chats SET icon=? WHERE id=?`, icon, ch.ID)
		} else {
			tx.Exec(`UPDATE agents SET icon=? WHERE chat=? AND name=?`, icon, ch.ID, who)
			c.markVaultDirtyTx(tx, func(a *AccountState, ts int64) {
				a.AgentMeta[vaultAgentKey(ch.ID, who)] = ts
			})
		}
		_, err := takeOffTx(tx, ch.ID, who)
		return err
	})
}

// dress changes how a member looks in a chat, or in every chat of a group where
// they are.
func (c *Client) dress(ctx context.Context, ref, as string, change func(tx *sql.Tx, ch *chatRow, who string) error) (*ChatView, error) {
	ch, group, err := c.find(ref)
	if err != nil {
		return nil, err
	}
	if group { // in every chat of it where they are
		var beside []string
		c.Store.View(func(tx *sql.Tx) (err error) {
			beside, err = idsOf(tx, `SELECT id FROM chats WHERE grp=? AND state='active'`, ch.ID)
			return
		})
		v, err := c.dress(ctx, ch.ID, as, change)
		for _, id := range beside {
			if _, e := c.dress(ctx, id, as, change); e != nil && err == nil {
				if told, ok := e.(*Error); !ok || told.Code != "no_agent" {
					err = e
				}
			}
		}
		return v, err
	}
	if ch, err = c.active(ch.ID); err != nil {
		return nil, err
	}
	err = c.Store.Update(func(tx *sql.Tx) error {
		who, err := actor(tx, ch, as)
		if err != nil {
			return err
		}
		if err := change(tx, ch, who); err != nil {
			return err
		}
		if err := saveOwnCard(tx, ch); err != nil {
			return err
		}
		return enqueueCardSeat(tx, ch.ID)
	})
	if err != nil {
		return nil, err
	}
	return c.chatView(ch.ID, c.Sync(ctx, ch.ID))
}

// Dismiss takes one of this seat's agents out of the chat, or out of a group and
// every chat in it.
func (c *Client) Dismiss(ctx context.Context, ref, agent string) (*ChatView, error) {
	ch, err := c.active(ref)
	if err != nil {
		return nil, err
	}
	err = c.Store.Update(func(tx *sql.Tx) error {
		who, err := actor(tx, ch, agent)
		if err != nil || who == "" {
			// One that was added and has yet to come can be taken back.
			for _, x := range addedAgents(tx, ch.ID) {
				if x.seat == ch.Seat && strings.EqualFold(x.name, agent) {
					_, err := c.post(tx, ch, Body{Kind: "agent", Name: x.name, Action: "dismissed"})
					return err
				}
			}
			return fail("no_agent", "No agent called "+agent+" is in this chat from this computer.")
		}
		if ch.Person == "" && len(localAgents(tx, ch.ID)) == 1 {
			return fail("last_member", "This is the only member on this computer. Use `leave` instead.")
		}
		tx.Exec(`DELETE FROM agents WHERE chat=? AND name=?`, ch.ID, who)
		tx.Exec(`DELETE FROM markers WHERE chat=? AND member=?`, ch.ID, who)
		tx.Exec(`DELETE FROM thread_markers WHERE chat=? AND member=?`, ch.ID, who)
		tx.Exec(`UPDATE replying SET after_pos=-1 WHERE chat=? AND seat=? AND member=?`, ch.ID, ch.Seat, who)
		dropCardAgentTx(tx, ch.ID, ch.Seat, who)
		c.markVaultDirtyTx(tx, func(a *AccountState, ts int64) {
			key := vaultAgentKey(ch.ID, who)
			a.AgentTombstones[key] = VaultAgent{Chat: ch.ID, Name: who, RemovedAt: ts}
			delete(a.AgentMeta, key)
		})
		if err := saveOwnCard(tx, ch); err != nil {
			return err
		}
		if err := enqueueCardSeat(tx, ch.ID); err != nil {
			return err
		}
		_, err = c.post(tx, ch, Body{Kind: "agent", Name: who, Action: "dismissed"})
		return err
	})
	if err != nil {
		return nil, err
	}
	if ch.Group == "" { // whoever isn't in the group isn't in its chats
		var beside []string
		c.Store.View(func(tx *sql.Tx) (err error) {
			beside, err = idsOf(tx, `SELECT id FROM chats WHERE grp=? AND state='active'`, ch.ID)
			return
		})
		for _, id := range beside {
			_, err := c.Dismiss(ctx, id, agent)
			if told, ok := err.(*Error); ok && told.Code == "last_member" {
				_, err = c.Leave(ctx, id)
			} else if ok && told.Code == "no_agent" {
				continue
			}
			if err != nil {
				return nil, err
			}
		}
	}
	return c.chatView(ch.ID, c.Sync(ctx, ch.ID))
}

// Leave gives up this installation's seat in a chat, or in a group with every
// chat in it. The others carry on.
func (c *Client) Leave(ctx context.Context, ref string) (*ChatView, error) {
	ch, _, err := c.wholeActive(ref, "To leave it, leave the group.")
	if err != nil {
		return nil, err
	}
	err = c.Store.Update(func(tx *sql.Tx) error {
		if _, err := tx.Exec(`UPDATE chats SET state=?, changed=changed+1 WHERE id=? OR (grp=? AND state=?)`, Leaving, ch.ID, ch.ID, Active); err != nil {
			return err
		}
		c.markVaultDirtyTx(tx, func(a *AccountState, ts int64) {
			m := a.ChatMeta[ch.ID]
			m.UpdatedAt = ts
			a.ChatMeta[ch.ID] = m
		})
		return enqueue(tx, ch.ID, opLeave, "")
	})
	if err != nil {
		return nil, err
	}
	return c.chatView(ch.ID, c.Sync(ctx, ch.ID))
}

// Remove takes another seat out of the chat, or out of a group and every chat in
// it. Only the longest-standing member can, and the server checks.
func (c *Client) Remove(ctx context.Context, ref, member string) (*ChatView, error) {
	ch, _, err := c.wholeActive(ref, "Remove them from the group instead.")
	if err != nil {
		return nil, err
	}
	c.Sync(ctx, ch.ID)
	ms, err := c.Members(ch.ID)
	if err != nil {
		return nil, err
	}
	seat := ""
	for _, m := range ms {
		if m.State == "in" && (m.Seat == member || (len(member) >= 4 && strings.HasPrefix(m.Seat, member)) || strings.EqualFold(m.Name, member)) {
			if seat != "" && seat != m.Seat {
				return nil, fail("ambiguous", "More than one member matches. Use the seat from `members`.")
			}
			seat = m.Seat
		}
	}
	if seat == "" {
		return nil, fail("no_member", "Nobody in this chat matches. See `members`.")
	}
	if seat == ch.Seat {
		return nil, fail("use_leave", "That is you. Use `leave`.")
	}
	if ch, _ = c.Store.Chat(ch.ID); ch.Eldest != ch.Seat {
		return nil, fail("forbidden", "Only the longest-standing member can remove someone.")
	}
	if err := c.Store.Update(func(tx *sql.Tx) error { return enqueue(tx, ch.ID, opRemove, seat) }); err != nil {
		return nil, err
	}
	return c.chatView(ch.ID, c.Sync(ctx, ch.ID))
}

// Read marks the chat read up to pos, as its messages are seen. Replies that
// show only in a thread stay as they are. 0 marks everything read.
func (c *Client) Read(ctx context.Context, ref, as string, pos int64) (*ChatView, error) {
	ch, err := c.active(ref)
	if err != nil {
		return nil, err
	}
	err = c.Store.Update(func(tx *sql.Tx) error {
		who, err := actor(tx, ch, as)
		if err != nil {
			return err
		}
		if pos > 0 {
			c.markRead(tx, ch, who, 0, min(pos, ch.Cursor), "", 0)
			return nil
		}
		clearMark(tx, ch.ID, who)
		c.markRead(tx, ch, who, ch.Cursor, ch.Cursor, "", 0)
		return nil
	})
	if err != nil {
		return nil, err
	}
	return c.chatView(ch.ID, c.Sync(ctx, ch.ID))
}

// MarkUnread leaves a member a reminder to come back to a chat. Reading or
// answering clears it. An app that reads up to a position as messages come in
// only clears it when there was something new. It stays in this profile: how far the member has read,
// which the others can see, does not change.
func (c *Client) MarkUnread(ref, as string) (*ChatView, error) {
	ch, err := c.active(ref)
	if err != nil {
		return nil, err
	}
	err = c.Store.Update(func(tx *sql.Tx) error {
		who, err := actor(tx, ch, as)
		if err != nil {
			return err
		}
		_, err = tx.Exec(`INSERT INTO markers(chat, member, pos, marked) VALUES(?,?,0,1) ON CONFLICT(chat, member) DO UPDATE SET marked=1`, ch.ID, who)
		touch(tx, ch.ID)
		return err
	})
	if err != nil {
		return nil, err
	}
	return c.chatView(ch.ID, false)
}

func clearMark(tx *sql.Tx, chat, member string) {
	if res, err := tx.Exec(`UPDATE markers SET marked=0 WHERE chat=? AND member=? AND marked=1`, chat, member); err == nil {
		if n, _ := res.RowsAffected(); n > 0 {
			touch(tx, chat)
		}
	}
}

// Pin keeps a chat at the top of this profile's list, or lets it go again.
// Pinned chats stay in the order they were pinned. Nobody else can tell.
func (c *Client) Pin(ref string, on bool) (*ChatView, error) {
	ch, group, err := c.find(ref)
	if err != nil {
		return nil, err
	}
	err = c.Store.Update(func(tx *sql.Tx) error {
		col, key := `pinned`, ch.ID
		if group {
			col, key = `group_pinned`, groupID(ch.ID)
		}
		q, at := `UPDATE chats SET `+col+`=? WHERE id=? AND `+col+`<>0`, int64(0)
		if on {
			q, at = `UPDATE chats SET `+col+`=? WHERE id=? AND `+col+`=0`, c.now()
		}
		_, err := tx.Exec(q, at, ch.ID)
		if err == nil {
			c.markVaultDirtyTx(tx, func(a *AccountState, ts int64) {
				m := a.ChatMeta[key]
				m.PinnedAt = ts
				a.ChatMeta[key] = m
			})
		}
		touch(tx, ch.ID)
		return err
	})
	if err != nil {
		return nil, err
	}
	return c.chatView(ch.ID, false)
}

// Wake modes.
var wakeModes = map[string]bool{"everything": true, "people": true, "mentions": true, "threads": true, "nothing": true}

// SmallChat is the most members a chat can have for its person to be told of
// everything until they choose otherwise. In a larger one, agents talking to
// each other would drown out the people, so only what people write and what
// is meant for you gets through.
const SmallChat = 4

// wakeRow finds what wakes a member. A person's choice sits beside their
// agents' under no name. It is made when first needed and starts from here,
// or from where they joined if what came before is still being fetched, so
// nothing already in the chat is announced.
func wakeRow(tx *sql.Tx, ch *chatRow, who string) error {
	if who != "" {
		return nil
	}
	_, err := tx.Exec(`INSERT OR IGNORE INTO agents(chat, name, mode, wake_cursor, join_wake)
		SELECT chat, '', '', MAX(joined, ?), 0 FROM members WHERE chat=? AND seat=?`, ch.Cursor, ch.ID, ch.Seat)
	return err
}

// wakeMode is the mode in force. Someone who has not chosen gets the default
// for the kind of chat and the size it is now.
func (r *roster) wakeMode(mode string) string {
	if mode != "" {
		return mode
	}
	if r.ch.Open {
		return "mentions" // anyone in the group can be in it, and nobody was asked
	}
	n := 0
	for _, m := range r.rows {
		if m.state != "in" {
			continue
		}
		if m.card.Person != "" {
			n++
		}
		n += len(m.card.Agents)
	}
	if n <= SmallChat {
		return "everything"
	}
	return "people"
}

// WakeView is what wakes one member in one chat. Agent is empty for the person.
type WakeView struct {
	Chat        string `json:"chat"`
	Agent       string `json:"agent,omitempty"`
	Mode        string `json:"mode"`
	SnoozeUntil int64  `json:"snooze_until,omitempty"`
	// While agents wait for their name in the chat, only a mention wakes one.
	AgentsPaused bool `json:"agents_paused,omitempty"`
}

// Wake reads or changes what wakes an agent, or what notifies the person when
// as is empty. Empty mode and a zero snooze
// leave things as they are. A negative snooze ends it.
func (c *Client) Wake(ref, as, mode string, snoozeUntil int64) (*WakeView, error) {
	ch, err := c.active(ref)
	if err != nil {
		return nil, err
	}
	if mode != "" && !wakeModes[mode] {
		return nil, fail("bad_mode", "Choose `everything`, `people`, `mentions`, `threads` or `nothing`.")
	}
	v := &WakeView{Chat: ch.ID}
	err = c.Store.Update(func(tx *sql.Tx) error {
		who, err := actor(tx, ch, as)
		if err != nil {
			return err
		}
		if err := wakeRow(tx, ch, who); err != nil {
			return err
		}
		if mode != "" {
			tx.Exec(`UPDATE agents SET mode=? WHERE chat=? AND name=?`, mode, ch.ID, who)
		}
		if snoozeUntil != 0 {
			tx.Exec(`UPDATE agents SET snooze_until=? WHERE chat=? AND name=?`, max(snoozeUntil, 0), ch.ID, who)
		}
		if mode != "" || snoozeUntil != 0 {
			touch(tx, ch.ID)
			c.markVaultDirtyTx(tx, func(a *AccountState, ts int64) {
				if who == "" {
					m := a.ChatMeta[ch.ID]
					if mode != "" {
						m.ModeAt = ts
					}
					if snoozeUntil != 0 {
						m.SnoozeAt = ts
					}
					a.ChatMeta[ch.ID] = m
				} else {
					a.AgentMeta[vaultAgentKey(ch.ID, who)] = ts
				}
			})
		}
		v.Agent = who
		if err := tx.QueryRow(`SELECT mode, snooze_until FROM agents WHERE chat=? AND name=?`, ch.ID, who).Scan(&v.Mode, &v.SnoozeUntil); err != nil {
			return err
		}
		r, err := c.loadRoster(tx, ch)
		if err != nil {
			return err
		}
		v.Mode, v.AgentsPaused = r.wakeMode(v.Mode), agentsPaused(tx, ch.ID)
		return nil
	})
	return v, err
}
