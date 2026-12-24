package client

import (
	"context"
	"database/sql"
	"encoding/json"
	"regexp"
	"strings"
	"unicode"

	"golang.org/x/text/unicode/norm"
)

// Search looks only at what is on this computer. What someone looks for never
// leaves it.
//
// said is SQLite's own index of the words in every message. It holds which
// words are where and no copy of the messages. Triggers keep it, so it is right
// whichever version of Hilltop writes a message or deletes a chat. It finds
// messages by rowid, which nothing here ever changes. VACUUM would.
const searchSchema = `
CREATE VIRTUAL TABLE said USING fts5(words, content='', contentless_delete=1, detail=none, tokenize='unicode61 remove_diacritics 2 categories ''L* M* N* Co''');
INSERT INTO said(rowid, words) SELECT rowid, json_extract(body, '$.text') FROM entries NOT INDEXED WHERE kind='message' AND json_valid(body);
CREATE TRIGGER said_new AFTER INSERT ON entries WHEN new.kind='message' AND json_valid(new.body) BEGIN
  INSERT INTO said(rowid, words) VALUES(new.rowid, json_extract(new.body, '$.text')); END;
CREATE TRIGGER said_gone AFTER DELETE ON entries WHEN old.kind='message' BEGIN
  DELETE FROM said WHERE rowid=old.rowid; END;
CREATE TRIGGER said_changed AFTER UPDATE OF kind, body ON entries WHEN old.kind<>new.kind OR old.body<>new.body BEGIN
  DELETE FROM said WHERE rowid=old.rowid;
  INSERT INTO said(rowid, words) SELECT new.rowid, json_extract(new.body, '$.text') WHERE new.kind='message' AND json_valid(new.body); END;
`

// indexWords makes the index the first time, from everything already here.
func indexWords(tx *sql.Tx) error {
	var have bool
	if err := tx.QueryRow(`SELECT EXISTS (SELECT 1 FROM sqlite_master WHERE name='said')`).Scan(&have); err != nil || have {
		return err
	}
	_, err := tx.Exec(searchSchema)
	return err
}

// Found is what a search found.
type Found struct {
	Chats    []FoundChat    `json:"chats"`
	Messages []FoundMessage `json:"messages"` // newest first
	More     bool           `json:"more"`     // there are older ones: ask for more, or for something closer
}

// FoundChat is a chat whose title matches, or someone in it does.
type FoundChat struct {
	Chat    string   `json:"chat"`
	Title   string   `json:"title"`
	Members []Author `json:"members,omitempty"` // those who match
}

type FoundMessage struct {
	Chat   string  `json:"chat"`
	Title  string  `json:"title"`
	ID     string  `json:"id"`
	Pos    int64   `json:"pos,omitempty"`
	At     int64   `json:"at"`
	From   *Author `json:"from"`
	Thread string  `json:"thread,omitempty"`
	InChat bool    `json:"in_chat"`
	// Words are those around the first match, in order. Together they are one line.
	Words []FoundWords `json:"words"`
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
	out := &Found{Chats: []FoundChat{}, Messages: []FoundMessage{}}
	return out, c.Store.View(func(tx *sql.Tx) error {
		rosters, ids := map[string]*roster{}, []string{}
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
			if found, ok := q.chat(r); ok {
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
			var b Body
			json.Unmarshal([]byte(e.body), &b)
			r := rosters[chat]
			out.Messages = append(out.Messages, FoundMessage{Chat: chat, Title: r.displayTitle(), ID: e.id, Pos: max(e.pos.Int64, 0), At: e.at,
				From: r.author(e.seat, e.agent), Thread: e.thread, InChat: e.inChat, Words: q.around(b.Text)})
		}
		return rows.Err()
	})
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
		where, args := `entries WHERE kind='message'`, []any{}
		for _, w := range q.typed {
			where, args = where+` AND instr(lower(json_extract(body, '$.text')), lower(?))>0`, append(args, w)
		}
		return where, args
	}
	var match []string
	for _, w := range q.words {
		match = append(match, `"`+string(w)+`"*`)
	}
	return `said JOIN entries ON entries.rowid=said.rowid WHERE said MATCH ?`, []any{strings.Join(match, " ")}
}

func (q query) chat(r *roster) (f FoundChat, ok bool) {
	f.Chat, f.Title = r.ch.ID, r.displayTitle()
	ok = q.all(f.Title)
	for _, m := range r.members() {
		if m.State == "in" && q.all(m.Name) {
			f.Members, ok = append(f.Members, *r.author(m.Seat, m.Agent)), true
		}
	}
	return
}

// all is true when s has every word.
func (q query) all(s string) bool {
	rs := folded([]rune(norm.NFC.String(s)))
	for _, w := range q.words {
		if at, _ := (query{words: [][]rune{w}, inside: q.inside}).next(rs, 0); at < 0 {
			return false
		}
	}
	return true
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
