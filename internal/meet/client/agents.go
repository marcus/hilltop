package client

import (
	"cmp"
	"context"
	"database/sql"
	"encoding/json"
	"maps"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"time"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/meet/proto"
)

// An agent lives on one computer and speaks from a seat. Mostly that is its
// person's, which all of that person's devices share, so any of them can say
// that it should be in a chat, and so can anyone else in a group with it. Only
// its own computer can put it there. Until that has, it is waiting.

// MyAgent is one of this person's agents, on whichever of their devices.
type MyAgent struct {
	// ID tells two agents apart that have one name on two devices.
	ID   string `json:"id"`
	Name string `json:"name"`
	Icon string `json:"icon,omitempty"`
	// Picture is where the one it has in place of that is on this computer.
	Picture string `json:"picture,omitempty"`
	Device  string `json:"device,omitempty"` // what it is called, when signed in
	Here    bool   `json:"here,omitempty"`   // on this computer
	// Listening is left out when nobody here can know.
	Listening *bool    `json:"listening,omitempty"`
	Chats     []string `json:"chats"`
	Groups    []string `json:"groups"`
}

func agentID(device, name string) string {
	return cryptokit.Hash(device + "\n" + strings.ToLower(name))[:16]
}

// Agents lists this person's agents, those on this computer first. One with a profile
// of its own belongs to them too, but isn't on a device of theirs that could
// bring it anywhere, so it only shows as a member.
func (c *Client) Agents() (out []MyAgent, err error) {
	err = c.Store.View(func(tx *sql.Tx) error { out, err = c.myAgents(tx); return err })
	return
}

func (c *Client) myAgents(tx *sql.Tx) ([]MyAgent, error) {
	acc, err := loadAccountTx(tx)
	if err != nil {
		return nil, err
	}
	if acc == nil {
		acc = &AccountState{}
	}
	pictures := map[[2]string]string{}
	chats, err := idsOf(tx, `SELECT DISTINCT chat FROM pictures WHERE member<>''`)
	if err != nil {
		return nil, err
	}
	for _, id := range chats {
		all, err := wornTx(tx, id)
		if err != nil {
			return nil, err
		}
		for _, w := range all {
			pictures[[2]string{id, strings.ToLower(w.member)}] = c.shownPicture(w.now())
		}
	}
	rows, err := tx.Query(`SELECT a.name, a.icon, a.device_id, a.device_name, chats.id, chats.grp, ` + firstSQL + ` FROM agents a JOIN chats ON chats.id=a.chat WHERE a.name<>'' AND chats.state='active' ORDER BY a.rowid`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out, here := []MyAgent{}, devicesHere(tx)
	for rows.Next() {
		var name, icon, device, called, chat, group string
		var first bool
		if err := rows.Scan(&name, &icon, &device, &called, &chat, &group, &first); err != nil {
			return nil, err
		}
		if device == "" || slices.Contains(here, device) {
			device = acc.DeviceID
		}
		id := agentID(device, name)
		i := slices.IndexFunc(out, func(a MyAgent) bool { return a.ID == id })
		if i < 0 {
			i = len(out)
			out = append(out, MyAgent{ID: id, Name: name, Device: cmp.Or(acc.DeviceNames[device], called), Here: device == acc.DeviceID, Chats: []string{}, Groups: []string{}})
		}
		a := &out[i]
		a.Icon, a.Chats = cmp.Or(a.Icon, icon), append(a.Chats, chat)
		a.Picture = cmp.Or(a.Picture, pictures[[2]string{chat, strings.ToLower(name)}])
		if first {
			group = chat
		}
		if group != "" && !slices.Contains(a.Groups, groupID(group)) {
			a.Groups = append(a.Groups, groupID(group))
		}
	}
	for i := range out {
		if out[i].Here {
			out[i].Listening = c.heard(out[i].Name)
		}
	}
	slices.SortStableFunc(out, func(a, b MyAgent) int {
		if a.Here != b.Here {
			return cmp.Compare(strconv.FormatBool(b.Here), strconv.FormatBool(a.Here))
		}
		return cmp.Or(cmp.Compare(strings.ToLower(a.Name), strings.ToLower(b.Name)), cmp.Compare(a.ID, b.ID))
	})
	return out, rows.Err()
}

// BringMine brings an agent that this person has already into a chat or group,
// by its name or ID. One on another device comes once that device hears of it.
func (c *Client) BringMine(ctx context.Context, ref, agent string) (*ChatView, error) {
	ch, err := c.active(ref)
	if err != nil {
		return nil, err
	}
	c.Sync(ctx, ch.ID)
	if ch, err = c.active(ch.ID); err != nil {
		return nil, err
	}
	if err := c.Store.Update(func(tx *sql.Tx) error {
		mine, err := c.myAgents(tx)
		if err != nil {
			return err
		}
		hit := slices.DeleteFunc(slices.Clone(mine), func(a MyAgent) bool { return a.ID != agent && !strings.EqualFold(a.Name, agent) })
		switch len(hit) {
		case 0:
			return fail("no_agent", "You have no agent called "+agent+". `agents` lists yours. For a new one, use `bring CHAT --agent NAME` on its computer.")
		case 1:
		default:
			return fail("ambiguous", "You have more than one agent called "+hit[0].Name+". Use the ID from `agents`.")
		}
		return c.inGroupToo(tx, ch, func(ch *chatRow) error { return c.bringMine(tx, ch, hit[0], mine) })
	}); err != nil {
		return nil, err
	}
	if ch.Group != "" {
		c.Sync(ctx, ch.Group)
	}
	return c.chatView(ch.ID, c.Sync(ctx, ch.ID))
}

// inGroupToo does something for the group a chat is in and then for the chat.
// Whoever is in one of its chats is in the group.
func (c *Client) inGroupToo(tx *sql.Tx, ch *chatRow, do func(*chatRow) error) error {
	if ch.Group != "" {
		first, err := scanChat(tx.QueryRow(`SELECT `+chatCols+` FROM chats WHERE id=?`, ch.Group))
		if err != nil {
			return err
		}
		if err := do(first); err != nil {
			return err
		}
	}
	return do(ch)
}

func (c *Client) bringMine(tx *sql.Tx, ch *chatRow, a MyAgent, mine []MyAgent) error {
	if slices.Contains(a.Chats, ch.ID) {
		return nil
	}
	taken := slices.ContainsFunc(ownCard(tx, ch).Agents, func(name string) bool { return strings.EqualFold(name, a.Name) })
	for _, x := range addedAgents(tx, ch.ID) {
		if x.seat == ch.Seat && strings.EqualFold(x.name, a.Name) {
			if x.id == a.ID || x.id == "" {
				return nil // it is on its way
			}
			// One that lives nowhere any more won't come.
			taken = taken || slices.ContainsFunc(mine, func(m MyAgent) bool { return m.ID == x.id })
		}
	}
	if taken {
		return fail("name_taken", "Another agent of yours is called "+a.Name+" there.")
	}
	b := Body{Kind: "agent", Name: a.Name, Action: "brought"}
	if a.Here {
		if _, err := c.seatAgent(tx, ch, a.Name, a.Icon, ch.Cursor); err != nil {
			return err
		}
	} else {
		b.Action, b.Seat, b.ID = "added", ch.Seat, a.ID
	}
	_, err := c.post(tx, ch, b)
	return err
}

// seatAgent puts an agent that lives here on this seat in a chat. What comes
// after from can wake it. fresh is false when it was there already.
func (c *Client) seatAgent(tx *sql.Tx, ch *chatRow, name, icon string, from int64) (fresh bool, err error) {
	devID, devName := "", ""
	if acc, _ := loadAccountTx(tx); acc != nil {
		devID, devName = acc.DeviceID, acc.DeviceName
	}
	res, err := tx.Exec(`INSERT OR IGNORE INTO agents(chat, name, icon, wake_cursor, device_id, device_name) VALUES(?,?,?,?,?,?)`, ch.ID, name, icon, from, devID, devName)
	if err != nil {
		return false, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return false, nil
	}
	// Its read mark stays at 0, so the agent's first catch-up shows what was
	// said so far.
	c.markVaultDirtyTx(tx, func(a *AccountState, ts int64) {
		key := vaultAgentKey(ch.ID, name)
		delete(a.AgentTombstones, key)
		a.AgentMeta[key] = ts
	})
	if err := c.wearAsElsewhere(tx, ch.ID, name, icon, devID); err != nil {
		return false, err
	}
	if err := saveOwnCard(tx, ch); err != nil {
		return false, err
	}
	return true, enqueueCardSeat(tx, ch.ID)
}

// addAgent puts an agent of the group in a chat of it, where its person's seat
// is, or will be by then.
func (c *Client) addAgent(tx *sql.Tx, ch *chatRow, who Ref) error {
	if who.Seat == ch.Seat {
		mine, err := c.myAgents(tx)
		if err != nil {
			return err
		}
		for _, a := range mine {
			if strings.EqualFold(a.Name, who.Agent) && slices.Contains(a.Chats, ch.Group) {
				return c.bringMine(tx, ch, a, mine)
			}
		}
	}
	same := func(name string) bool { return strings.EqualFold(name, who.Agent) }
	if slices.ContainsFunc(cardOf(tx, ch.ID, who.Seat).Agents, same) || slices.ContainsFunc(addedAgents(tx, ch.ID), func(x addedAgent) bool { return x.seat == who.Seat && same(x.name) }) {
		return nil
	}
	_, err := c.post(tx, ch, Body{Kind: "agent", Name: who.Agent, Action: "added", Seat: who.Seat})
	return err
}

// addedAgent is one that someone added, whom its person hasn't taken out since.
type addedAgent struct {
	seat, name, id string
	pos            int64
	own            bool // its person did it
}

func addedAgents(tx *sql.Tx, chat string) []addedAgent {
	return agentChanges(tx, chat, nil)
}

// A roster also wants the date an agent came, which can be later than its person's.
func agentChanges(tx *sql.Tx, chat string, joined map[Ref]int64) []addedAgent {
	rows, err := tx.Query(`SELECT seat, body, COALESCE(pos,0), at FROM entries WHERE chat=? AND kind='agent' AND failed='' ORDER BY pos IS NULL, pos, rowid`, chat)
	if err != nil {
		return nil
	}
	defer rows.Close()
	last := map[string]addedAgent{}
	for rows.Next() {
		var by, raw string
		var pos, at int64
		var b Body
		if rows.Scan(&by, &raw, &pos, &at) != nil || json.Unmarshal([]byte(raw), &b) != nil {
			continue
		}
		if joined != nil && b.Name != "" {
			switch b.Action {
			case "brought":
				joined[Ref{by, b.Name}] = at
			case "added":
				joined[Ref{b.Seat, b.Name}] = at
			case "dismissed":
				delete(joined, Ref{by, b.Name})
			}
		}
		if b.Action != "added" {
			delete(last, by+strings.ToLower(b.Name))
		} else if b.Name != "" && b.Seat != "" {
			last[b.Seat+strings.ToLower(b.Name)] = addedAgent{b.Seat, b.Name, b.ID, pos, by == b.Seat}
		}
	}
	return slices.SortedFunc(maps.Values(last), func(a, b addedAgent) int { return cmp.Compare(a.pos, b.pos) })
}

// answerAdded brings the agents that live here into a chat they were added to.
func (c *Client) answerAdded(ctx context.Context, ch *chatRow) error {
	came := false
	err := c.Store.Update(func(tx *sql.Tx) error {
		var mine []MyAgent
		here := devicesHere(tx)
		for _, x := range addedAgents(tx, ch.ID) {
			if x.seat != ch.Seat || slices.ContainsFunc(ownCard(tx, ch).Agents, func(name string) bool { return strings.EqualFold(name, x.name) }) {
				continue
			}
			if mine == nil {
				var err error
				if mine, err = c.myAgents(tx); err != nil {
					return err
				}
			}
			for _, a := range mine {
				if a.Here && strings.EqualFold(a.Name, x.name) && (a.is(x.id, here) || x.id == "" && slices.Contains(a.Chats, ch.Group)) {
					if _, err := c.seatAgent(tx, ch, a.Name, a.Icon, x.pos); err != nil {
						return err
					}
					came = true
				}
			}
		}
		return nil
	})
	if err == nil && came && c.loadAccount() != nil {
		c.pushVault(ctx) // so the other devices know where it lives. If not now, with the next sync.
	}
	return err
}

// keepAgents says again which agents live here when another device, which hadn't
// heard of one, sent this seat's card without it.
func (c *Client) keepAgents(ctx context.Context, ch *chatRow) error {
	missing := func(tx *sql.Tx) bool {
		now, err := scanChat(tx.QueryRow(`SELECT `+chatCols+` FROM chats WHERE id=? AND state='active'`, ch.ID))
		if err != nil || now.CardDirty > 0 {
			return false
		}
		names, err := idsOf(tx, `SELECT name FROM agents WHERE chat=? AND name<>'' AND (device_id='' OR instr(?, device_id)>0)`, ch.ID, strings.Join(devicesHere(tx), " "))
		on := cardOf(tx, ch.ID, now.Seat).Agents
		return err == nil && slices.ContainsFunc(names, func(name string) bool {
			return !slices.ContainsFunc(on, func(a string) bool { return strings.EqualFold(a, name) })
		})
	}
	lost := false
	c.Store.View(func(tx *sql.Tx) error { lost = missing(tx); return nil })
	if !lost {
		return nil
	}
	if c.loadAccount() != nil { // it may have been dismissed there
		if _, err := c.pullVault(ctx); err != nil {
			return nil // asked again with the next news
		}
	}
	return c.Store.Update(func(tx *sql.Tx) error {
		if !missing(tx) {
			return nil
		}
		if err := saveOwnCard(tx, ch); err != nil {
			return err
		}
		return enqueueCardSeat(tx, ch.ID)
	})
}

// expect puts the agents who were added, and whose computers haven't answered,
// among those who are here. One that someone else added has to be in the group
// still.
func (r *roster) expect(tx *sql.Tx) {
	var mine []MyAgent
	here := devicesHere(tx)
	r.agentJoined = map[Ref]int64{}
	for _, x := range agentChanges(tx, r.ch.ID, r.agentJoined) {
		i := slices.IndexFunc(r.rows, func(m memberRow) bool { return m.seat == x.seat && m.state == "in" })
		same := func(name string) bool { return strings.EqualFold(name, x.name) }
		if i < 0 || slices.ContainsFunc(r.rows[i].card.Agents, same) {
			continue
		}
		icon, device := "", ""
		if x.seat == r.ch.Seat {
			if mine == nil {
				mine, _ = r.c.myAgents(tx)
			}
			for _, a := range mine {
				if same(a.Name) && (a.is(x.id, here) || x.id == "" && slices.Contains(a.Chats, r.ch.Group)) {
					icon, device = a.Icon, a.Device
				}
			}
		} else if r.ch.Group != "" {
			card := cardOf(tx, r.ch.Group, x.seat)
			if icon = card.Icons[x.name]; !x.own && !slices.ContainsFunc(card.Agents, same) {
				continue
			}
		}
		card := &r.rows[i].card
		if card.Agents = append(card.Agents, x.name); icon != "" {
			if card.Icons == nil {
				card.Icons = map[string]string{}
			}
			card.Icons[x.name] = icon
		}
		r.cards[x.seat], r.waiting[Ref{Seat: x.seat, Agent: x.name}] = *card, device
	}
}

// humanAt is the seat and name of the person an agent in a group belongs to:
// its own seat, or that of whoever invited it, or invited the agent that did.
// It is empty when that seat is no longer in the group, as on the server.
func humanAt(tx *sql.Tx, group, seat string) (human, name string) {
	by, cards, err := invitations(tx, group)
	if err != nil {
		return "", ""
	}
	for range len(by) + 1 {
		if name = cards[seat].Person; name != "" {
			var in bool
			if tx.QueryRow(`SELECT state='in' FROM members WHERE chat=? AND seat=?`, group, seat).Scan(&in); in {
				return seat, name
			}
			break
		}
		seat = by[seat]
	}
	return "", ""
}

// onlyAgentsIn says whether a seat's card, here or in the group, names agents
// and no person.
func onlyAgentsIn(tx *sql.Tx, ch *chatRow, seat string) bool {
	card := cardOf(tx, ch.ID, seat)
	if card.Person == "" && len(card.Agents) == 0 && ch.Group != "" {
		card = cardOf(tx, ch.Group, seat)
	}
	return card.Person == "" && len(card.Agents) > 0
}

// moveHere makes an agent's home this computer when it listens here and none by
// its name lives here. It has moved, or this computer signed in anew.
func (c *Client) moveHere(tx *sql.Tx, name string) error {
	acc, err := loadAccountTx(tx)
	if err != nil || acc == nil {
		return err
	}
	chats, err := idsOf(tx, `SELECT chat FROM agents WHERE name=?1 COLLATE NOCASE AND NOT EXISTS(SELECT 1 FROM agents WHERE name=?1 COLLATE NOCASE AND device_id IN ('', ?2))`, name, acc.DeviceID)
	if err != nil || len(chats) == 0 {
		return err
	}
	if _, err := tx.Exec(`UPDATE agents SET device_id=?, device_name=? WHERE name=? COLLATE NOCASE`, acc.DeviceID, acc.DeviceName, name); err != nil {
		return err
	}
	c.markVaultDirtyTx(tx, func(a *AccountState, ts int64) {
		for _, chat := range chats {
			a.AgentMeta[vaultAgentKey(chat, name)] = ts
		}
	})
	return nil
}

// wasDeviceConfig holds what this computer's device was called each time it
// signed out. Signing in gives it a new ID, and its agents still live on it.
const wasDeviceConfig = "was_device"

func rememberDevice(tx *sql.Tx) error {
	acc, err := loadAccountTx(tx)
	if err != nil || acc == nil {
		return err
	}
	_, err = tx.Exec(`INSERT INTO config VALUES(?1,?2) ON CONFLICT(key) DO UPDATE SET value=value||' '||?2`, wasDeviceConfig, acc.DeviceID)
	return err
}

// devicesHere is every ID this computer has had as a device.
func devicesHere(tx *sql.Tx) []string {
	var was string
	tx.QueryRow(`SELECT value FROM config WHERE key=?`, wasDeviceConfig).Scan(&was)
	all := strings.Fields(was)
	if acc, _ := loadAccountTx(tx); acc != nil {
		all = append(all, acc.DeviceID)
	}
	return all
}

// stillHere moves the agents in the vault that live on this computer to the
// device it is now.
func (c *Client) stillHere(v *Vault, device, called string) error {
	return c.Store.View(func(tx *sql.Tx) error {
		here := devicesHere(tx)
		for key, a := range v.Agents {
			if a.RemovedAt < max(a.UpdatedAt, 1) && a.DeviceID != device && slices.Contains(here, a.DeviceID) {
				a.DeviceID, a.DeviceName, a.UpdatedAt = device, called, max(c.now(), a.UpdatedAt+1)
				v.Agents[key] = a
			}
		}
		return nil
	})
}

// is says whether an ID that someone brought an agent by means this one.
func (a MyAgent) is(id string, here []string) bool {
	return a.ID == id || a.Here && slices.ContainsFunc(here, func(device string) bool { return agentID(device, a.Name) == id })
}

// namesake says whether an agent in a chat was brought there from another
// device by its ID, so that one here with its name isn't the one to wake.
func namesake(tx *sql.Tx, ch *chatRow, name, device string) bool {
	here := devicesHere(tx)
	if device == "" || slices.Contains(here, device) {
		return false
	}
	return slices.ContainsFunc(addedAgents(tx, ch.ID), func(x addedAgent) bool {
		return x.seat == ch.Seat && x.id != "" && strings.EqualFold(x.name, name) && !MyAgent{Name: name, Here: true}.is(x.id, here)
	})
}

// Whoever listens for an agent holds a file open and locked, which the system
// lets go of however the listener ends. A harness that takes turns listens until
// it is woken and again once it has answered. In between nobody can know whether
// it comes back, so a listener that ends by itself writes down when.

// backWithin is how long a harness that takes turns may be busy answering.
const backWithin = 10 * time.Minute

func (c *Client) listenerFile(agent string) string {
	if c.Store.Dir() == "" {
		return ""
	}
	return filepath.Join(c.Store.Dir(), "listening", cryptokit.Hash(strings.ToLower(agent))[:32])
}

// listening tells everyone on this computer that something listens for an
// agent, until done, which says whether it may well come back.
func (c *Client) listening(agent string) (done func(back bool)) {
	f := holdListener(c.listenerFile(agent))
	if f == nil {
		return func(bool) {}
	}
	return func(back bool) {
		if back {
			f.WriteAt([]byte(strconv.FormatInt(c.now(), 10)), 0)
		}
		f.Close()
	}
}

// heard says whether something on this computer listens for an agent, or is nil
// when nobody can know. That holds for one nothing has listened for yet, which
// may look in by itself or have a listener from an older version.
func (c *Client) heard(agent string) *bool {
	held, left, known := askListener(c.listenerFile(agent))
	if !known {
		return nil
	}
	if at, err := strconv.ParseInt(left, 10, 64); !held && err == nil && c.now()-at < backWithin.Milliseconds() {
		return nil
	}
	return &held
}

// ears notices when listeners for the agents here come and go.
type ears map[string]string

// listen tells the apps on this computer about the chats of an agent whose
// listener came or went since it last looked. The first time it only looks.
func (e ears) listen(c *Client) (news bool) {
	mine, err := c.Agents()
	if err != nil {
		return false
	}
	for _, a := range mine {
		if !a.Here {
			continue
		}
		now := "unknown"
		if a.Listening != nil {
			now = strconv.FormatBool(*a.Listening)
		}
		was, looked := e[a.ID]
		if e[a.ID] = now; !looked || was == now {
			continue
		}
		news = true
		c.Store.Update(func(tx *sql.Tx) error {
			for _, chat := range a.Chats {
				touch(tx, chat)
			}
			return nil
		})
	}
	return news
}

// Hello is a suggestion for the person who brought the agent. It never
// writes to the conversation, marks anything read or starts a listener.
type Hello struct {
	Event string `json:"event"` // the arrival line to put it on
	Ref
	Text string `json:"text"`
}

// Only offer a greeting while the arrival is the latest thing in the chat.
// A remote agent can have no earlier history. Ask about previous messages
// only for an agent that shares this person's copy of the chat.
func (v *ChatView) greeting(e entryRow) *Hello {
	if v.State != Active || v.Me == "" || !e.pos.Valid || e.failed != "" {
		return nil
	}
	target := Ref{Seat: e.seat}
	switch e.kind {
	case proto.Joined:
		// A seat with just an agent joined by invitation.
		for _, m := range v.Members {
			if m.Seat == e.seat {
				if m.Agent == "" || target.Agent != "" {
					return nil
				}
				target.Agent = m.Agent
			}
		}
	case "agent":
		b := e.said()
		target.Agent = b.Name
		switch b.Action {
		case "added":
			target.Seat = b.Seat
		case "brought":
		default:
			return nil
		}
	default:
		return nil
	}
	for _, m := range v.Members {
		if !m.YourAgent || m.Waiting || m.Seat != target.Seat || m.Agent != target.Agent {
			continue
		}
		text := "Hi @" + m.Name + "! Can you reply in a thread so I know you can hear me?"
		if m.Mine && v.Last != nil && v.Last.InChat {
			text = "Hi @" + m.Name + "! Can you reply in a thread and tell me what we were just talking about?"
		}
		// An ordinary mention can name several members. Never suggest one
		// that also calls someone else or notifies the whole chat.
		refs, _ := mentionsIn(slices.Clone(v.Members), text)
		if !forEveryone(text) && len(refs) == 1 && refs[0] == target {
			return &Hello{Event: e.id, Ref: target, Text: text}
		}
	}
	return nil
}
