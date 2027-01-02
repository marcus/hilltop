package client

import (
	"cmp"
	"context"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"regexp"
	"sort"
	"strings"
	"time"
	"unicode"
	"unicode/utf8"

	"github.com/marcus/hilltop/internal/meet/proto"
)

// These are the shapes every front end reads. docs/guides/active/meeting-cli.md
// lists them.

type ChatView struct {
	ID             string   `json:"id"`
	Title          string   `json:"title"`
	AutomaticTitle bool     `json:"automatic_title,omitempty"`
	Server         string   `json:"server"`
	State          string   `json:"state"`
	Note           string   `json:"note,omitempty"`           // why the chat is not active
	Me             string   `json:"me,omitempty"`             // this installation's person
	Agents         []string `json:"agents"`                   // this installation's agents
	Members        []Member `json:"members"`                  // everyone still in the chat
	Last           *Message `json:"last,omitempty"`           // the newest message, for a preview
	Unread         int      `json:"unread"`                   // for the person, or the only agent: in the chat and in threads they have a part in
	UnreadThreads  int      `json:"unread_threads,omitempty"` // how many threads some of those are in
	MarkedUnread   bool     `json:"marked_unread,omitempty"`
	PinnedAt       int64    `json:"pinned_at,omitempty"`
	Pending        int      `json:"pending"` // messages waiting to be sent
	Head           int64    `json:"head"`
	LastAt         int64    `json:"last_at,omitempty"`
	Since          int64    `json:"since"`             // when this installation came to be in it
	Changed        int64    `json:"changed"`           // goes up whenever the chat changes, so an older summary can be told from a newer one
	Offline        bool     `json:"offline,omitempty"` // the server could not be reached just now
	AgentsPaused   bool     `json:"agents_paused,omitempty"`
	OnOtherDevice  bool     `json:"on_other_device,omitempty"` // opened there with a device link
	// For a chat in a group: which one, whether anyone in it can enter, and
	// whether it is just the two of you.
	Group      string `json:"group,omitempty"`
	GroupTitle string `json:"group_title,omitempty"`
	Listed     bool   `json:"listed,omitempty"`
	Direct     bool   `json:"direct,omitempty"`
	// Icon is on the first chat of a group, and on a chat by itself, once someone
	// has chosen one in place of its letters.
	Icon *IconView `json:"icon,omitempty"`
	// Art lists the pictures available throughout this group.
	Art []Artwork `json:"art,omitempty"`
	// Asks is the newest question that waits for this person's answer.
	Asks *Asks `json:"asks,omitempty"`
	// Hello is an editable greeting beside the arrival of this person's agent.
	Hello *Hello `json:"hello,omitempty"`
}

type Member struct {
	Seat  string `json:"seat"`
	Agent string `json:"agent,omitempty"`
	Name  string `json:"name"`
	Label string `json:"label"` // "Scout (Sam's agent)"
	Icon  string `json:"icon,omitempty"`
	// Picture is where the one they have in place of the icon is on this
	// computer. It is empty while that is on its way.
	Picture    *string `json:"picture,omitempty"`
	Kind       string  `json:"kind"` // person or agent
	Owner      string  `json:"owner,omitempty"`
	Mine       bool    `json:"mine,omitempty"` // on this installation
	State      string  `json:"state"`          // in, left, removed or lost
	InvitedBy  string  `json:"invited_by,omitempty"`
	JoinedAt   int64   `json:"joined_at,omitempty"`
	Status     string  `json:"status,omitempty"`
	ReadTo     int64   `json:"read_to"`              // in the chat
	CanRemove  bool    `json:"can_remove,omitempty"` // this installation may remove them
	DeviceID   string  `json:"device_id,omitempty"`  // which device runs this agent (when signed in)
	DeviceName string  `json:"device_name,omitempty"`
	// Waiting is an agent that was added and whose computer hasn't answered.
	// Listening says whether anything on this computer listens for one that is
	// here, and is left out when nobody can know.
	Waiting   bool  `json:"waiting,omitempty"`
	Listening *bool `json:"listening,omitempty"`
	YourAgent bool  `json:"your_agent,omitempty"` // also when it joined from a computer of its own
	// Contact is the same for one person in every group they are in.
	Contact string `json:"contact,omitempty"`
	// Replying is where they have said a reply is coming, while it still is.
	Replying []Replying `json:"replying,omitempty"`
	marks    marks
}

type Author struct {
	Seat  string `json:"seat"`
	Agent string `json:"agent,omitempty"`
	Name  string `json:"name"`
	Label string `json:"label"`
	Icon  string `json:"icon,omitempty"`
	// Picture is where the one they have in place of the icon is. Only a
	// notification says so. Anywhere else the members of the chat do.
	Picture string `json:"picture,omitempty"`
	Mine    bool   `json:"mine,omitempty"`
}

type Reply struct {
	ID      string `json:"id"`
	From    string `json:"from,omitempty"`
	Seat    string `json:"seat,omitempty"`
	Agent   string `json:"agent,omitempty"`
	Excerpt string `json:"excerpt,omitempty"` // empty when this installation cannot see the original
}

type Message struct {
	ID       string   `json:"id"`
	Chat     string   `json:"chat"`
	Pos      int64    `json:"pos,omitempty"`
	At       int64    `json:"at"`
	Kind     string   `json:"kind"` // message, joined, left, removed, title, agent, pause, unknown, unverified
	From     *Author  `json:"from,omitempty"`
	Text     string   `json:"text"`
	Edited   bool     `json:"edited,omitempty"`  // Text is not what it said at first
	Deleted  bool     `json:"deleted,omitempty"` // by whoever wrote it. It only shows where it has replies
	Mentions []Author `json:"mentions,omitempty"`
	Everyone bool     `json:"everyone,omitempty"` // it has @everyone in it
	Opened   *Opened  `json:"opened,omitempty"`   // the chat this says was started
	ReplyTo  *Reply   `json:"reply_to,omitempty"`
	// Thread is the ID of the thread's first message, which is this one's own
	// until someone answers it. InChat is false for a reply that shows only in
	// its thread. Replies sums up the thread under its first message.
	Thread     string   `json:"thread,omitempty"`
	InChat     bool     `json:"in_chat"`
	Replies    *Replies `json:"replies,omitempty"`
	opens      bool
	Pending    bool     `json:"pending,omitempty"`
	Failed     string   `json:"failed,omitempty"`
	SeenBy     []string `json:"seen_by,omitempty"`
	SeenByRefs []Ref    `json:"seen_by_refs,omitempty"`
	// Reactions are the emoji on it, the first put there first. ReactionsPending
	// is true while a change made here has still to be sent.
	Reactions        []Reaction `json:"reactions,omitempty"`
	ReactionsPending bool       `json:"reactions_pending,omitempty"`
	// Files it carries. Summary says so in words, such as "3 pictures", and
	// Fetch is the command that brings them here, while any is still missing.
	Files   []File `json:"files,omitempty"`
	Summary string `json:"summary,omitempty"`
	Fetch   string `json:"fetch,omitempty"`
	// Preview is what a link in Text leads to, by the word of whoever sent it.
	Preview *LinkPreview `json:"preview,omitempty"`
	// Question is the card to show in place of Text, which says the same in words.
	// Files that are on the card have Placed.
	Question *Question `json:"question,omitempty"`
	// Announcement is another card in place of Text.
	Announcement *Announcement `json:"announcement,omitempty"`
	// Invitation is a third: whoever sent it asks this person into a group.
	Invitation *GroupInvitation `json:"invitation,omitempty"`
}

// Opened is an open chat of the group that someone started.
type Opened struct {
	Chat  string `json:"chat"`
	Title string `json:"title"`
}

type LinkView struct {
	ID       string `json:"id"`
	URL      string `json:"url,omitempty"` // only for links made here that are still open
	History  string `json:"history"`
	State    string `json:"state"`
	Expires  int64  `json:"expires,omitempty"`
	MadeBy   string `json:"made_by,omitempty"`
	Mine     bool   `json:"mine,omitempty"`
	UsedBy   string `json:"used_by,omitempty"`
	Pending  bool   `json:"pending,omitempty"` // not yet on the server, so it will not work yet
	ForAgent string `json:"for_agent,omitempty"`
	// ForUsername is who it was sent to, for one that invited them by username.
	ForUsername string `json:"for_username,omitempty"`
	// ForPerson is who it was sent to in a message, until they are here.
	ForPerson *KnownPerson `json:"for_person,omitempty"`
}

// For is who it was sent to, or empty.
func (l LinkView) For() string {
	if l.ForPerson != nil {
		return l.ForPerson.Name
	}
	return l.ForUsername
}

type roster struct {
	c            *Client
	ch           *chatRow
	cards        map[string]Card
	rows         []memberRow
	agentJoined  map[Ref]int64
	agentDevices map[string][2]string // lower agent name -> [device_id, device_name]
	device       string               // this one, when signed in
	waiting      map[Ref]string       // agents whose computers have yet to answer, and where, if it is known
	replying     map[Ref][]Replying
	group        bool // whether other chats stand beside this one
	artNames     map[string]string
	contacts     map[string][]byte
	worn         []worn // the pictures at this seat, also those others can't see yet
	asking       string // the member of this seat who looks, empty for the person
	err          error  // why the reactions to a message could not be read
}

type memberRow struct {
	seat, invitedBy, state string
	yourAgent              bool
	joinedAt               int64
	card                   Card
	marks                  map[string]marks
}

func (c *Client) loadRoster(tx *sql.Tx, ch *chatRow) (*roster, error) {
	r := &roster{c: c, ch: ch, cards: map[string]Card{}, agentDevices: map[string][2]string{}, waiting: map[Ref]string{}}
	if acc, _ := loadAccountTx(tx); acc != nil {
		r.device = acc.DeviceID
	}
	r.asking, _ = actor(tx, ch, "") // unless someone else is named
	r.group = ch.Group != "" || hasOthers(tx, ch.ID)
	var err error
	if r.worn, err = wornTx(tx, ch.ID); err != nil {
		return nil, err
	}
	if arows, err := tx.Query(`SELECT name, device_id, device_name FROM agents WHERE chat=? AND name<>''`, ch.ID); err == nil {
		for arows.Next() {
			var name, devID, devName string
			arows.Scan(&name, &devID, &devName)
			r.agentDevices[strings.ToLower(name)] = [2]string{devID, devName}
		}
		arows.Close()
	}
	// Someone who was put in a chat of a group is known by their card in the
	// group until their app has been here.
	rows, err := tx.Query(`SELECT seat, CASE WHEN card='' THEN COALESCE((SELECT g.card FROM members g WHERE g.chat=?2 AND g.seat=members.seat), '') ELSE card END, card='', marker, invited_by, state,
		COALESCE(NULLIF(joined_at,0),(SELECT at FROM entries WHERE chat=?1 AND pos=members.joined AND seat=members.seat AND kind='joined'),0)
		FROM members WHERE chat=?1 ORDER BY joined, rowid`, ch.ID, ch.Group)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var m memberRow
		var card, marker string
		var borrowed bool
		if err := rows.Scan(&m.seat, &card, &borrowed, &marker, &m.invitedBy, &m.state, &m.joinedAt); err != nil {
			return nil, err
		}
		if json.Unmarshal([]byte(card), &m.card); borrowed && m.card.Person != "" {
			m.card.Agents = nil // they are in the group, and not here
		} else if borrowed {
			for _, a := range m.card.Agents {
				r.waiting[Ref{Seat: m.seat, Agent: a}] = ""
			}
		}
		m.marks = openedMarks([]byte(marker))
		r.cards[m.seat] = m.card
		r.rows = append(r.rows, m)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	rows.Close()
	r.expect(tx)
	if ch.State == Active { // nothing more is heard from a chat that is over here
		if r.replying, err = c.coming(tx, ch.ID); err != nil {
			return nil, err
		}
	}
	invitedBy, whose := map[string]string{}, r.cards
	r.contacts = map[string][]byte{}
	for i, m := range r.rows {
		if invitedBy[m.seat] = m.invitedBy; m.invitedBy == m.seat {
			r.rows[i].invitedBy = "" // started this chat of the group, or entered it
		}
	}
	if ch.Group != "" { // an agent's person may not be in this chat
		if invitedBy, whose, err = invitations(tx, ch.Group); err != nil {
			return nil, err
		}
	}
	for seat, card := range whose {
		r.contacts[seat] = card.Contact
	}
	for i := range r.rows {
		m := &r.rows[i]
		m.card.Statuses = whose[m.seat].Statuses
		if m.seat == ch.Seat {
			m.marks = ownMarks(tx, ch.ID)
		}
		if m.card.Person != "" {
			continue
		}
		// An agent on its own computer belongs to whoever invited it, by the
		// name they go by now. Its card has the one they had then.
		for by, n := invitedBy[m.seat], 0; by != "" && n < len(invitedBy); by, n = invitedBy[by], n+1 {
			if name := whose[by].Person; name != "" {
				m.card.Owner = name
				m.yourAgent = by == ch.Seat
				break
			}
		}
		r.cards[m.seat] = m.card
	}
	return r, nil
}

func agentLabel(card Card, agent string) string {
	owner := card.Person
	if owner == "" {
		owner = card.Owner
	}
	if owner == "" {
		return agent
	}
	return agent + " (" + owner + "'s agent)"
}

// picture is where a member's picture is on this computer. Someone who has left
// has none, as the server let go of it.
func (r *roster) picture(m memberRow, agent string) *string {
	p := m.card.Pictures[agent]
	if m.seat == r.ch.Seat {
		p = wornBy(r.worn, agent).now()
	}
	if p == nil || m.state != "in" {
		return nil
	}
	at := r.c.shownPicture(p)
	return &at
}

// pictureOf is the same for whoever is at a seat, or empty.
func (r *roster) pictureOf(seat, agent string) string {
	for _, m := range r.rows {
		if m.seat == seat {
			if at := r.picture(m, agent); at != nil {
				return *at
			}
		}
	}
	return ""
}

func (r *roster) author(seat, agent string) *Author {
	card, known := r.cards[seat]
	a := &Author{Seat: seat, Agent: agent, Icon: card.Icons[agent], Mine: seat == r.ch.Seat}
	switch {
	case agent != "":
		a.Name, a.Label = agent, agentLabel(card, agent)
	case known && card.Person != "":
		a.Name, a.Label = card.Person, card.Person
	default:
		a.Name, a.Label = "Former member", "Former member"
	}
	return a
}

// seatLabel names whoever sits at a seat, for "Lee joined".
func (r *roster) seatLabel(seat string) string {
	card := r.cards[seat]
	if card.Person != "" {
		return card.Person
	}
	var names []string
	for _, a := range card.Agents {
		names = append(names, agentLabel(card, a))
	}
	if len(names) == 0 {
		return "Someone"
	}
	return strings.Join(names, " and ")
}

// displayTitle belongs to this installation. Only an explicit title travels
// in invitations or identifies a chat in commands. Names can change at any time.
func (r *roster) displayTitle() string {
	if r.group && r.ch.Group == "" {
		return general
	}
	return r.ownTitle()
}

// general is what the first chat of a group goes by, whose title is the group's.
const general = "General"

// groupTitle is what the group is called, or empty for a chat on its own.
func (r *roster) groupTitle(tx *sql.Tx) string {
	if !r.group {
		return ""
	}
	if r.ch.Group == "" {
		return r.ownTitle()
	}
	return r.c.groupTitle(tx, r.ch.Group)
}

func (r *roster) ownTitle() string {
	if r.ch.Title != "" {
		return r.ch.Title
	}
	var names []string
	for _, m := range r.rows {
		if m.state != "in" {
			continue
		}
		if m.seat != r.ch.Seat && m.card.Person != "" {
			names = append(names, m.card.Person)
		}
		if m.seat != r.ch.Seat || m.card.Person != "" {
			names = append(names, m.card.Agents...)
		}
	}
	switch len(names) {
	case 0:
		if r.ch.State == Active {
			return "New chat"
		}
		return "Chat"
	case 1:
		return names[0]
	case 2:
		return names[0] + " and " + names[1]
	default:
		return strings.Join(names, ", ")
	}
}

// direct says whether this is just two people talking, whatever agents are there.
func (r *roster) direct() bool {
	n := 0
	for _, m := range r.rows {
		if m.state == "in" && m.card.Person != "" {
			n++
		}
	}
	return r.ch.Group != "" && !r.ch.Open && r.ch.Title == "" && n == 2
}

func (r *roster) members() []Member {
	var out []Member
	can := r.ch.Eldest == r.ch.Seat && r.ch.State == Active
	for _, m := range r.rows {
		by := ""
		if m.invitedBy != "" {
			by = r.seatLabel(m.invitedBy)
		}
		mine := m.seat == r.ch.Seat
		if m.card.Person != "" {
			out = append(out, Member{Seat: m.seat, Name: m.card.Person, Label: m.card.Person, Icon: m.card.Icons[""], Picture: r.picture(m, ""), Kind: "person", Mine: mine, State: m.state,
				Status: m.card.Statuses[""], JoinedAt: m.joinedAt, Contact: hex.EncodeToString(r.contacts[m.seat]), InvitedBy: by, ReadTo: m.marks[""].chat(), marks: m.marks[""], CanRemove: can && !mine && m.state == "in"})
		}
		owner := m.card.Person
		if owner == "" {
			owner = m.card.Owner
		}
		for _, a := range m.card.Agents {
			mem := Member{Seat: m.seat, Agent: a, Name: a, Label: agentLabel(m.card, a), Icon: m.card.Icons[a], Picture: r.picture(m, a), Kind: "agent", Owner: owner, Mine: mine,
				State: m.state, InvitedBy: by, ReadTo: m.marks[a].chat(), marks: m.marks[a], CanRemove: can && !mine && m.state == "in"}
			mem.YourAgent = r.ch.Person != "" && (mine || m.yourAgent)
			mem.Status = m.card.Statuses[a]
			// A local agent can have arrived long after its person.
			mem.JoinedAt = r.agentJoined[Ref{m.seat, a}]
			if mem.JoinedAt == 0 && m.card.Person == "" && len(m.card.Agents) == 1 {
				mem.JoinedAt = m.joinedAt
			}
			device, waiting := r.waiting[Ref{Seat: m.seat, Agent: a}]
			if mem.Waiting = waiting && m.state == "in"; mine {
				dev, here := r.agentDevices[strings.ToLower(a)]
				if mem.DeviceID, mem.DeviceName = dev[0], cmp.Or(dev[1], device); here && !mem.Waiting && (dev[0] == "" || dev[0] == r.device) {
					mem.Listening = r.c.heard(a)
				}
			}
			out = append(out, mem)
		}
	}
	for i := range out {
		if m := &out[i]; m.State == "in" {
			m.Replying = r.replying[Ref{Seat: m.Seat, Agent: m.Agent}]
		}
	}
	return out
}

// Members lists who is in a chat, people and agents alike.
func (c *Client) Members(ref string) (out []Member, err error) {
	ch, err := c.Find(ref)
	if err != nil {
		return nil, err
	}
	err = c.Store.View(func(tx *sql.Tx) error {
		r, err := c.loadRoster(tx, ch)
		if err == nil {
			out = r.members()
		}
		return err
	})
	if out == nil {
		out = []Member{}
	}
	return
}

// shown is a message's text. If it carries something this version cannot
// read, it says so instead of leaving it out.
func (b Body) shown() string {
	if _, more := b.files(); !more {
		return b.Text
	}
	return strings.TrimSpace(b.Text + "\n\n[File attached. Update Hilltop to open it.]")
}

// carry adds a message's files to what is shown of it.
func (r *roster) carry(m *Message, b Body) {
	files, _ := b.files()
	for _, a := range files {
		f := r.c.fileView(r.ch.ID, a, m.At, m.Pos > 0)
		if f.Path == "" && !f.Gone {
			m.Fetch = "fetch " + r.ch.ID + " " + m.ID
		}
		m.Files = append(m.Files, f)
	}
	m.Summary = summary(m.Files)
}

// quoted is what a reply shows of the message it answers.
func (b Body) quoted() string {
	if q := b.question(); q != nil {
		return excerpt(q.Title)
	}
	if n := b.news(); n != nil {
		return excerpt(n.Title)
	}
	if s := b.shown(); s != "" {
		return excerpt(s)
	}
	var fs []File
	files, _ := b.files()
	for _, a := range files {
		fs = append(fs, File{Name: a.Name, Picture: a.isPicture()})
	}
	return summary(fs)
}

// forEveryone says whether a message calls everyone. That notifies each person
// in the chat, unless they chose nothing, and is no agent's name.
func forEveryone(text string) bool {
	lower := strings.ToLower(withoutCode(text))
	for i := range lower {
		if lower[i] == '@' && !wordEnds(lower[:i]) && isEveryone(lower[i+1:]) {
			return true
		}
	}
	return false
}

func isEveryone(rest string) bool {
	after, is := strings.CutPrefix(rest, "everyone")
	next, _ := utf8.DecodeRuneInString(after)
	return is && !unicode.IsLetter(next) && !unicode.IsDigit(next)
}

// wordEnds is for what comes before an @, which then is part of an address.
func wordEnds(before string) bool {
	last, _ := utf8.DecodeLastRuneInString(before)
	return unicode.IsLetter(last) || unicode.IsDigit(last)
}

// mentions finds @Name in text for the members of a chat. The longest name
// wins, and a name shared by two members mentions both. An address such as
// sam@example.org has none, and neither has code. unknown reports an
// @word that matched nobody this installation knows of, who may be someone
// that joined since it last heard from the server.
func (c *Client) mentions(tx *sql.Tx, ch *chatRow, text string) (out []Ref, unknown bool) {
	r, err := c.loadRoster(tx, ch)
	if err != nil {
		return nil, false
	}
	return mentionsIn(r.members(), text)
}

func mentionsIn(ms []Member, text string) (out []Ref, unknown bool) {
	sort.SliceStable(ms, func(i, j int) bool { return len(ms[i].Name) > len(ms[j].Name) })
	lower := strings.ToLower(withoutCode(text))
	seen := map[Ref]bool{}
	for i := 0; i < len(lower); i++ {
		if lower[i] != '@' || wordEnds(lower[:i]) {
			continue
		}
		rest, matched := lower[i+1:], 0
		for _, m := range ms {
			name := strings.ToLower(m.Name)
			if m.State != "in" || len(name) < matched || !strings.HasPrefix(rest, name) {
				continue
			}
			if tail := []rune(rest[len(name):]); len(tail) > 0 && (unicode.IsLetter(tail[0]) || unicode.IsDigit(tail[0])) {
				continue
			}
			matched = len(name)
			if ref := (Ref{Seat: m.Seat, Agent: m.Agent}); !seen[ref] {
				seen[ref] = true
				out = append(out, ref)
			}
		}
		if next := []rune(rest); matched == 0 && len(next) > 0 && (unicode.IsLetter(next[0]) || unicode.IsDigit(next[0])) && !isEveryone(rest) {
			unknown = true
		}
	}
	return
}

// ownLine begins a heading or an item of a list. Inline code ends with it.
var ownLine = regexp.MustCompile(`^(#{1,6} | *([-*]|\d+[.)]) )`)

// withoutCode is a message without what the apps show as code.
func withoutCode(text string) string {
	if !strings.Contains(text, "`") {
		return text
	}
	var out, part strings.Builder // part is what one paragraph, quote or item has so far
	flush := func() {
		s := part.String()
		part.Reset()
		for i := 0; i < len(s); {
			n, end := ticks(s[i:]), i+1
			if n > 0 { // as many close it, or they are only marks
				for end = i + n; end < len(s) && ticks(s[end:]) != n; {
					end += max(ticks(s[end:]), 1)
				}
				if end < len(s) {
					out.WriteByte(' ')
					i = end + n
					continue
				}
				end = i + n
			} else if s[i] == '\\' && i+1 < len(s) {
				end++
			}
			out.WriteString(s[i:end])
			i = end
		}
	}
	fence, quote := 0, false
	for _, line := range strings.SplitAfter(text, "\n") {
		n, bare := ticks(line), strings.TrimSpace(line)
		if fence > 0 {
			if ticks(bare) >= fence && ticks(bare) == len(bare) {
				fence = 0
			}
			continue
		}
		own, said := ownLine.MatchString(line), strings.HasPrefix(line, ">")
		if own || said != quote || bare == "" {
			flush()
		}
		quote = said
		if n >= 3 && !strings.Contains(line[n:], "`") {
			flush()
			fence = n
			continue
		}
		if part.WriteString(line); own {
			flush()
		}
	}
	flush()
	return out.String()
}

func ticks(s string) int { return len(s) - len(strings.TrimLeft(s, "`")) }

type entryRow struct {
	id, kind, seat, agent, by, body, edit, failed, thread string
	pos                                                   sql.NullInt64
	wasPos, at                                            int64
	opens, inChat                                         bool
}

const entryCols = `id, kind, seat, agent, by, body, COALESCE(` + editSQL + `, ''), failed, thread, pos, was_pos, at, ` + opensSQL + `, ` + inChatSQL

func scanEntry(row interface{ Scan(...any) error }, more ...any) (e entryRow, err error) {
	err = row.Scan(append([]any{&e.id, &e.kind, &e.seat, &e.agent, &e.by, &e.body, &e.edit, &e.failed, &e.thread, &e.pos, &e.wasPos, &e.at, &e.opens, &e.inChat}, more...)...)
	return
}

func excerpt(s string) string {
	s = strings.Join(strings.Fields(s), " ")
	if r := []rune(s); len(r) > 140 {
		return string(r[:140]) + "…"
	}
	return s
}

// InThread is true for a reply, also where it shows in the chat.
func (m Message) InThread() bool { return m.Thread != "" && m.Thread != m.ID }

func (r *roster) message(tx *sql.Tx, e entryRow) Message {
	m := Message{ID: e.id, Chat: r.ch.ID, Pos: max(e.pos.Int64, 0), At: e.at, Kind: e.kind, InChat: e.inChat, Edited: e.edit != "", opens: e.opens, Pending: !e.pos.Valid, Failed: e.failed}
	b, who := e.said(), r.seatLabel(e.seat)
	switch e.kind {
	case deletedKind:
		m.Kind, m.From, m.Deleted, m.Thread = "message", r.author(e.seat, e.agent), true, b.Thread
	case "message":
		m.From, m.Text, m.Thread, m.Everyone = r.author(e.seat, e.agent), b.shown(), b.Thread, b.Everyone
		r.carry(&m, b)
		m.Preview = b.card().view()
		r.question(tx, &m, e, b)
		if n := b.news(); n != nil && m.Question == nil {
			if m.Invitation = r.invitation(tx, n); m.Invitation == nil {
				n.announce(&m, b)
			}
		}
		if r.asking != "" {
			m.Preview.brief()
		}
		r.react(tx, &m)
		for _, x := range b.Mentions {
			m.Mentions = append(m.Mentions, *r.author(x.Seat, x.Agent))
		}
		if b.ReplyTo != "" {
			m.ReplyTo = &Reply{ID: b.ReplyTo}
			if to, err := scanEntry(tx.QueryRow(`SELECT `+entryCols+` FROM entries WHERE chat=? AND id=?`, r.ch.ID, b.ReplyTo)); err == nil {
				m.ReplyTo.From, m.ReplyTo.Seat, m.ReplyTo.Agent, m.ReplyTo.Excerpt = r.author(to.seat, to.agent).Label, to.seat, to.agent, to.said().quoted()
				if to.kind == deletedKind {
					m.ReplyTo.Excerpt = "Message deleted"
				}
			}
		}
		if e.pos.Valid && e.pos.Int64 > 0 {
			// A reply may show in the chat here only because what it answers does not.
			e.inChat = b.AlsoToChat || !m.InThread()
			for _, x := range r.members() {
				if x.State == "in" && x.marks.has(e) && !(x.Seat == e.seat && x.Agent == e.agent) {
					m.SeenBy = append(m.SeenBy, x.Label)
					m.SeenByRefs = append(m.SeenByRefs, Ref{Seat: x.Seat, Agent: x.Agent})
				}
			}
		}
	case proto.Joined:
		m.Text = who + " joined"
		if r.ch.Group != "" && e.id != r.ch.ID && e.by != e.seat {
			m.Kind, m.Text = "added", r.seatLabel(e.by)+" added "+who
		} else if r.ch.Group != "" {
			if e.id == r.ch.ID {
				m.Text = who + " started the chat"
			}
		} else if e.by != "" {
			m.Text += ", invited by " + r.seatLabel(e.by)
		} else {
			m.Text = who + " started the chat"
		}
	case proto.Left:
		m.Text = who + " left"
	case proto.Removed:
		m.Text = who + " was removed by " + r.seatLabel(e.by)
	case "title":
		what := "chat"
		if r.group && r.ch.Group == "" {
			what = "group"
		}
		m.From, m.Text = r.author(e.seat, e.agent), r.author(e.seat, e.agent).Label+" renamed the "+what+" to "+b.Title
	case "opened":
		m.From, m.Opened = r.author(e.seat, e.agent), &Opened{Chat: b.Chat, Title: b.Title}
		m.Text = m.From.Label + " started " + b.Title
	case "agent":
		m.From = r.author(e.seat, "")
		label := agentLabel(r.cards[e.seat], b.Name)
		if b.Action == "added" {
			m.Kind, m.Text = "added", who+" added "+agentLabel(r.cards[b.Seat], b.Name)
		} else if b.Action == "dismissed" {
			m.Text = label + " left"
		} else {
			m.Text = label + " joined"
		}
	case "pause":
		did := " let agents answer without their name"
		if b.Action == paused {
			did = " asked agents to wait for their name"
		}
		m.From = r.author(e.seat, e.agent)
		m.Text = m.From.Label + did
	case "unknown":
		m.Text = "Update Hilltop to see this"
	default:
		m.Kind, m.Text = "unverified", "Something here could not be verified and is not shown"
	}
	return m
}

func (c *Client) query(ch *chatRow, where string, args ...any) ([]Message, error) {
	return c.queryAs(ch, "", where, args...)
}

// queryAs is query as one member of this seat sees it.
func (c *Client) queryAs(ch *chatRow, as, where string, args ...any) (out []Message, err error) {
	out = []Message{}
	err = c.Store.View(func(tx *sql.Tx) error {
		r, err := c.loadRoster(tx, ch)
		if err != nil {
			return err
		}
		if as != "" {
			if who, err := actor(tx, ch, as); err == nil {
				r.asking = who
			}
		}
		rows, err := tx.Query(`SELECT `+entryCols+` FROM entries WHERE chat=? `+where, append([]any{ch.ID}, args...)...)
		if err != nil {
			return err
		}
		var es []entryRow
		for rows.Next() {
			e, err := scanEntry(rows)
			if err != nil {
				rows.Close()
				return err
			}
			es = append(es, e)
		}
		rows.Close()
		for _, e := range es {
			out = append(out, r.message(tx, e))
		}
		if r.err != nil {
			return r.err
		}
		return rows.Err()
	})
	return
}

func (c *Client) message(chat, id string) (*Message, error) { return c.messageAs(chat, "", id) }

func (c *Client) messageAs(chat, as, id string) (*Message, error) {
	ch, err := c.Store.Chat(chat)
	if err != nil {
		return nil, err
	}
	ms, err := c.queryAs(ch, as, `AND id=?`, id)
	if err != nil {
		return nil, err
	}
	if len(ms) == 0 {
		return nil, fail("no_message", "No message here has that ID.")
	}
	return &ms[0], nil
}

// CatchUp is everything a member has not yet read, oldest first.
type CatchUp struct {
	Chat     string    `json:"chat"`
	Title    string    `json:"title"`
	Group    string    `json:"group_title,omitempty"`
	As       string    `json:"as"`
	Messages []Message `json:"messages"`
	More     bool      `json:"more"` // there is more unread: run it again
	ReadTo   int64     `json:"read_to"`
	Offline  bool      `json:"offline,omitempty"`
	// While agents wait for their name in the chat, only a mention wakes one.
	AgentsPaused bool `json:"agents_paused,omitempty"`
}

// CatchUp returns what is unread and, unless peek, moves the marker past it.
func (c *Client) CatchUp(ctx context.Context, ref, as string, peek bool, limit int) (*CatchUp, error) {
	ch, err := c.Find(ref)
	if err != nil {
		return nil, err
	}
	offline := c.Sync(ctx, ch.ID)
	if ch, err = c.Store.Chat(ch.ID); err != nil {
		return nil, err
	}
	if limit <= 0 || limit > 1000 {
		limit = 200
	}
	var who, title, group string
	var reader reader
	var readTo int64
	var pausedNow bool
	if err := c.Store.View(func(tx *sql.Tx) error {
		r, err := c.loadRoster(tx, ch)
		if err != nil {
			return err
		}
		title, group, pausedNow = r.displayTitle(), r.groupTitle(tx), agentsPaused(tx, ch.ID)
		who, err = actor(tx, ch, as)
		reader, readTo = readerOf(tx, r, who), ownMarks(tx, ch.ID)[who].chat()
		return err
	}); err != nil {
		return nil, err
	}
	// What the member wrote themselves is not news to them.
	ms, err := c.queryAs(ch, who, unreadSQL+`AND NOT (seat=@seat AND agent=@who AND kind='message') ORDER BY pos LIMIT @limit`, reader.with(sql.Named("limit", limit+1))...)
	if err != nil {
		return nil, err
	}
	out := &CatchUp{Chat: ch.ID, Title: title, Group: group, As: who, Offline: offline, ReadTo: readTo, AgentsPaused: pausedNow}
	if out.As == "" {
		out.As = ch.Person
	}
	if len(ms) > limit {
		ms, out.More = ms[:limit], true
	}
	out.Messages = ms
	if !peek && ch.State == Active {
		to := ch.Cursor
		if out.More {
			to = ms[len(ms)-1].Pos
		}
		c.Store.Update(func(tx *sql.Tx) error { clearMark(tx, ch.ID, who); c.markRead(tx, ch, who, to, to, "", 0); return nil })
		out.ReadTo = max(to, readTo)
		c.Sync(ctx, ch.ID)
	}
	return out, nil
}

func (c *Client) chatView(id string, offline bool) (*ChatView, error) {
	ch, err := c.Store.Chat(id)
	if err != nil {
		return nil, err
	}
	v := &ChatView{ID: ch.ID, AutomaticTitle: ch.Title == "", Server: ch.Server, State: ch.State, Note: stateText(ch.State), Me: ch.Person, Head: ch.Cursor, Changed: ch.Changed, Since: ch.Created, Offline: offline, Agents: []string{}, Members: []Member{}}
	if v.State == Leaving {
		v.State = LeftIt
	}
	err = c.Store.View(func(tx *sql.Tx) error {
		if a := localAgents(tx, ch.ID); a != nil {
			v.Agents = a
		}
		r, err := c.loadRoster(tx, ch)
		if err != nil {
			return err
		}
		if v.Art, err = c.artwork(tx, ch.first()); err != nil {
			return err
		}
		v.Title, v.AgentsPaused = r.displayTitle(), agentsPaused(tx, ch.ID)
		if r.group {
			v.Group, v.GroupTitle, v.Listed, v.Direct = groupID(ch.first()), r.groupTitle(tx), ch.Open || ch.Group == "", r.direct()
			v.AutomaticTitle = v.AutomaticTitle && ch.Group != ""
		}
		if ch.Group == "" {
			v.Icon = c.iconView(tx, ch.ID)
		}
		for _, m := range r.members() {
			if m.State == "in" {
				v.Members = append(v.Members, m)
			}
		}
		who := ""
		if ch.Person == "" && len(v.Agents) == 1 {
			who = v.Agents[0]
		}
		reader := readerOf(tx, r, who)
		// The newest thing said to them, and when anything last happened.
		newest := func(where string) (entryRow, bool) {
			for _, order := range []string{`AND pos IS NULL ORDER BY at DESC LIMIT 1`, `AND pos IS NOT NULL ORDER BY pos DESC LIMIT 1`} {
				if e, err := scanEntry(tx.QueryRow(`SELECT `+entryCols+` FROM entries WHERE chat=? `+where+theirsSQL+order, reader.with(ch.ID)...)); err == nil {
					return e, true
				}
			}
			return entryRow{}, false
		}
		if e, ok := newest(`AND kind='message' `); ok {
			m := r.message(tx, e)
			v.Last = &m
		}
		// Until the server knows of a chat that was started offline, nothing has happened in it but that.
		v.LastAt = ch.Created
		if e, ok := newest(quietSQL); ok {
			v.LastAt = e.at
			v.Hello = v.greeting(e)
		}
		// An app reads on when the chat has gone further than its person has read.
		// Reactions and edits are nothing to read, so those at the end don't count.
		if err := tx.QueryRow(`SELECT MAX(pos) FROM entries WHERE chat=?1 `+quietSQL+`HAVING MAX(pos)>0 AND EXISTS (SELECT 1 FROM entries WHERE chat=?1 AND pos=?2 AND kind IN `+silentKinds+`)`, ch.ID, ch.Cursor).Scan(&v.Head); err != nil && err != sql.ErrNoRows {
			return err
		}
		tx.QueryRow(`SELECT pinned FROM chats WHERE id=?`, ch.ID).Scan(&v.PinnedAt)
		tx.QueryRow(`SELECT EXISTS (SELECT 1 FROM links WHERE chat=? AND history='seat' AND state='used')`, ch.ID).Scan(&v.OnOtherDevice)
		tx.QueryRow(`SELECT marked FROM markers WHERE chat=? AND member=?`, ch.ID, who).Scan(&v.MarkedUnread)
		tx.QueryRow(`SELECT COUNT(*), COUNT(DISTINCT CASE WHEN NOT `+inChatSQL+` THEN thread END) FROM entries WHERE chat=? `+othersSQL+unreadSQL+theirsSQL, reader.with(ch.ID)...).Scan(&v.Unread, &v.UnreadThreads)
		tx.QueryRow(`SELECT (SELECT COUNT(*) FROM outbox x WHERE chat=?1 AND op='post' AND NOT `+heldSQL+`) + (SELECT COUNT(*) FROM uploads WHERE chat=?1 AND state<>'failed')`, ch.ID).Scan(&v.Pending)
		if ch.State == Open { // nobody reads on in a chat they only look into
			v.Agents, v.Unread, v.UnreadThreads = []string{}, 0, 0
		}
		if ch.State == Active {
			v.Asks, err = r.waitsFor(tx, who)
			return err
		}
		return nil
	})
	return v, err
}

// Chat describes one chat.
func (c *Client) Chat(ref string) (*ChatView, error) {
	ch, err := c.Find(ref)
	if err != nil {
		return nil, err
	}
	return c.chatView(ch.ID, false)
}

// Chats lists every chat this installation is in or was in, pinned ones first.
func (c *Client) Chats() ([]ChatView, error) {
	rows, err := c.Store.Chats()
	out := []ChatView{}
	for _, ch := range rows {
		v, err := c.chatView(ch.ID, false)
		if err != nil {
			return nil, err
		}
		out = append(out, *v)
	}
	sort.SliceStable(out, func(i, j int) bool {
		a, b := out[i].PinnedAt, out[j].PinnedAt
		return a != 0 && (b == 0 || a < b)
	})
	return out, err
}

// ChatsByUse is Chats with the ones the person here wrote in most over the last
// 30 days first, for choosing where to share something. The rest keep their order.
func (c *Client) ChatsByUse() ([]ChatView, error) {
	out, err := c.Chats()
	if err != nil {
		return nil, err
	}
	since, said := c.now()-(30*24*time.Hour).Milliseconds(), map[string]int{}
	if err := c.Store.View(func(tx *sql.Tx) error {
		rows, err := tx.Query(`SELECT c.id, COUNT(*) FROM chats c JOIN entries e ON e.chat=c.id AND e.seat=c.seat AND e.agent='' AND e.kind='message' AND e.at>=? GROUP BY c.id`, since)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var id string
			var n int
			if err := rows.Scan(&id, &n); err != nil {
				return err
			}
			said[id] = n
		}
		return rows.Err()
	}); err != nil {
		return nil, err
	}
	sort.SliceStable(out, func(i, j int) bool { return said[out[i].ID] > said[out[j].ID] })
	return out, nil
}

// Forget deletes this installation's copy of a chat or group it is no longer in.
func (c *Client) Forget(ref string) error {
	ch, group, err := c.whole(ref, "Delete the group instead.")
	if err != nil {
		return err
	}
	if ch.State == Active || ch.State == Leaving {
		if group {
			return fail("still_here", "You are still in this group. Leave it first.")
		}
		return fail("still_here", "You are still in this chat. Leave it first.")
	}
	var folders []string
	defer func() { forgetFiles(folders) }()
	return c.Store.Update(func(tx *sql.Tx) (err error) {
		c.markVaultDirtyTx(tx, func(a *AccountState, ts int64) {
			a.LocalRemoved[ch.ID] = max(ts, ch.Created)
		})
		if ch.Group != "" {
			// The group's own number goes on from here without this chat's.
			tx.Exec(`UPDATE chats SET changed=changed+1+(SELECT changed FROM chats WHERE id=?1) WHERE id=?2`, ch.ID, ch.Group)
		}
		folders, err = c.dropTx(tx, ch.ID)
		return err
	})
}

// Links lists a chat's open links, and the finished ones made here. A chat in a
// group has the group's.
func (c *Client) Links(ref string) (out []LinkView, err error) {
	ch, err := c.first(ref)
	if err != nil {
		return nil, err
	}
	out = []LinkView{}
	err = c.Store.View(func(tx *sql.Tx) error {
		r, err := c.loadRoster(tx, ch)
		if err != nil {
			return err
		}
		rows, err := tx.Query(`SELECT id, secret, history, expires, state, used_by, made_by, for_agent, for_username, for_person, id IN (SELECT ref FROM outbox WHERE chat=?1 AND op='link') FROM links WHERE chat=?1 ORDER BY rowid`, ch.ID)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var l LinkView
			var secret []byte
			var by, used, person string
			if err := rows.Scan(&l.ID, &secret, &l.History, &l.Expires, &l.State, &used, &by, &l.ForAgent, &l.ForUsername, &person, &l.Pending); err != nil {
				return err
			}
			l.Mine, l.MadeBy = by == ch.Seat, r.seatLabel(by)
			if l.State == "open" && l.Expires > 0 && l.Expires <= c.now() {
				l.State, secret = "expired", nil // run out, though no server has said so yet
			}
			if person != "" {
				json.Unmarshal([]byte(person), &l.ForPerson)
			}
			if used != "" {
				l.UsedBy = r.seatLabel(used)
			}
			if l.State == "open" && len(secret) == proto.SecretSize {
				l.URL = proto.FormatLink(ch.Server, secret)
			}
			out = append(out, l)
		}
		return rows.Err()
	})
	return
}
