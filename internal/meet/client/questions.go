package client

import (
	"context"
	"database/sql"
	"encoding/json"
	"fmt"
	"math"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"unicode/utf8"
)

// A question is a message with a card on it. The card is one more sealed field,
// and the message's text says the same in words, for a version that doesn't know
// it. Everything else a message can do, it does as well.
//
// An answer, and closing the question, travel as a reaction without an emoji.
// Versions before this one pass over such an entry, where one of a new kind would
// show that they need an update, once for each answer. Like a reaction it is
// nothing to read and leaves the chat where it was. It wakes only an agent that
// asked.

const (
	maxTitle    = 300 // characters in the line that asks
	maxChoices  = 20
	maxParts    = 10      // questions on one card
	fileScheme  = "file:" // what a picture among the words points at, then the file's ID
	maxAskBytes = 128 << 10
)

// card is a question as it travels. With Parts it is several, which are answered
// together: the card itself then has only what goes for all of them. A body has
// a list of cards with one in it.
type card struct {
	Title     string   `json:"title"`
	Body      string   `json:"body,omitempty"`
	Choices   []option `json:"choices,omitempty"`
	Several   bool     `json:"several,omitempty"`
	For       []Ref    `json:"for,omitempty"` // or everyone
	Otherwise string   `json:"otherwise,omitempty"`
	Parts     []card   `json:"parts,omitempty"`
}

type option struct {
	Text      string `json:"text"`
	About     string `json:"about,omitempty"`
	File      string `json:"file,omitempty"` // the ID of one of the message's files
	Suggested bool   `json:"suggested,omitempty"`
}

// given is all that one member answers. The last one holds.
type given struct {
	Choices []int  `json:"choices,omitempty"` // from 0
	Text    string `json:"text,omitempty"`
	Pass    bool   `json:"pass,omitempty"`
	// Each is what they answer to the parts of a card that has several, in their
	// order. Text is then about the whole of it.
	Each []given `json:"each,omitempty"`
}

func (g given) none() bool { return len(g.Choices) == 0 && g.Text == "" && !g.Pass && len(g.Each) == 0 }

// said is Each as people and the command count, without the parts left open.
func (g given) said() (out []Said) {
	for i, x := range g.Each {
		if !x.none() {
			out = append(out, Said{Question: i + 1, Choices: x.numbers(), Text: x.Text})
		}
	}
	return out
}

// numbers are its choices as people and the command count them, from 1.
func (g given) numbers() (out []int) {
	for _, i := range g.Choices {
		out = append(out, i+1)
	}
	return out
}

func (g given) same(o given) bool {
	return slices.Equal(g.Choices, o.Choices) && g.Text == o.Text && g.Pass == o.Pass && slices.EqualFunc(g.Each, o.Each, given.same)
}

// Question is a card as someone sees it.
type Question struct {
	Title string `json:"title"`
	// Body is Markdown. A picture among the words, ![words](file:ID), is the one of
	// the message's files with that ID.
	Body    string   `json:"body,omitempty"`
	Choices []Choice `json:"choices,omitempty"`
	Several bool     `json:"several,omitempty"`
	// For is who is asked, or nobody when it is everyone. Asked is how many that
	// is, and Answered how many of them have.
	For       []Author `json:"for,omitempty"`
	Asked     int      `json:"asked"`
	Answered  int      `json:"answered"`
	Otherwise string   `json:"otherwise,omitempty"` // what happens if nobody answers
	Answers   []Answer `json:"answers,omitempty"`   // the first to answer first
	Mine      *Answer  `json:"mine,omitempty"`      // the answer of whoever looks
	// Waiting means that it asks whoever looks, and they have yet to answer.
	Waiting  bool     `json:"waiting,omitempty"`
	Pending  bool     `json:"pending,omitempty"`   // something here has still to be sent
	CanClose bool     `json:"can_close,omitempty"` // whoever looks asked it, or their agent did
	Closed   *Closing `json:"closed,omitempty"`
	// Questions are the parts of a card that asks several things. Title and Body
	// are then about all of them, and there are no Choices beside theirs.
	Questions []Part `json:"questions,omitempty"`
}

// Part is one of several questions on a card.
type Part struct {
	Title   string   `json:"title"`
	Body    string   `json:"body,omitempty"`
	Choices []Choice `json:"choices,omitempty"`
	Several bool     `json:"several,omitempty"`
}

// Said is what someone answered to one of several, or how that one ended.
type Said struct {
	Question int    `json:"question"`          // from 1
	Choices  []int  `json:"choices,omitempty"` // from 1
	Text     string `json:"text,omitempty"`
}

// Choice is one of the choices. Text and About are Markdown on one line and more.
type Choice struct {
	Text      string   `json:"text"`
	About     string   `json:"about,omitempty"`
	File      string   `json:"file,omitempty"` // the ID of one of the message's files
	Suggested bool     `json:"suggested,omitempty"`
	By        []Author `json:"by,omitempty"` // who chose it
}

// Answer is what one member said to it.
type Answer struct {
	From    Author `json:"from"`
	Choices []int  `json:"choices,omitempty"` // from 1, as --choice takes them
	Text    string `json:"text,omitempty"`
	Pass    bool   `json:"pass,omitempty"`
	Each    []Said `json:"each,omitempty"` // to several questions. Text is then about all of them
	At      int64  `json:"at"`
}

// Closing is how a question ended.
type Closing struct {
	By      Author `json:"by"`
	Choices []int  `json:"choices,omitempty"` // from 1
	Text    string `json:"text,omitempty"`
	Each    []Said `json:"each,omitempty"`
	At      int64  `json:"at"`
}

// question is the card of a message, or nil when it has none or one that only a
// later version can show. Then its text says it.
func (b Body) question() *card {
	var qs []card
	if len(b.Questions) == 0 || json.Unmarshal(b.Questions, &qs) != nil || len(qs) != 1 {
		return nil
	}
	q := qs[0]
	if len(q.Parts) > maxParts || len(q.Parts) > 0 && len(q.Choices) > 0 {
		return nil
	}
	for _, x := range append([]card{q}, q.Parts...) {
		if strings.TrimSpace(x.Title) == "" || len(x.Choices) > maxChoices {
			return nil
		}
	}
	return &q
}

// whole says whether an answer leaves nothing open.
func (q *card) whole(g given) bool {
	return !g.none() && (g.Pass || g.Text != "" || len(q.Parts) == 0 || !slices.ContainsFunc(g.Each, given.none))
}

// fits takes out what a question has no place for, also from what others wrote.
func (q *card) fits(g given) given {
	var at []int
	for _, i := range g.Choices {
		if i >= 0 && i < len(q.Choices) && !slices.Contains(at, i) && (q.Several || len(at) == 0) {
			at = append(at, i)
		}
	}
	slices.Sort(at)
	g.Choices, g.Text = at, strings.TrimSpace(g.Text)
	if len(g.Text) > maxText {
		g.Text = ""
	}
	each := make([]given, len(q.Parts))
	some := false
	for i := range q.Parts {
		if i < len(g.Each) {
			x := q.Parts[i].fits(given{Choices: g.Each[i].Choices, Text: g.Each[i].Text})
			each[i], some = x, some || !x.none()
		}
	}
	if g.Each = nil; some {
		g.Each = each
	}
	g.Pass = g.Pass && len(at) == 0 && g.Text == "" && !some
	return g
}

// answered is where a question stands.
type answered struct {
	q         *card
	who       []Ref // the first to answer first
	what      map[Ref]given
	at        map[Ref]int64
	closed    *given
	by        Ref
	when      int64
	closedPos int64 // position of the accepted closing, once delivered
	waiting   bool  // something here has yet to be sent
}

// standing works that out from the entries about it, in the log's order, with this
// installation's own still on their way out last.
func (q *card) standing(tx *sql.Tx, chat, id string, asker Ref) (*answered, error) {
	rows, err := tx.Query(`SELECT seat, agent, body, at, pos IS NULL AND was_pos=0, COALESCE(pos,0) FROM entries WHERE chat=? AND reply_to=? AND kind='react' AND failed=''
		ORDER BY pos IS NULL, pos, was_pos=0, was_pos, rowid`, chat, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	s := &answered{q: q, what: map[Ref]given{}, at: map[Ref]int64{}}
	for rows.Next() {
		var who Ref
		var body string
		var at, pos int64
		var unsent bool
		if err := rows.Scan(&who.Seat, &who.Agent, &body, &at, &unsent, &pos); err != nil {
			return nil, err
		}
		var b Body
		if json.Unmarshal([]byte(body), &b) != nil || b.Emoji != "" || b.Answer == nil && b.Closes == nil {
			continue
		}
		if s.closed != nil {
			break // what came after it was closed is too late
		}
		s.waiting = s.waiting || unsent
		if b.Closes != nil {
			if who != asker && (who.Seat != asker.Seat || who.Agent != "") {
				continue
			}
			g := q.fits(*b.Closes)
			s.closed, s.by, s.when, s.closedPos = &g, who, at, pos
			continue
		}
		g := q.fits(*b.Answer)
		if g.none() {
			s.who = slices.DeleteFunc(s.who, func(x Ref) bool { return x == who })
			delete(s.what, who)
			continue
		}
		if _, there := s.what[who]; !there {
			s.who = append(s.who, who)
		}
		s.what[who], s.at[who] = g, at
	}
	return s, rows.Err()
}

// asks lists who a question asks: those it names who are still here, or every
// person here but the one who asked.
func (r *roster) asks(q *card, asker Ref) (out []Ref) {
	for _, m := range r.members() {
		if ref := (Ref{Seat: m.Seat, Agent: m.Agent}); m.State == "in" && ref != asker && (slices.Contains(q.For, ref) || len(q.For) == 0 && m.Agent == "") {
			out = append(out, ref)
		}
	}
	return out
}

// waits says whether a question still asks someone who hasn't answered.
func (s *answered) waits(tx *sql.Tx, chat, id string, who Ref) bool {
	if s.closed != nil || s.q.whole(s.what[who]) {
		return false
	}
	return !s.spoke(tx, chat, id, who)
}

// spoke says whether someone replied under a question before it was closed. That
// is an answer, too.
func (s *answered) spoke(tx *sql.Tx, chat, id string, who Ref) (yes bool) {
	until := int64(math.MaxInt64)
	if s.closed != nil {
		until = s.when
	}
	tx.QueryRow(`SELECT EXISTS (SELECT 1 FROM entries WHERE chat=? AND kind='message' AND (reply_to=? OR thread=?) AND id<>? AND seat=? AND agent=? AND at<=?)`,
		chat, id, id, id, who.Seat, who.Agent, until).Scan(&yes)
	return
}

// inWords is the answer someone gives with a text, if a message is a question that
// waits for them. It keeps what they said to a part of it.
func (c *Client) inWords(tx *sql.Tx, ch *chatRow, who, message, text string) (*given, error) {
	e, err := scanEntry(tx.QueryRow(`SELECT `+entryCols+` FROM entries WHERE chat=? AND id=? AND `+hasQuestionSQL, ch.ID, message))
	if err == sql.ErrNoRows {
		return nil, nil
	} else if err != nil {
		return nil, err
	}
	q := e.said().question()
	if q == nil {
		return nil, nil
	}
	asker, me := Ref{Seat: e.seat, Agent: e.agent}, Ref{Seat: ch.Seat, Agent: who}
	s, err := q.standing(tx, ch.ID, message, asker)
	if err != nil {
		return nil, err
	}
	r, err := c.loadRoster(tx, ch)
	if err != nil || !slices.Contains(r.asks(q, asker), me) || !s.waits(tx, ch.ID, message, me) {
		return nil, err
	}
	g := s.what[me]
	g.Text = strings.TrimSpace(text)
	return &g, nil
}

// question puts the card on a message.
func (r *roster) question(tx *sql.Tx, m *Message, e entryRow, b Body) {
	q := b.question()
	if q == nil {
		return
	}
	asker, me := Ref{Seat: e.seat, Agent: e.agent}, Ref{Seat: r.ch.Seat, Agent: r.asking}
	s, err := q.standing(tx, r.ch.ID, m.ID, asker)
	if err != nil {
		r.err = err
		return
	}
	// The file's name for front ends is not the one it travels under.
	shown := map[string]string{}
	files, _ := b.files()
	for _, a := range files {
		shown[a.ID] = a.refer().ref
	}
	placed := map[string]bool{}
	part := func(q *card) Part {
		p := Part{Title: q.Title, Several: q.Several}
		p.Body = pointed(q.Body, func(id string) string { return shown[id] })
		for _, o := range q.Choices {
			p.Choices = append(p.Choices, Choice{Text: o.Text, About: o.About, File: shown[o.File], Suggested: o.Suggested})
			placed[shown[o.File]] = true
		}
		for _, at := range pictureIn.FindAllStringSubmatch(withoutFences(p.Body), -1) {
			placed[strings.TrimPrefix(at[2], fileScheme)] = true
		}
		return p
	}
	first := part(q)
	v := &Question{Title: first.Title, Body: first.Body, Choices: first.Choices, Several: first.Several, Otherwise: q.Otherwise, Pending: s.waiting}
	for i := range q.Parts {
		v.Questions = append(v.Questions, part(&q.Parts[i]))
	}
	for i, f := range m.Files {
		m.Files[i].Placed = placed[f.ID]
	}
	for _, who := range q.For {
		v.For = append(v.For, *r.author(who.Seat, who.Agent))
	}
	whom := r.asks(q, asker)
	v.Asked = len(whom)
	for _, who := range whom {
		if q.whole(s.what[who]) || s.spoke(tx, r.ch.ID, m.ID, who) {
			v.Answered++
		}
	}
	for _, who := range s.who {
		g, from := s.what[who], *r.author(who.Seat, who.Agent)
		a := Answer{From: from, Choices: g.numbers(), Text: g.Text, Pass: g.Pass, Each: g.said(), At: s.at[who]}
		v.Answers = append(v.Answers, a)
		if who == me {
			v.Mine = &a
		}
		for _, i := range g.Choices {
			v.Choices[i].By = append(v.Choices[i].By, from)
		}
		for n, x := range g.Each {
			for _, i := range x.Choices {
				o := &v.Questions[n].Choices[i]
				o.By = append(o.By, from)
			}
		}
	}
	if s.closed != nil {
		v.Closed = &Closing{By: *r.author(s.by.Seat, s.by.Agent), Choices: s.closed.numbers(), Text: s.closed.Text, Each: s.closed.said(), At: s.when}
	} else {
		v.CanClose = me == asker || me.Seat == asker.Seat && me.Agent == ""
		v.Waiting = r.ch.State == Active && slices.Contains(whom, me) && s.waits(tx, r.ch.ID, m.ID, me)
	}
	m.Question = v
}

// Asks is a question that waits for someone, for the list of chats.
type Asks struct {
	Message string `json:"message"`
	Pos     int64  `json:"pos,omitempty"`
	Thread  string `json:"thread,omitempty"` // the thread it is in, if the chat doesn't show it
	Title   string `json:"title"`
	From    Author `json:"from"`
	Count   int    `json:"count"` // how many wait
}

// hasQuestionSQL finds the messages with a card. Its index has the same words.
const hasQuestionSQL = `kind='message' AND instr(body,'"questions":')>0`

// halfReadSQL finds what an earlier version stored of an answer: a reaction that
// says nothing. It kept the entry as it came, so reopen can look again.
const halfReadSQL = `kind='react' AND wire<>'' AND instr(body,'"emoji":')=0 AND instr(body,'"answer":')=0 AND instr(body,'"closes":')=0`

// questionsReadConfig is there once the messages from before cards were looked at.
const questionsReadConfig = "cards_read"

const questionSchema = `
CREATE INDEX IF NOT EXISTS entries_questions ON entries(chat, pos) WHERE ` + hasQuestionSQL + `;
CREATE INDEX IF NOT EXISTS entries_half_read ON entries(chat) WHERE ` + halfReadSQL + `;
`

// eachQuestion visits the cards in the chat and its threads, newest question first.
func eachQuestion(tx *sql.Tx, chat string, each func(e entryRow, q *card, s *answered)) error {
	rows, err := tx.Query(`SELECT `+entryCols+` FROM entries WHERE chat=? AND `+hasQuestionSQL+` ORDER BY pos IS NULL DESC, pos DESC, rowid DESC`, chat)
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
	if err := rows.Err(); err != nil {
		return err
	}
	for _, e := range es {
		q := e.said().question()
		if q == nil || e.failed != "" {
			continue
		}
		s, err := q.standing(tx, chat, e.id, Ref{Seat: e.seat, Agent: e.agent})
		if err != nil {
			return err
		}
		each(e, q, s)
	}
	return nil
}

func (r *roster) openQuestions(tx *sql.Tx, each func(e entryRow, q *card, s *answered)) error {
	return eachQuestion(tx, r.ch.ID, func(e entryRow, q *card, s *answered) {
		if s.closed == nil {
			each(e, q, s)
		}
	})
}

// waitsFor is the newest question that waits for a member, and how many do.
func (r *roster) waitsFor(tx *sql.Tx, who string) (a *Asks, err error) {
	me := Ref{Seat: r.ch.Seat, Agent: who}
	err = r.openQuestions(tx, func(e entryRow, q *card, s *answered) {
		asker := Ref{Seat: e.seat, Agent: e.agent}
		if !slices.Contains(r.asks(q, asker), me) || !s.waits(tx, r.ch.ID, e.id, me) {
			return
		}
		if a == nil {
			a = &Asks{Message: e.id, Pos: e.pos.Int64, Title: q.Title, From: *r.author(e.seat, e.agent)}
			if !e.inChat {
				a.Thread = e.said().Thread
			}
		}
		a.Count++
	})
	return a, err
}

// OpenQuestion is one that isn't closed, in any chat.
type OpenQuestion struct {
	Chat    string  `json:"chat"`
	Title   string  `json:"title"` // of the chat
	Message Message `json:"message"`
}

// Questions lists those that wait for a member, and those they asked, in one chat
// or in all.
func (c *Client) Questions(ref, as string) (forYou, yours []OpenQuestion, err error) {
	chats, err := c.Store.Chats()
	if err != nil {
		return nil, nil, err
	}
	if ref != "" {
		ch, err := c.Find(ref)
		if err != nil {
			return nil, nil, err
		}
		chats = []*chatRow{ch}
	}
	forYou, yours = []OpenQuestion{}, []OpenQuestion{}
	err = c.Store.View(func(tx *sql.Tx) error {
		for _, ch := range chats {
			if ch.State != Active {
				continue
			}
			who, err := actor(tx, ch, as)
			if err != nil {
				if ref != "" {
					return err
				}
				continue // this one isn't in that chat
			}
			r, err := c.loadRoster(tx, ch)
			if err != nil {
				return err
			}
			r.asking = who
			err = r.openQuestions(tx, func(e entryRow, q *card, s *answered) {
				m := r.message(tx, e)
				if m.Question == nil {
					return
				}
				one := OpenQuestion{ch.ID, r.displayTitle(), m}
				if e.seat == ch.Seat && e.agent == who {
					yours = append(yours, one)
				} else if m.Question.Waiting {
					forYou = append(forYou, one)
				}
			})
			if err != nil {
				return err
			}
		}
		return nil
	})
	return forYou, yours, err
}

// Ask is a question to be asked. Pictures are the paths of files on this computer.
type Ask struct {
	Title     string      `json:"title"`
	Body      string      `json:"body,omitempty"` // Markdown, where ![words](PATH) is a picture
	Choices   []AskChoice `json:"choices,omitempty"`
	Several   bool        `json:"several,omitempty"`
	To        []string    `json:"to,omitempty"` // names of people and agents, or everyone
	Otherwise string      `json:"otherwise,omitempty"`
	// Questions are several on one card, each with a Title, Body, Choices and
	// Several of its own.
	Questions []Ask `json:"questions,omitempty"`
}

type AskChoice struct {
	Text      string `json:"text"`
	About     string `json:"about,omitempty"`
	Picture   string `json:"picture,omitempty"`
	Suggested bool   `json:"suggested,omitempty"`
}

var (
	pictureIn   = regexp.MustCompile(`!\[([^\]\n]*)\]\((<[^>\n]+>|[^)\n]+)\)`)
	choiceLine  = regexp.MustCompile(`^[-*+] \[[ xX]?\](?:\s+(.*))?$`)
	headingLine = regexp.MustCompile(`^#{1,6}\s+(.+?)\s*#*$`)
	severalAt   = regexp.MustCompile(`(?i)\s*\((?:choose )?several\)$`)
	suggestedAt = regexp.MustCompile(`(?i)\s*\((?:suggested|recommended)\)(\W*)$`)
	otherwiseAt = regexp.MustCompile(`(?i)^if (?:nobody|no one|no-one|you don[’']t|none of you) answers?:\s*(.*)$`)
)

// ReadQuestion reads a question as people and agents write one: a heading that
// asks, words, a list of choices with [ ] in front, and what happens otherwise.
// Under a heading for all of them, ## begins each of several.
func ReadQuestion(text string) (*Ask, error) {
	parts := []string{""}
	outsideFences(strings.ReplaceAll(strings.TrimSpace(text), "\r\n", "\n"), nil, func(line string, code bool) {
		if !code && strings.HasPrefix(line, "## ") {
			parts = append(parts, "")
		}
		parts[len(parts)-1] += line + "\n"
	})
	q, err := readOne(parts[0])
	if err != nil || len(parts) == 1 {
		return q, err
	}
	bad := func(s string) (*Ask, error) { return nil, fail("bad_question", s+" Nothing was sent.") }
	switch {
	case len(parts) == 2:
		return bad("## begins one of several questions, and there is only one. Ask it in the first line with #, or use ### for a heading among the words.")
	case len(q.Choices) > 0 || q.Several:
		return bad("The first heading is about all the questions. Put the choices under a ## that asks.")
	case q.Otherwise != "":
		return bad("What happens if nobody answers goes at the very end, for all the questions.")
	}
	for i, text := range parts[1:] {
		x, err := readOne(text)
		if err != nil {
			return nil, err
		}
		if x.Otherwise != "" && i < len(parts)-2 {
			return bad("What happens if nobody answers goes at the very end, for all the questions.")
		}
		q.Otherwise, x.Otherwise = x.Otherwise, ""
		q.Questions = append(q.Questions, *x)
	}
	return q, nil
}

func readOne(text string) (*Ask, error) {
	bad := func(format string, args ...any) (*Ask, error) {
		return nil, fail("bad_question", fmt.Sprintf(format, args...)+" Nothing was sent.")
	}
	q := &Ask{}
	var body, otherwise []string
	fence, after := "", false
	about := func(line string) error {
		o := &q.Choices[len(q.Choices)-1]
		rest, picture, more := takePicture(line)
		if more || picture != "" && o.Picture != "" {
			return fail("bad_question", "A choice has one picture. Put others among the words above the choices. Nothing was sent.")
		}
		if picture != "" {
			o.Picture = picture
		}
		o.About = strings.TrimLeft(o.About+"\n"+rest, "\n")
		return nil
	}
	for n, line := range strings.Split(strings.ReplaceAll(strings.TrimSpace(text), "\r\n", "\n"), "\n") {
		if n == 0 {
			h := headingLine.FindStringSubmatch(line)
			if h == nil {
				return bad("Begin with # and the question on one line.")
			}
			q.Title = severalAt.ReplaceAllString(h[1], "")
			q.Several = q.Title != h[1]
			continue
		}
		bare := strings.TrimSpace(line)
		if mark := bare[:ticks(bare)]; len(mark) >= 3 && (fence == "" || len(mark) >= len(fence) && bare == mark) {
			if fence == "" {
				fence = mark
			} else {
				fence = ""
			}
		} else if fence == "" {
			if m := choiceLine.FindStringSubmatch(line); m != nil && !after {
				rest, picture, more := takePicture(m[1])
				if more {
					return bad("A choice has one picture. Put others among the words above the choices.")
				}
				o := AskChoice{Text: rest, Picture: picture}
				if at := suggestedAt.FindStringSubmatchIndex(o.Text); at != nil {
					o.Text, o.Suggested = strings.TrimSpace(o.Text[:at[0]]+o.Text[at[2]:at[3]]), true
				}
				q.Choices = append(q.Choices, o)
				continue
			}
			if m := otherwiseAt.FindStringSubmatch(bare); m != nil && line == strings.TrimLeft(line, " \t") {
				after, otherwise = true, append(otherwise, m[1])
				continue
			}
		}
		switch {
		case after:
			otherwise = append(otherwise, line)
		case len(q.Choices) == 0:
			body = append(body, line)
		case bare == "" || line != strings.TrimLeft(line, " \t") || fence != "":
			if err := about(strings.TrimPrefix(strings.TrimPrefix(line, "\t"), "  ")); err != nil {
				return nil, err
			}
		default:
			return bad("“%s” comes after the choices. Indent it to say it about the last one, or put it above them.", excerpt(bare))
		}
	}
	for i := range q.Choices {
		q.Choices[i].About = strings.TrimSpace(q.Choices[i].About)
	}
	q.Body, q.Otherwise = strings.TrimSpace(strings.Join(body, "\n")), strings.TrimSpace(strings.Join(otherwise, "\n"))
	return q, nil
}

// takePicture takes a picture out of a line. more means there is a second one.
func takePicture(line string) (rest, picture string, more bool) {
	at := pictureIn.FindAllStringSubmatchIndex(line, 2)
	if len(at) == 0 {
		return strings.TrimSpace(line), "", false
	}
	path := strings.Trim(line[at[0][4]:at[0][5]], "<>")
	return strings.TrimSpace(strings.TrimSpace(line[:at[0][0]]) + " " + strings.TrimSpace(line[at[0][1]:])), path, len(at) > 1
}

// check says what is wrong with a question before anything is read or sent.
func (q *Ask) check() error { return q.checkAs("") }

func (q *Ask) checkAs(which string) error {
	bad := func(s string) error { return fail("bad_question", which+s+" Nothing was sent.") }
	q.Title = strings.Join(strings.Fields(q.Title), " ")
	size, suggested := len(q.Title)+len(q.Body)+len(q.Otherwise), 0
	switch {
	case q.Title == "":
		return bad("There is no question.")
	case utf8.RuneCountInString(q.Title) > maxTitle:
		return bad(fmt.Sprintf("The line that asks is longer than %d characters. Say the rest under it.", maxTitle))
	case len(q.Choices) > maxChoices:
		return bad(fmt.Sprintf("A question has up to %d choices.", maxChoices))
	case len(q.Questions) > maxParts:
		return bad(fmt.Sprintf("A card has up to %d questions.", maxParts))
	case len(q.Questions) > 0 && q.Several:
		return bad("Say which question takes several choices, with (several) after its ## heading.")
	}
	for i := range q.Questions {
		x := &q.Questions[i]
		if err := x.checkAs(fmt.Sprintf("Question %d: ", i+1)); err != nil {
			return err
		}
		size += len(x.Title) + len(x.Body)
		for _, o := range x.Choices {
			size += len(o.Text) + len(o.About)
		}
	}
	for i, o := range q.Choices {
		o.Text = strings.Join(strings.Fields(o.Text), " ")
		if o.Text == "" {
			return bad(fmt.Sprintf("Choice %d has no words.", i+1))
		}
		if slices.ContainsFunc(q.Choices[:i], func(x AskChoice) bool { return strings.EqualFold(x.Text, o.Text) }) {
			return bad("Two choices say “" + excerpt(o.Text) + "”.")
		}
		if o.Suggested {
			suggested++
		}
		size += len(o.Text) + len(o.About)
		q.Choices[i] = o
	}
	switch {
	case suggested > 1 && !q.Several:
		return bad("Suggest one choice, or let people choose several, with (several) after the heading.")
	case q.Several && len(q.Choices) < 2:
		return bad("There aren't several choices.")
	case size > maxAskBytes:
		return bad("This question is longer than 128 KB. Send the long part as a file.")
	}
	return nil
}

// pictures lists the files a question carries, each once.
func (q *Ask) pictures() (paths []string, err error) {
	add := func(path string) {
		if strings.Contains(path, "://") {
			err = fail("bad_question", "A picture is a file on this computer, not a link. Download "+excerpt(path)+" first. Nothing was sent.")
		} else if !slices.Contains(paths, path) {
			paths = append(paths, path)
		}
	}
	for _, m := range pictureIn.FindAllStringSubmatch(withoutFences(q.Body), -1) {
		add(strings.Trim(m[2], "<>"))
	}
	for _, o := range q.Choices {
		if o.Picture != "" {
			add(o.Picture)
		}
	}
	for i := range q.Questions {
		more, bad := q.Questions[i].pictures()
		if bad != nil {
			return nil, bad
		}
		for _, path := range more {
			add(path)
		}
	}
	return paths, err
}

// atHome is a path with ~ as a shell reads it, which it doesn't inside a text.
func atHome(path string) string {
	if rest, ok := strings.CutPrefix(path, "~/"); ok {
		if home, err := os.UserHomeDir(); err == nil {
			return filepath.Join(home, rest)
		}
	}
	return path
}

// outsideFences changes a text everywhere but in blocks of code. see gets every
// line, and whether it is code.
func outsideFences(text string, change func(string) string, see func(line string, code bool)) string {
	lines := strings.Split(text, "\n")
	fence := 0
	for i, line := range lines {
		bare, code := strings.TrimSpace(line), true
		if n := ticks(bare); n >= 3 && (fence == 0 || n >= fence && n == len(bare)) {
			if fence == 0 {
				fence = n
			} else {
				fence = 0
			}
		} else if code = fence > 0; !code && change != nil {
			lines[i] = change(line)
		}
		if see != nil {
			see(line, code)
		}
	}
	return strings.Join(lines, "\n")
}

func withoutFences(text string) string {
	var out []string
	outsideFences(text, nil, func(line string, code bool) {
		if !code {
			out = append(out, line)
		}
	})
	return strings.Join(out, "\n")
}

// pointed gives each picture among the words another address. One without is left
// out, and its words stay.
func pointed(body string, to func(string) string) string {
	return outsideFences(body, func(line string) string {
		return pictureIn.ReplaceAllStringFunc(line, func(s string) string {
			m := pictureIn.FindStringSubmatch(s)
			if id := to(strings.TrimPrefix(strings.Trim(m[2], "<>"), fileScheme)); id != "" {
				return "![" + m[1] + "](" + fileScheme + id + ")"
			}
			return m[1]
		})
	}, nil)
}

// inWords is the whole question as a message, for a version without cards, for
// search and for agents.
func (q *card) inWords(names []string) string {
	var out strings.Builder
	say := func(q *card, title string) {
		out.WriteString(title)
		if body := strings.TrimSpace(pointed(q.Body, func(string) string { return "" })); body != "" {
			out.WriteString("\n\n" + body)
		}
		for i, o := range q.Choices {
			if i == 0 {
				out.WriteString("\n")
			}
			out.WriteString("\n" + Numbered(i+1, o.Text))
			if o.Suggested {
				out.WriteString(" (suggested)")
			}
			if o.About != "" {
				out.WriteString("\n   " + strings.ReplaceAll(o.About, "\n", "\n   "))
			}
		}
	}
	bold := func(s string) string { return "**" + strings.ReplaceAll(s, "**", "") + "**" }
	say(q, bold(q.Title))
	for i := range q.Parts {
		x := &q.Parts[i]
		title := "\n\n" + bold(fmt.Sprintf("Question %d: %s", i+1, x.Title))
		if x.Several {
			title += " (choose as many as you like)"
		}
		say(x, title)
	}
	var end []string
	if len(names) > 0 {
		end = append(end, "For "+together(names)+".")
	}
	if q.Several {
		end = append(end, "Choose as many as you like.")
	}
	if q.Otherwise != "" {
		end = append(end, "If nobody answers: "+q.Otherwise)
	}
	if len(end) > 0 {
		out.WriteString("\n\n" + strings.Join(end, " "))
	}
	return out.String()
}

// Numbered is a choice with its number in front, unless its own words begin with it.
func Numbered(n int, text string) string {
	number := strconv.Itoa(n)
	if rest, ok := strings.CutPrefix(text, number); ok && (strings.HasPrefix(rest, ". ") || strings.HasPrefix(rest, ") ")) {
		return text
	}
	return number + ". " + text
}

// together is names as people say them.
func together(names []string) string {
	if n := len(names); n > 1 {
		return strings.Join(names[:n-1], ", ") + " and " + names[n-1]
	}
	return strings.Join(names, "")
}

// Ask asks a question in a chat, or in a thread when x says which.
func (c *Client) Ask(ctx context.Context, ref, as string, q Ask, x Extra) (*Message, error) {
	if err := q.check(); err != nil {
		return nil, err
	}
	paths, err := q.pictures()
	if err != nil {
		return nil, err
	}
	x.ask, x.NoPreview, x.Files = &q, true, nil
	for _, p := range paths {
		x.Files = append(x.Files, atHome(p))
	}
	// Whoever is asked may have joined since this installation last heard.
	if ch, err := c.Find(ref); err == nil {
		for _, name := range q.To {
			if c.Store.View(func(tx *sql.Tx) error { _, err := c.named(tx, ch, name); return err }) != nil {
				c.Sync(ctx, ch.ID)
				break
			}
		}
	}
	return c.SendWith(ctx, ref, as, q.Title, x)
}

// named finds whoever has a name in a chat.
func (c *Client) named(tx *sql.Tx, ch *chatRow, name string) (out []Ref, err error) {
	r, err := c.loadRoster(tx, ch)
	if err != nil {
		return nil, err
	}
	want := strings.TrimPrefix(strings.TrimSpace(name), "@")
	for _, m := range r.members() {
		if m.State == "in" && (strings.EqualFold(m.Name, want) || strings.EqualFold(m.Label, want)) {
			out = append(out, Ref{Seat: m.Seat, Agent: m.Agent})
		}
	}
	if len(out) == 0 {
		return nil, fail("no_member", "Nobody called "+want+" is in this chat. Nothing was sent.")
	}
	return out, nil
}

// putQuestion gives a message its card, its words and whom it calls. files are those of
// q.pictures, in the same order.
func (c *Client) putQuestion(tx *sql.Tx, ch *chatRow, who string, q *Ask, files []Attachment, b *Body) error {
	paths, err := q.pictures()
	if err != nil || len(paths) != len(files) {
		return fail("bad_question", "The pictures could not be read. Nothing was sent.")
	}
	id := map[string]string{}
	for i, p := range paths {
		id[p] = files[i].ID
	}
	made := func(q *Ask) card {
		t := card{Title: q.Title, Several: q.Several, Otherwise: q.Otherwise, Body: pointed(q.Body, func(p string) string { return id[p] })}
		for _, o := range q.Choices {
			t.Choices = append(t.Choices, option{Text: o.Text, About: o.About, File: id[o.Picture], Suggested: o.Suggested})
		}
		return t
	}
	t := made(q)
	for i := range q.Questions {
		t.Parts = append(t.Parts, made(&q.Questions[i]))
	}
	var names []string
	for _, name := range q.To {
		if everyone := strings.TrimPrefix(name, "@"); isEveryone(strings.ToLower(everyone)) {
			t.For, names = nil, nil
			break
		}
		refs, err := c.named(tx, ch, name)
		if err != nil {
			return err
		}
		for _, x := range refs {
			if x != (Ref{Seat: ch.Seat, Agent: who}) && !slices.Contains(t.For, x) {
				t.For = append(t.For, x)
			}
		}
		names = append(names, strings.TrimPrefix(name, "@"))
	}
	if len(q.To) > 0 && len(t.For) == 0 && names != nil {
		return fail("bad_question", "You can't ask yourself. Nothing was sent.")
	}
	raw, err := json.Marshal([]card{t})
	if err != nil {
		return err
	}
	b.Questions, b.Text = raw, t.inWords(names)
	b.Mentions, _ = c.mentions(tx, ch, b.Text)
	for _, x := range t.For {
		if !slices.Contains(b.Mentions, x) {
			b.Mentions = append(b.Mentions, x)
		}
	}
	b.Everyone = len(t.For) == 0
	return nil
}

// Given is one's whole answer. An empty one takes back what was said.
type Given struct {
	Choices []int    // from 0
	Picks   []string // more of them, by number from 1 or by their words
	Text    string   // Markdown
	Pass    bool     // has nothing to say to it
	// For one of several questions. Picks have its number in front then, as in
	// 2:1, and so do Words, as in 2:Neither.
	Each  []Said
	Words []string
}

// Answer answers a question, or changes the answer. Saying the same again posts
// nothing.
func (c *Client) Answer(ctx context.Context, ref, as, message string, a Given) (*Message, error) {
	return c.aboutQuestion(ctx, ref, as, message, a, false)
}

// CloseQuestion ends a question for everyone and says how.
func (c *Client) CloseQuestion(ctx context.Context, ref, as, message string, a Given) (*Message, error) {
	return c.aboutQuestion(ctx, ref, as, message, a, true)
}

func (c *Client) aboutQuestion(ctx context.Context, ref, as, message string, a Given, closes bool) (*Message, error) {
	size := len(a.Text)
	for _, x := range a.Each {
		size += len(x.Text)
	}
	for _, x := range a.Words {
		size += len(x)
	}
	if size > maxText {
		return nil, fail("too_long", "This answer is longer than 512 KB.")
	}
	return c.say(ctx, ref, as, message, func(tx *sql.Tx, ch *chatRow, who, id string) (*Body, error) {
		e, err := scanEntry(tx.QueryRow(`SELECT `+entryCols+` FROM entries WHERE chat=? AND id=?`, ch.ID, id))
		if err != nil {
			return nil, err
		}
		q := e.said().question()
		if q == nil {
			return nil, fail("no_question", "That message is not a question. Answer it with send --reply.")
		}
		asker, me := Ref{Seat: e.seat, Agent: e.agent}, Ref{Seat: ch.Seat, Agent: who}
		s, err := q.standing(tx, ch.ID, id, asker)
		if err != nil {
			return nil, err
		}
		if s.closed != nil {
			if closes {
				return nil, nil
			}
			return nil, fail("closed", "This question is closed. Reply to it to say something.")
		}
		said, err := q.read(a)
		if err != nil {
			return nil, err
		}
		g := q.fits(said)
		if closes {
			if me != asker && (me.Seat != asker.Seat || who != "") {
				return nil, fail("not_yours", "Only whoever asked can close a question.")
			}
			g.Pass = false
			return &Body{Kind: "react", Closes: &g}, nil
		}
		if s.what[me].same(g) {
			return nil, nil
		}
		return &Body{Kind: "react", Answer: &g}, nil
	})
}

// read is what someone means with an answer.
func (q *card) read(a Given) (g given, err error) {
	g = given{Text: a.Text, Pass: a.Pass}
	if len(q.Parts) == 0 {
		if len(a.Each)+len(a.Words) > 0 {
			return g, fail("bad_answer", "This card has one question. Answer with --choice N, TEXT or both.")
		}
		g.Choices, err = q.chosen(slices.Clone(a.Choices), a.Picks)
		return g, err
	}
	if len(a.Choices) > 0 {
		return g, fail("bad_answer", fmt.Sprintf("This card has %d questions. Say which one is meant.", len(q.Parts)))
	}
	g.Each = make([]given, len(q.Parts))
	picks := make([][]string, len(q.Parts))
	which := func(s, like string) (int, string, error) {
		n, rest, _ := strings.Cut(s, ":")
		at, err := strconv.Atoi(strings.TrimSpace(n))
		if err != nil || at < 1 || at > len(q.Parts) {
			return 0, "", fail("bad_answer", fmt.Sprintf("This card has %d questions. Put the number of the one you mean in front, as in %s.", len(q.Parts), like))
		}
		return at - 1, strings.TrimSpace(rest), nil
	}
	for _, x := range a.Each {
		if x.Question < 1 || x.Question > len(q.Parts) {
			return g, fail("bad_answer", fmt.Sprintf("This card has %d questions.", len(q.Parts)))
		}
		to := &g.Each[x.Question-1]
		to.Text = x.Text
		for _, n := range x.Choices {
			to.Choices = append(to.Choices, n-1)
		}
	}
	for _, x := range a.Picks {
		n, rest, err := which(x, "--choice 2:1")
		if err != nil {
			return g, err
		}
		picks[n] = append(picks[n], rest)
	}
	for _, x := range a.Words {
		n, rest, err := which(x, "--words '2:Neither'")
		if err != nil {
			return g, err
		}
		g.Each[n].Text = strings.TrimSpace(g.Each[n].Text + "\n\n" + rest)
	}
	for i := range g.Each {
		if g.Each[i].Choices, err = q.Parts[i].chosen(g.Each[i].Choices, picks[i]); err != nil {
			return g, err
		}
	}
	return g, nil
}

// chosen adds picks to the choices someone made, and says what can't be chosen.
func (q *card) chosen(at []int, picks []string) ([]int, error) {
	for _, x := range picks {
		i, err := q.pick(x)
		if err != nil {
			return nil, err
		}
		at = append(at, i)
	}
	if len(at) > 1 && !q.Several {
		return nil, fail("bad_answer", "“"+excerpt(q.Title)+"” takes one choice.")
	}
	for _, i := range at {
		if i < 0 || i >= len(q.Choices) {
			return nil, fail("bad_answer", fmt.Sprintf("“%s” has %d choices.", excerpt(q.Title), len(q.Choices)))
		}
	}
	return at, nil
}

// pick finds a choice by its number, from 1, or by its words.
func (q *card) pick(s string) (int, error) {
	if n, err := strconv.Atoi(s); err == nil && n >= 1 && n <= len(q.Choices) {
		return n - 1, nil
	}
	at := -1
	for i, o := range q.Choices {
		if strings.EqualFold(o.Text, s) {
			return i, nil
		}
		if len(s) > 0 && len(o.Text) >= len(s) && strings.EqualFold(o.Text[:len(s)], s) {
			if at >= 0 {
				return 0, fail("bad_answer", "More than one choice begins with “"+s+"”. Give its number.")
			}
			at = i
		}
	}
	if at < 0 {
		return 0, fail("bad_answer", "There is no choice “"+s+"”. Give its number, from 1.")
	}
	return at, nil
}

// answersTo lists the questions of an agent that someone else answered after a
// position, for its wake.
func (r *roster) answersTo(tx *sql.Tx, who string, from, to, old int64) (out []entryRow, err error) {
	rows, err := tx.Query(`SELECT DISTINCT q.id FROM entries a JOIN entries q ON q.chat=a.chat AND q.id=a.reply_to
		WHERE a.chat=?1 AND a.kind='react' AND a.pos>?2 AND a.pos<=?3 AND NOT (a.was_pos>0 AND a.was_pos<=?4) AND instr(a.body,'"answer":')>0
		AND q.kind='message' AND q.seat=?5 AND q.agent=?6 AND NOT (a.seat=q.seat AND a.agent=q.agent) ORDER BY q.pos`, r.ch.ID, from, to, old, r.ch.Seat, who)
	if err != nil {
		return nil, err
	}
	var ids []string
	for rows.Next() {
		var id string
		rows.Scan(&id)
		ids = append(ids, id)
	}
	rows.Close()
	for _, id := range ids {
		e, err := scanEntry(tx.QueryRow(`SELECT `+entryCols+` FROM entries WHERE chat=? AND id=?`, r.ch.ID, id))
		if err != nil {
			return nil, err
		}
		q := e.said().question()
		if q == nil {
			continue
		}
		s, err := q.standing(tx, r.ch.ID, id, Ref{Seat: e.seat, Agent: e.agent})
		if err != nil {
			return nil, err
		}
		if s.closed == nil {
			out = append(out, e)
		}
	}
	return out, nil
}
