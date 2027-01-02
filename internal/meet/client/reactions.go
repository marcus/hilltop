package client

import (
	"context"
	"database/sql"
	"encoding/json"
	"fmt"
	"slices"
	"strings"

	"github.com/marcus/hilltop/internal/meet/picture"
	"github.com/marcus/hilltop/internal/meet/proto"
	"github.com/rivo/uniseg"
)

// Everyone who can read a message sees who put a group picture or an emoji
// on it. Each change is an entry in the log. It survives a restore, wakes
// and notifies nobody, and leaves the chat where it was in the list.

const (
	reactAdded   = "added"
	reactRemoved = "removed"

	// maxReactions is how many different reactions one member can have on one message.
	maxReactions = 20

	// emojiBytes is more than the longest emoji there is, a couple or a flag of
	// tags, which has 35.
	emojiBytes = 64
)

// silentKinds are the entries that only say something about a message: a reaction
// to it, its new words, or that it is deleted.
const silentKinds = `('react','edit','delete')`

// quietSQL leaves those out, wherever an entry of any kind counts as something
// that happened, and deleted messages that nobody answered.
const quietSQL = `AND kind NOT IN ` + silentKinds + ` AND (kind<>'deleted' OR EXISTS (SELECT 1 FROM entries d WHERE d.chat=entries.chat AND d.thread=entries.id AND d.id<>entries.id AND d.kind='message')) `

// Reaction lists who put it on a message, the first of them first. Emoji is
// the readable name when Art gives the ID of a group picture.
type Reaction struct {
	Emoji string   `json:"emoji"`
	Art   string   `json:"art,omitempty"`
	By    []Author `json:"by"`
	Mine  bool     `json:"mine"`
}

// oneEmoji reports whether s is exactly one emoji as people see it, which can
// be many characters long. Which characters are pictures is not listed here. A
// joiner only ties a picture to a picture, so one that it ties to a heart is
// one. That holds for places Unicode keeps for emoji still to come, too.
func oneEmoji(s string) bool {
	if len(s) > emojiBytes || uniseg.GraphemeClusterCount(s) != 1 {
		return false
	}
	rs := []rune(s)
	switch first := rs[0]; {
	case first >= 0x1f1e6 && first <= 0x1f1ff: // a flag is two letters of its own kind
		return len(rs) == 2 && rs[1] >= 0x1f1e6 && rs[1] <= 0x1f1ff
	case strings.ContainsRune("0123456789#*", first): // a keycap
		return strings.TrimPrefix(string(rs[1:]), colored) == "\u20e3"
	default:
		return uniseg.GraphemeClusterCount(string(first)+"\u200d\u2764") == 1
	}
}

// colored is a character that only asks for an emoji in color. Keyboards leave
// it out or put it in, at the end or in the middle, and it is the same emoji.
const colored = "\ufe0f"

// sameEmoji is what two ways of writing one emoji have in common.
func sameEmoji(s string) string { return strings.ReplaceAll(s, colored, "") }

// onMessage is one emoji on a message and who has it there. It shows as the
// first way it was written that asks for color, or else the first way of all,
// for as long as anyone has it there.
type onMessage struct {
	emoji, art string
	by         []Ref
}

func (x onMessage) same(emoji, art string) bool {
	if x.art != "" || art != "" {
		return x.art == art
	}
	return sameEmoji(x.emoji) == sameEmoji(emoji)
}

// reactionsOn works out what is on a message from its entries in the log's
// order, with this installation's own still on their way out last. For each
// member and emoji the last one holds. waiting is true while one of those has
// still to be sent.
func reactionsOn(tx *sql.Tx, chat, id string) (on []onMessage, waiting bool, err error) {
	rows, err := tx.Query(`SELECT seat, agent, body, pos IS NULL AND was_pos=0 FROM entries WHERE chat=? AND reply_to=? AND kind='react' AND failed=''
		ORDER BY pos IS NULL, pos, was_pos=0, was_pos, rowid`, chat, id)
	if err != nil {
		return nil, false, err
	}
	defer rows.Close()
	for rows.Next() {
		var who Ref
		var body string
		var unsent bool
		if err := rows.Scan(&who.Seat, &who.Agent, &body, &unsent); err != nil {
			return nil, false, err
		}
		var b Body
		// What others wrote is checked as what is written here is.
		if json.Unmarshal([]byte(body), &b) != nil {
			continue
		}
		if b.Art != "" {
			if !proto.ValidID(b.Art, 16) || artName(b.Emoji) == "" {
				continue
			}
		} else if !oneEmoji(b.Emoji) {
			continue
		}
		waiting = waiting || unsent
		i := slices.IndexFunc(on, func(x onMessage) bool { return x.same(b.Emoji, b.Art) })
		switch b.Action {
		case reactAdded:
			if i < 0 {
				on = append(on, onMessage{emoji: b.Emoji, art: b.Art})
				i = len(on) - 1
			} else if !strings.Contains(on[i].emoji, colored) && strings.Contains(b.Emoji, colored) {
				on[i].emoji = b.Emoji
			}
			if !slices.Contains(on[i].by, who) {
				on[i].by = append(on[i].by, who)
			}
		case reactRemoved:
			if i < 0 {
				continue
			}
			on[i].by = slices.DeleteFunc(on[i].by, func(x Ref) bool { return x == who })
			if len(on[i].by) == 0 {
				on = slices.Delete(on, i, i+1)
			}
		}
	}
	return on, waiting, rows.Err()
}

// react adds what is on a message to it. Someone who has left stays on it, by
// the name their messages have.
func (r *roster) react(tx *sql.Tx, m *Message) {
	on, waiting, err := reactionsOn(tx, r.ch.ID, m.ID)
	if err != nil {
		r.err = err
		return
	}
	m.ReactionsPending = waiting
	for _, x := range on {
		if x.art != "" {
			if r.artNames == nil {
				all, err := r.c.artwork(tx, r.ch.first())
				if err != nil {
					r.err = err
					return
				}
				r.artNames = map[string]string{}
				for _, a := range all {
					r.artNames[a.ID] = a.Name
				}
			}
			if current := r.artNames[x.art]; current != "" {
				x.emoji = current
			}
		}
		re := Reaction{Emoji: x.emoji, Art: x.art, Mine: slices.Contains(x.by, Ref{Seat: r.ch.Seat, Agent: r.asking})}
		for _, who := range x.by {
			re.By = append(re.By, *r.author(who.Seat, who.Agent))
		}
		m.Reactions = append(m.Reactions, re)
	}
}

// React puts an emoji on a message, or takes it off, as the person or as one of
// this seat's agents. Saying what is already so posts nothing, so repeating a
// command never undoes it.
func (c *Client) React(ctx context.Context, ref, as, message, emoji string, remove bool) (*Message, error) {
	return c.react(ctx, ref, as, message, emoji, remove, "")
}

// MakeReaction adds a square to the group and puts it on the message in
// one local transaction. A repeated command does neither twice.
func (c *Client) MakeReaction(ctx context.Context, ref, as, message, name, path string) (*Message, error) {
	if name = artName(name); name == "" || len([]rune(name)) > 32 {
		return nil, fail("bad_reaction_name", "Use a short name with letters, like fox laugh (up to 32 characters).")
	}
	hash, err := c.takeSquare(path, picture.Reaction)
	if err != nil {
		return nil, err
	}
	return c.react(ctx, ref, as, message, name, false, hash)
}

func (c *Client) react(ctx context.Context, ref, as, message, emoji string, remove bool, hash string) (*Message, error) {
	custom := !oneEmoji(emoji)
	if custom {
		if err := c.prepareArt(ctx, ref, as, message, emoji, hash); err != nil {
			return nil, err
		}
	}
	return c.say(ctx, ref, as, message, func(tx *sql.Tx, ch *chatRow, who, id string) (*Body, error) {
		on, _, err := reactionsOn(tx, ch.ID, id)
		if err != nil {
			return nil, err
		}
		var art string
		if custom {
			a, err := c.chooseArt(tx, ch, who, emoji, hash, on)
			if err != nil {
				return nil, err
			}
			art, emoji = a.ID, a.Name
		}
		has, n := false, 0
		for _, x := range on {
			if slices.Contains(x.by, Ref{Seat: ch.Seat, Agent: who}) {
				has, n = has || x.same(emoji, art), n+1
			}
		}
		if has != remove {
			return nil, nil
		}
		action := reactRemoved
		if !remove {
			if action = reactAdded; n >= maxReactions {
				return nil, fail("too_many_reactions", fmt.Sprintf("You already have %d different reactions on this message. Take one off first.", maxReactions))
			}
		}
		return &Body{Kind: "react", Emoji: emoji, Art: art, Action: action}, nil
	})
}

// say posts something about a message, which is one of silentKinds, and returns
// the message as it is now. what makes the entry, or none when there is nothing
// to say.
func (c *Client) say(ctx context.Context, ref, as, message string, what func(tx *sql.Tx, ch *chatRow, who, id string) (*Body, error)) (*Message, error) {
	ch, err := c.writable(ctx, ref, as)
	if err != nil {
		return nil, err
	}
	// The message may not be here yet, and the same member may have said
	// something about it on another device.
	c.Sync(ctx, ch.ID)
	var who, id, posted string
	err = c.Store.Update(func(tx *sql.Tx) error {
		// Checked here, so that nothing is left waiting in a chat that has ended.
		if ch, err = scanChat(tx.QueryRow(`SELECT `+chatCols+` FROM chats WHERE id=?`, ch.ID)); err == sql.ErrNoRows {
			return errNoChat
		} else if err != nil {
			return err
		} else if ch.State != Active {
			return fail(ch.State, stateText(ch.State))
		}
		if who, err = actor(tx, ch, as); err != nil {
			return err
		}
		if id, _, _, err = findMessage(tx, ch.ID, message); err != nil {
			return err
		}
		if !strings.HasPrefix(id, strings.ToLower(message)) {
			// The first message of a thread is not here, and a reply stands in for
			// it. That one was not meant.
			return errNoMessage
		}
		var kind string
		if tx.QueryRow(`SELECT kind FROM entries WHERE chat=? AND id=?`, ch.ID, id).Scan(&kind); kind == deletedKind {
			return errNoMessage
		}
		b, err := what(tx, ch, who, id)
		if err != nil || b == nil {
			return err
		}
		b.Agent, b.ReplyTo = who, id
		posted, err = c.post(tx, ch, *b)
		return err
	})
	if err != nil {
		return nil, err
	}
	if posted != "" {
		c.Sync(ctx, ch.ID)
		var problem string
		err := c.Store.View(func(tx *sql.Tx) error {
			return tx.QueryRow(`SELECT failed FROM entries WHERE chat=? AND id=?`, ch.ID, posted).Scan(&problem)
		})
		if err == sql.ErrNoRows {
			// It went with the chat, which ended on the way. Say how.
			if _, err := c.active(ch.ID); err != nil {
				return nil, err
			}
			return nil, fail("not_sent", "Not sent. Something else changed this chat at the same moment. Look at the message and try again.")
		} else if err != nil {
			return nil, err
		}
		if problem != "" {
			return nil, fail("not_sent", "Not sent. "+problem)
		}
	}
	return c.wholeMessage(ch.ID, who, id)
}

// wholeMessage is a message as `messages` has it, with the replies under it, for
// whoever puts it in the place of the one they show.
func (c *Client) wholeMessage(chat, as, id string) (*Message, error) {
	m, err := c.messageAs(chat, as, id)
	if err != nil {
		return nil, err
	}
	ch, err := c.Store.Chat(chat)
	if err != nil {
		return nil, err
	}
	ms := []Message{*m}
	err = c.Store.View(func(tx *sql.Tx) error {
		r, err := c.loadRoster(tx, ch)
		if err != nil {
			return err
		}
		if who, err := actor(tx, ch, as); err == nil {
			r.asking = who
		}
		return r.replies(tx, r.asking, ms)
	})
	return &ms[0], err
}

// heldSQL is true for a reaction or an edit in the outbox x whose message has not
// gone yet. It waits for that, however long its files take or until someone tries it
// again, so nobody gets a reaction to something that may never come.
const heldSQL = `(x.op='post' AND EXISTS (SELECT 1 FROM entries r JOIN entries m ON m.chat=r.chat AND m.id=r.reply_to
	WHERE r.chat=x.chat AND r.id=x.ref AND r.kind IN ` + silentKinds + ` AND m.pos IS NULL AND (m.failed<>''
		OR EXISTS (SELECT 1 FROM uploads u WHERE u.chat=m.chat AND u.entry=m.id)
		OR EXISTS (SELECT 1 FROM outbox w WHERE w.chat=m.chat AND w.op='post' AND w.ref=m.id))))`

// dropReactions takes away those still waiting in a chat that has ended. They
// will never go, so nobody should see them here.
const dropReactions = `DELETE FROM entries WHERE chat=? AND kind IN ` + silentKinds + ` AND pos IS NULL`

// reactedSince lists the messages whose reactions or words a listener has not told of:
// those in entries after a position, those now waiting to be sent, and those that
// were and never went. waiting has the ones that wait now, by entry, for the
// next time.
func (c *Client) reactedSince(chat string, pos int64, was map[string]string) (messages []string, waiting map[string]string, err error) {
	waiting = map[string]string{}
	tell := func(id string) {
		if !slices.Contains(messages, id) {
			messages = append(messages, id)
		}
	}
	err = c.Store.View(func(tx *sql.Tx) error {
		// Each kind has an index of its own.
		const since = `SELECT id, reply_to, pos, rowid FROM entries WHERE chat=?1 AND failed='' AND (pos IS NULL OR pos>?2) AND kind=`
		rows, err := tx.Query(`SELECT id, reply_to, pos IS NULL FROM (`+since+`'react' UNION ALL `+since+`'edit' UNION ALL `+since+`'delete') ORDER BY pos IS NULL, pos, rowid`, chat, pos)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var id, message string
			var unsent bool
			if err := rows.Scan(&id, &message, &unsent); err != nil {
				return err
			}
			if unsent {
				waiting[id] = message
			}
			if _, known := was[id]; !unsent || !known {
				tell(message)
			}
		}
		return rows.Err()
	})
	for id, message := range was {
		if _, still := waiting[id]; !still {
			tell(message)
		}
	}
	return
}
