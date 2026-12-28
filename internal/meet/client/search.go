package client

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"regexp"
	"strings"
	"unicode"

	"golang.org/x/text/unicode/norm"
	"modernc.org/sqlite"
	sqlite3 "modernc.org/sqlite/lib"
)

// Search looks only at what is on this computer. What someone looks for never
// leaves it.
//
// said is SQLite's own index of the words in every message and the names of its
// files. It holds which words are where and no copy of the messages. It finds
// messages by rowid, which nothing here ever changes. VACUUM would.
//
// Nothing but a search touches it, so whatever happens to it, chats open and
// messages are saved. Triggers note in unsaid, an ordinary table, which messages
// came, changed or went, whichever version of Hilltop did it, and the next
// search brings the index up to date.
const searchSchema = `
CREATE VIRTUAL TABLE said USING fts5(words, content='', contentless_delete=1, detail=none, tokenize='unicode61 remove_diacritics 2 categories ''L* M* N* Co''');
INSERT INTO said(rowid, words) SELECT rowid, ` + wordsSQL + ` FROM entries NOT INDEXED WHERE kind='message' AND json_valid(body);
CREATE TABLE unsaid(entry INTEGER NOT NULL);
CREATE TRIGGER unsaid_new AFTER INSERT ON entries BEGIN INSERT INTO unsaid VALUES(new.rowid); END;
CREATE TRIGGER unsaid_gone AFTER DELETE ON entries BEGIN INSERT INTO unsaid VALUES(old.rowid); END;
CREATE TRIGGER unsaid_changed AFTER UPDATE OF kind, body ON entries WHEN old.kind<>new.kind OR old.body<>new.body BEGIN INSERT INTO unsaid VALUES(new.rowid); END;
`

// wordsSQL is what can be found in a message: what it says now, and what its files are called.
// Anything can be in a list of files, and json_extract fails on what isn't an object.
const wordsSQL = `(COALESCE(json_extract(` + editSQL + `, '$.text'), json_extract(body, '$.text'), '') || COALESCE((SELECT group_concat(' ' || CASE type WHEN 'object' THEN json_extract(value, '$.name') END, '') FROM json_each(body, '$.attachments')), ''))`

// An edit changes what its message says.
const catchUpSQL = `
INSERT INTO unsaid SELECT m.rowid FROM unsaid JOIN entries e ON e.rowid=entry AND e.kind='edit' JOIN entries m ON m.chat=e.chat AND m.id=e.reply_to;
DELETE FROM said WHERE rowid IN (SELECT entry FROM unsaid);
INSERT INTO said(rowid, words) SELECT rowid, ` + wordsSQL + ` FROM entries WHERE rowid IN (SELECT entry FROM unsaid) AND kind='message' AND json_valid(body);
DELETE FROM unsaid;
`

// SQLite needs said_config to take the index away, so it gets a good one first.
const dropSearchSQL = `
CREATE TABLE IF NOT EXISTS said_config(k PRIMARY KEY, v) WITHOUT ROWID; REPLACE INTO said_config VALUES('version', 4);
DROP TRIGGER IF EXISTS unsaid_new; DROP TRIGGER IF EXISTS unsaid_gone; DROP TRIGGER IF EXISTS unsaid_changed;
DROP TABLE IF EXISTS unsaid; DROP TABLE IF EXISTS said; DROP TABLE IF EXISTS said_config;
`

// indexed runs fn with the index up to date. The first search makes it, and one
// that is damaged is made again.
func (c *Client) indexed(fn func(*sql.Tx) error) error {
	try := func(again bool) error {
		return c.Store.Update(func(tx *sql.Tx) error {
			if again {
				if _, err := tx.Exec(dropSearchSQL); err != nil {
					return err
				}
			}
			var have, behind bool
			if err := tx.QueryRow(`SELECT EXISTS (SELECT 1 FROM sqlite_master WHERE name='unsaid')`).Scan(&have); err != nil {
				return err
			}
			q := searchSchema
			if have {
				if err := tx.QueryRow(`SELECT EXISTS (SELECT 1 FROM unsaid)`).Scan(&behind); err != nil {
					return err
				}
				q = catchUpSQL
			}
			if !have || behind {
				if _, err := tx.Exec(q); err != nil {
					return err
				}
			}
			return fn(tx)
		})
	}
	err := try(false)
	var db *sqlite.Error
	if errors.As(err, &db) && (db.Code()&0xff == sqlite3.SQLITE_CORRUPT || db.Code()&0xff == sqlite3.SQLITE_ERROR) {
		err = try(true)
	}
	if errors.As(err, &db) {
		return fail("no_search", "Search isn't available right now. This device may be full.")
	}
	return err
}

// Found is what a search found.
type Found struct {
	Chats    []FoundChat    `json:"chats"`
	Messages []FoundMessage `json:"messages"` // newest first
	More     bool           `json:"more"`     // there are older ones: ask for more, or for something closer
}

// FoundChat is a chat whose title matches, or someone in it does. A group that
// matches is found as its first chat.
type FoundChat struct {
	Chat    string   `json:"chat"`
	Title   string   `json:"title"`
	Group   string   `json:"group_title,omitempty"`
	Members []Author `json:"members,omitempty"` // those who match
}

type FoundMessage struct {
	Chat   string  `json:"chat"`
	Title  string  `json:"title"`
	Group  string  `json:"group_title,omitempty"`
	ID     string  `json:"id"`
	Pos    int64   `json:"pos,omitempty"`
	At     int64   `json:"at"`
	From   *Author `json:"from"`
	Thread string  `json:"thread,omitempty"`
	InChat bool    `json:"in_chat"`
	// Words are those around the first match, in order. Together they are one line.
	// Files are the names of those that match.
	Words []FoundWords `json:"words"`
	Files []string     `json:"files,omitempty"`
}

type FoundWords struct {
	Text  string `json:"text"`
	Match bool   `json:"match,omitempty"`
}

// Search finds messages that have every word asked for, or words that begin
// with them, in the chats this installation is in. as limits it to the chats of
// one agent.
func (c *Client) Search(ctx context.Context, words, as string, limit int) (*Found, error) {
	q := newQuery(words)
	if len(q.words) == 0 {
		return nil, fail("usage", "Say what to look for.")
	}
	if limit <= 0 || limit > 1000 {
		limit = 50
	}
	chats, err := c.Store.Chats()
	if err != nil {
		return nil, err
	}
	out := &Found{}
	err = c.indexed(func(tx *sql.Tx) error {
		*out = Found{Chats: []FoundChat{}, Messages: []FoundMessage{}}
		rosters, groups, ids := map[string]*roster{}, map[string]string{}, []string{}
		var noAgent error
		for _, ch := range chats {
			if ch.State != Active {
				continue
			}
			if as != "" {
				if _, err := actor(tx, ch, as); err != nil {
					noAgent = err
					continue
				}
			}
			r, err := c.loadRoster(tx, ch)
			if err != nil {
				return err
			}
			rosters[ch.ID], ids = r, append(ids, ch.ID)
			groups[ch.ID] = r.groupTitle(tx)
			if found, ok := q.chat(r, groups[ch.ID]); ok {
				out.Chats = append(out.Chats, found)
			}
		}
		if len(ids) == 0 && noAgent != nil {
			return fail("no_agent", "No agent called "+as+" is in a chat from this computer.")
		}
		in, _ := json.Marshal(ids)
		where, args := q.sql()
		// Which ones first, and then everything about those few.
		rows, err := tx.QueryContext(ctx, `SELECT chat, `+entryCols+` FROM entries WHERE rowid IN (SELECT entries.rowid FROM `+where+`
			AND entries.chat IN (SELECT value FROM json_each(?)) ORDER BY entries.at DESC, entries.rowid DESC LIMIT ?) ORDER BY at DESC, rowid DESC`, append(args, string(in), limit+1)...)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var chat string
			e, err := scanEntry(chatFirst{rows, &chat})
			if err != nil {
				return err
			}
			if len(out.Messages) == limit {
				out.More = true
				break
			}
			b, r := e.said(), rosters[chat]
			out.Messages = append(out.Messages, FoundMessage{Chat: chat, Title: r.displayTitle(), Group: groups[chat], ID: e.id, Pos: max(e.pos.Int64, 0), At: e.at,
				From: r.author(e.seat, e.agent), Thread: e.thread, InChat: e.inChat, Words: q.around(b.Text), Files: q.files(b)})
		}
		return rows.Err()
	})
	if err != nil {
		return nil, err
	}
	return out, nil
}

type chatFirst struct {
	rows *sql.Rows
	chat *string
}

func (r chatFirst) Scan(to ...any) error { return r.rows.Scan(append([]any{r.chat}, to...)...) }

// query is what someone looks for, as words without case or accents.
type query struct {
	words [][]rune
	typed []string
	// inside is true when a word may be in the middle of others: in writing
	// without spaces, and for signs and emoji, which the index leaves out.
	inside bool
}

var unspaced = []*unicode.RangeTable{unicode.Han, unicode.Hiragana, unicode.Katakana, unicode.Thai, unicode.Lao, unicode.Khmer, unicode.Myanmar}

func newQuery(s string) (q query) {
	s = norm.NFC.String(s)
	split := func(r rune) bool { return !inWord(r) }
	q.inside = strings.ContainsFunc(s, func(r rune) bool { return unicode.In(r, unspaced...) }) || !strings.ContainsFunc(s, inWord)
	if q.inside {
		split = unicode.IsSpace
	}
	for _, w := range strings.FieldsFunc(s, split) {
		q.typed = append(q.typed, w)
		if q.words = append(q.words, folded([]rune(w))); len(q.words) == 20 {
			break
		}
	}
	return
}

// sql is where the messages are. The caller adds more conditions.
func (q query) sql() (string, []any) {
	if q.inside {
		where, args := `entries WHERE kind='message' AND json_valid(body)`, []any{}
		for _, w := range q.typed {
			where, args = where+` AND instr(lower(`+wordsSQL+`), lower(?))>0`, append(args, w)
		}
		return where, args
	}
	var match []string
	for _, w := range q.words {
		match = append(match, `"`+string(w)+`"*`)
	}
	return `said JOIN entries ON entries.rowid=said.rowid WHERE said MATCH ?`, []any{strings.Join(match, " ")}
}

func (q query) chat(r *roster, group string) (f FoundChat, ok bool) {
	f.Chat, f.Title, f.Group = r.ch.ID, r.displayTitle(), group
	ok = q.all(f.Title) || r.ch.Group == "" && group != "" && q.all(group)
	for _, m := range r.members() {
		if m.State == "in" && q.all(m.Name) {
			f.Members, ok = append(f.Members, *r.author(m.Seat, m.Agent)), true
		}
	}
	return
}

// all is true when s has every word.
func (q query) all(s string) bool { return len(q.missing(s)) == 0 }

// missing is the words that s doesn't have.
func (q query) missing(s string) (out [][]rune) {
	rs := folded([]rune(norm.NFC.String(s)))
	for _, w := range q.words {
		if at, _ := (query{words: [][]rune{w}, inside: q.inside}).next(rs, 0); at < 0 {
			out = append(out, w)
		}
	}
	return
}

// files are the names that made a message match: those with every word, or else
// those with a word that the message doesn't say.
func (q query) files(b Body) (names []string) {
	files, _ := b.files()
	if len(files) == 0 {
		return nil
	}
	for _, f := range files {
		if q.all(f.Name) {
			names = append(names, f.Name)
		}
	}
	rest := query{words: q.missing(b.Text), inside: q.inside}
	if len(names) > 0 || len(rest.words) == 0 {
		return
	}
	for _, f := range files {
		if len(rest.missing(f.Name)) < len(rest.words) {
			names = append(names, f.Name)
		}
	}
	return
}

// next finds the first word from a place on.
func (q query) next(rs []rune, from int) (at, end int) {
	for i := from; i < len(rs); i++ {
		if !q.inside && i > 0 && inWord(rs[i-1]) {
			continue
		}
		for _, w := range q.words {
			if len(rs)-i >= len(w) && string(rs[i:i+len(w)]) == string(w) {
				return i, i + len(w)
			}
		}
	}
	return -1, -1
}

// around is the words near the first match, on one line.
func (q query) around(text string) []FoundWords {
	const before, most = 40, 160
	rs := []rune(norm.NFC.String(plain(text)))
	low := folded(rs)
	at, _ := q.next(low, 0)
	if at < 0 { // it is where a link goes, or in a sign that formatting took
		rs = []rune(norm.NFC.String(strings.Join(strings.Fields(text), " ")))
		low = folded(rs)
		at, _ = q.next(low, 0)
	}
	from, to := 0, len(rs)
	if at > before {
		for from = at - before; from < at && rs[from-1] != ' '; from++ {
		}
	}
	if to-from > most {
		for to = from + most; to > max(at+1, from+most-20) && rs[to] != ' '; to-- {
		}
	}
	out, open := []FoundWords{}, ""
	if from > 0 {
		open = "…"
	}
	for i := from; i < to; {
		a, b := q.next(low, i)
		if a < 0 || a >= to {
			open += string(rs[i:to])
			break
		}
		if open += string(rs[i:a]); open != "" {
			out = append(out, FoundWords{Text: open})
		}
		open, i = "", min(b, to)
		out = append(out, FoundWords{string(rs[a:i]), true})
	}
	if to < len(rs) {
		open += "…"
	}
	if open != "" {
		out = append(out, FoundWords{Text: open})
	}
	return out
}

// inWord says what the index takes for part of a word.
func inWord(r rune) bool { return unicode.In(r, unicode.L, unicode.N, unicode.M, unicode.Co) }

// folded is the same letters without case or accents, one for one.
func folded(rs []rune) []rune {
	out := make([]rune, len(rs))
	for i, r := range rs {
		if r >= 0x80 && !unicode.In(r, unspaced...) && !unicode.Is(unicode.Hangul, r) {
			r = []rune(norm.NFD.String(string(r)))[0]
		}
		out[i] = unicode.ToLower(r)
	}
	return out
}

var formatting = []struct {
	is *regexp.Regexp
	to string
}{
	{regexp.MustCompile("(?m)^\\s*```.*$"), ""},
	{regexp.MustCompile(`!?\[([^\]\n]*)\]\([^)\s]*\)`), "$1"},
	{regexp.MustCompile(`(?m)^\s*(#{1,6}|[-*+>])\s+`), ""},
	{regexp.MustCompile("\\*\\*|~~|`"), ""},
	{regexp.MustCompile(`\*(\S[^*\n]*)\*`), "$1"},
}

// plain is a message without the signs that format it, on one line.
func plain(text string) string {
	for _, f := range formatting {
		text = f.is.ReplaceAllString(text, f.to)
	}
	return strings.Join(strings.Fields(text), " ")
}
