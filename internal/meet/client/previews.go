package client

import (
	"context"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/marcus/hilltop/internal/meet/linkcard"
	"github.com/marcus/hilltop/internal/meet/picture"
)

// A message with a link in it can carry a preview of the page. Whoever sends the
// message has it made, once, and it travels sealed inside the message, picture
// and all. Nobody who reads it asks the site anything until they open the link
// or press play, so the site never learns who is in the chat.

// linkCard is a preview as a message carries it. Only members can read it.
type linkCard struct {
	URL     string `json:"url"` // the link as the message has it
	Title   string `json:"title,omitempty"`
	Text    string `json:"text,omitempty"`
	Picture []byte `json:"picture,omitempty"`
	Width   int    `json:"width,omitempty"`
	Height  int    `json:"height,omitempty"`
	Video   string `json:"video,omitempty"` // a file that a video player can play
}

// LinkPreview is a preview as every front end sees it.
type LinkPreview struct {
	URL     string       `json:"url"`
	Host    string       `json:"host,omitempty"` // where the link really goes
	Title   string       `json:"title,omitempty"`
	Text    string       `json:"text,omitempty"`
	Picture *LinkPicture `json:"picture,omitempty"`
	// Video is a file to play, and Player a page that plays it, for a site whose
	// videos need its own. Either asks the site, so only once someone presses play.
	Video  string `json:"video,omitempty"`
	Player string `json:"player,omitempty"`
}

// LinkPicture is the picture of one. `fetch --preview` with its ID gives a copy to
// draw, as for any other picture.
type LinkPicture struct {
	ID     string `json:"id"`
	Width  int    `json:"width"`
	Height int    `json:"height"`
	Path   string `json:"path,omitempty"` // of one that hasn't been sent
}

const (
	// How long words wait for their preview before they go without one.
	previewWait = 2 * time.Second
	// How long the outbox holds them if whoever was making it is gone by then.
	previewHold = previewWait + time.Second
	// A preview someone has just seen in the message box is the one that is sent.
	previewLife = time.Hour
	// A site that had none is asked again sooner.
	noPreviewLife = 5 * time.Minute
	// How many links of one message are looked at to find one with a preview.
	previewLinks = 3
	maxEntry     = 1<<20 - 1<<10 // what a server takes, less what sealing adds
)

const previewSchema = `
CREATE TABLE IF NOT EXISTS previews(url TEXT PRIMARY KEY, at INTEGER NOT NULL, card TEXT NOT NULL);
`

var linkIn = regexp.MustCompile("(?i)(https?://|www\\.)[^\\s<>\\[\\]\"`|\\\\^{}]+")

// links are the web addresses in a message, each once, leaving out what is code.
func links(text string) (out []string) {
	if !strings.Contains(text, "://") && !strings.Contains(strings.ToLower(text), "www.") {
		return nil
	}
	text = withoutCode(text)
	for _, at := range linkIn.FindAllStringIndex(text, -1) {
		if before := text[:at[0]]; wordEnds(before) || strings.HasSuffix(before, "@") {
			continue
		}
		link := text[at[0]:at[1]]
		for link != "" {
			last, size := utf8.DecodeLastRuneInString(link)
			if strings.ContainsRune(".,;:!?'*_~…”’", last) || last == ')' && strings.Count(link, ")") > strings.Count(link, "(") {
				link = link[:len(link)-size]
				continue
			}
			break
		}
		if !strings.Contains(link, "://") {
			link = "https://" + link
		}
		if u, err := url.Parse(link); err == nil && u.Host != "" && len(link) <= 4000 && !slices.Contains(out, link) {
			out = append(out, link)
		}
	}
	return
}

// tidied is one line of text from a page, or from whoever sent it.
func tidied(s string, most int) string {
	s = strings.Join(strings.Fields(strings.ReplaceAll(Printable(s, false), "\ufffd", "")), " ")
	if r := []rune(s); len(r) > most {
		return strings.TrimSpace(string(r[:most-1])) + "…"
	}
	return s
}

// card reads the preview a message carries. Everything in it is the sender's
// word, so it is checked and cleaned here, once, for every use. It is for a link
// that the message still has, or for nothing.
func (b Body) card() *linkCard {
	var p linkCard
	if len(b.Preview) == 0 || json.Unmarshal(b.Preview, &p) != nil || !slices.Contains(links(b.Text), p.URL) {
		return nil
	}
	return p.clean()
}

func (p linkCard) clean() *linkCard {
	u, err := url.Parse(p.URL)
	if err != nil || !linkcard.Allowed(u) {
		return nil
	}
	p.Title, p.Text = tidied(p.Title, 200), tidied(p.Text, 240)
	if p.Text == p.Title {
		p.Text = ""
	}
	if len(p.Picture) > 2*picture.CardBytes || len(p.Picture) == 0 || !picture.Fits(p.Width, p.Height) {
		p.Picture, p.Width, p.Height = nil, 0, 0
	}
	if v, err := url.Parse(p.Video); p.Video != "" && (err != nil || v.Scheme != "https" || !linkcard.Allowed(v)) {
		p.Video = ""
	}
	if p.Title == "" && p.Picture == nil && p.Video == "" {
		return nil
	}
	return &p
}

// ref is what front ends and folders call its picture.
func (p linkCard) ref() string {
	h := sha256.Sum256(append([]byte("hilltop/link\n"), p.Picture...))
	return hex.EncodeToString(h[:16])
}

// brief leaves an agent what it can read.
func (p *LinkPreview) brief() {
	if p != nil {
		*p = LinkPreview{URL: p.URL, Title: p.Title, Text: p.Text}
	}
}

func (p *linkCard) view() *LinkPreview {
	if p == nil {
		return nil
	}
	u, _ := url.Parse(p.URL)
	v := &LinkPreview{URL: p.URL, Host: strings.TrimPrefix(strings.ToLower(u.Host), "www."), Title: p.Title, Text: p.Text, Video: p.Video, Player: linkcard.Player(p.URL)}
	if v.Player != "" {
		v.Video = ""
	}
	if p.Picture != nil {
		v.Picture = &LinkPicture{ID: p.ref(), Width: p.Width, Height: p.Height}
	}
	return v
}

// madeBefore finds the previews made here lately. known is false when nobody has
// looked at the link, and card is nil when it has none.
func (c *Client) madeBefore(link string) (card *linkCard, known bool) {
	var raw string
	var at int64
	if c.Store.View(func(tx *sql.Tx) error {
		return tx.QueryRow(`SELECT card, at FROM previews WHERE url=?`, link).Scan(&raw, &at)
	}) != nil {
		return nil, false
	}
	if raw == "" {
		return nil, c.now()-at < noPreviewLife.Milliseconds()
	}
	if c.now()-at >= previewLife.Milliseconds() || json.Unmarshal([]byte(raw), &card) != nil {
		return nil, false
	}
	return card, true
}

// makeCard looks at a link, unless that was done a moment ago.
func (c *Client) makeCard(ctx context.Context, link string) *linkCard {
	if card, known := c.madeBefore(link); known {
		return card
	}
	made, err := c.look(ctx, link)
	if err != nil && !linkcard.None(err) {
		return nil // nobody answered, which may be different in a moment
	}
	if err == nil && ctx.Err() != nil && made.Picture == nil { // there may be more to it another time
		return linkCard{URL: link, Title: made.Title, Text: made.Text, Video: made.Video}.clean()
	}
	var card *linkCard
	var raw []byte
	if err == nil {
		if card = (linkCard{link, made.Title, made.Text, made.Picture, made.Width, made.Height, made.Video}).clean(); card != nil {
			raw, _ = json.Marshal(card)
		}
	}
	c.Store.Update(func(tx *sql.Tx) error {
		tx.Exec(`DELETE FROM previews WHERE at<?`, c.now()-previewLife.Milliseconds())
		_, err := tx.Exec(`INSERT INTO previews VALUES(?,?,?) ON CONFLICT(url) DO UPDATE SET at=excluded.at, card=excluded.card`, link, c.now(), string(raw))
		return err
	})
	return card
}

// cardFor finds the preview for the first link of a message that has one. With
// only what is known here already, it also says whether that settles it.
func (c *Client) cardFor(ctx context.Context, text string, ask bool) (card *linkCard, settled bool) {
	all := links(text)
	for _, link := range all[:min(len(all), previewLinks)] {
		u, err := url.Parse(link)
		if err != nil || !linkcard.Allowed(u) {
			continue
		}
		if ask {
			card = c.makeCard(ctx, link)
		} else if had, known := c.madeBefore(link); known {
			card = had
		} else {
			return nil, false
		}
		if card != nil {
			return card, true
		}
	}
	return nil, true
}

// PreviewOf is what would go with a message, to show in the message box before
// it is sent. While someone types, the last word may be half an address, so it is
// left alone until something follows it.
func (c *Client) PreviewOf(ctx context.Context, text string, typing bool) (*LinkPreview, error) {
	if typing {
		if cut := strings.TrimRightFunc(text, func(r rune) bool { return r != ' ' && r != '\n' && r != '\t' }); cut != text {
			text = cut
		}
	}
	card, _ := c.cardFor(ctx, text, !c.Local)
	v := card.view()
	if v == nil || v.Picture == nil {
		return v, nil
	}
	dir := filepath.Join(c.Store.Dir(), "files", "previews")
	if err := os.MkdirAll(dir, 0700); err != nil {
		return nil, errNoRoomHere
	}
	old, _ := os.ReadDir(dir)
	for _, f := range old {
		if st, err := f.Info(); err == nil && time.Since(st.ModTime()) > 24*time.Hour {
			os.Remove(filepath.Join(dir, f.Name()))
		}
	}
	v.Picture.Path = filepath.Join(dir, v.Picture.ID+".jpg")
	if err := writeWhole(v.Picture.Path, card.Picture); err != nil {
		return nil, errNoRoomHere
	}
	return v, nil
}

func writeWhole(path string, data []byte) error {
	tmp, err := os.CreateTemp(filepath.Dir(path), ".new-")
	if err != nil {
		return err
	}
	defer os.Remove(tmp.Name())
	_, err = tmp.Write(data)
	if e := tmp.Close(); err == nil {
		err = e
	}
	if err == nil {
		err = os.Rename(tmp.Name(), path)
	}
	return err
}

// put adds a preview to a message on its way out. Very long words leave no room
// for the picture.
func (b *Body) put(card *linkCard) {
	if card == nil {
		return
	}
	for range 2 {
		b.Preview, _ = json.Marshal(card)
		if whole, _ := json.Marshal(b); len(whole) <= maxEntry {
			return
		}
		card = &linkCard{URL: card.URL, Title: card.Title, Text: card.Text, Video: card.Video}
	}
	b.Preview = nil
}

// giveCard makes the preview for a message that waits for it, and lets the
// message go, with it or without. If that took so long that the message may have
// gone already, it stays as it went.
func (c *Client) giveCard(ctx context.Context, chat, entry, text string) error {
	ctx, cancel := context.WithTimeout(ctx, previewWait)
	defer cancel()
	card, _ := c.cardFor(ctx, text, true)
	return c.Store.Update(func(tx *sql.Tx) error {
		var body string
		err := tx.QueryRow(`SELECT body FROM entries e WHERE chat=?1 AND id=?2 AND pos IS NULL AND kind='message'
			AND (EXISTS (SELECT 1 FROM outbox WHERE chat=?1 AND ref=?2 AND op='post' AND hold>?3)
				OR EXISTS (SELECT 1 FROM uploads WHERE chat=?1 AND entry=?2 AND state='waiting' AND preview=1 AND owner=?4))`, chat, entry, c.now(), c.self).Scan(&body)
		if err == sql.ErrNoRows {
			return nil
		} else if err != nil {
			return err
		}
		var b Body
		if card != nil && json.Unmarshal([]byte(body), &b) == nil {
			b.put(card)
			plain, _ := json.Marshal(b)
			if _, err := tx.Exec(`UPDATE entries SET body=? WHERE chat=? AND id=?`, string(plain), chat, entry); err != nil {
				return err
			}
		}
		tx.Exec(`UPDATE outbox SET hold=0 WHERE chat=? AND ref=?`, chat, entry)
		tx.Exec(`UPDATE uploads SET preview=0 WHERE chat=? AND entry=?`, chat, entry)
		touch(tx, chat)
		return nil
	})
}

// linkPicture gives a fresh copy of the picture on a message's preview, if that is
// the one asked for. It came with the message, so it needs no connection.
func (c *Client) linkPicture(ref, message, which string) (*Preview, error) {
	if len(which) != 32 {
		return nil, nil
	}
	ch, err := c.Find(ref)
	if err != nil {
		return nil, err
	}
	id, err := c.messageID(ch.ID, message)
	if err != nil {
		return nil, err
	}
	var card *linkCard
	if err := c.Store.View(func(tx *sql.Tx) error {
		e, err := scanEntry(tx.QueryRow(`SELECT `+entryCols+` FROM entries WHERE chat=? AND id=?`, ch.ID, id))
		card = e.said().card()
		return err
	}); err != nil {
		return nil, err
	}
	if card == nil || card.Picture == nil || card.ref() != which {
		return nil, nil
	}
	place := c.place(ch.ID, Attachment{ref: which})
	if place == "" {
		return nil, errNoPicture
	}
	made := filepath.Join(place, "small.jpg")
	if b, err := os.ReadFile(made); err == nil {
		if info, err := picture.Look(b); err == nil {
			return &Preview{which, made, info.Width, info.Height, made}, nil
		}
	}
	// It came from someone else, so nothing draws it as it came.
	fresh, err := picture.Card(card.Picture)
	if err != nil {
		return nil, errNoPicture
	}
	if err := os.MkdirAll(place, 0700); err != nil {
		return nil, errNoRoomHere
	}
	if err := writeWhole(made, fresh.Data); err != nil {
		return nil, errNoRoomHere
	}
	return &Preview{which, made, fresh.Width, fresh.Height, made}, nil
}

// previewHeldSQL is true for a message in the outbox w that waits for its
// preview. A clock that was set back holds nothing up for longer than that.
var previewHeldSQL = fmt.Sprintf(`(w.hold>?2 AND w.hold<=?2+%d)`, previewHold.Milliseconds())
