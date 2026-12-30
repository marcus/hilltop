package client

import (
	"context"
	"encoding/json"
	"fmt"
	"net/url"
	"regexp"
	"strings"
	"unicode/utf8"

	"github.com/marcus/hilltop/internal/meet/linkcard"
)

// An announcement is a message with a card on it, as a question is: a picture, a
// headline, a few words and one button that opens a link. It is told, read and
// answered as any other message, and its text says the same in words.

const (
	maxHeadline = 120 // characters
	maxButton   = 40
	maxNews     = 8 << 10 // the words, in bytes
)

// news is an announcement as it travels.
type news struct {
	Title  string   `json:"title"`
	Body   string   `json:"body,omitempty"`
	File   string   `json:"file,omitempty"` // the ID of its picture, one of the message's files
	Button string   `json:"button,omitempty"`
	URL    string   `json:"url,omitempty"`
	Asked  *askedIn `json:"asked,omitempty"` // when it asks someone into a group
}

// Announcement is one as someone sees it.
type Announcement struct {
	Title   string  `json:"title"`
	Body    string  `json:"body,omitempty"`    // Markdown
	Picture string  `json:"picture,omitempty"` // the ID of one of the message's files
	Button  *Button `json:"button,omitempty"`
}

// Button opens a link, and Host is where that really goes.
type Button struct {
	Text string `json:"text"`
	URL  string `json:"url"`
	Host string `json:"host"`
}

// Announce is an announcement to be made. Picture is the path of a file here.
type Announce struct {
	Title   string `json:"title"`
	Body    string `json:"body,omitempty"`
	Picture string `json:"picture,omitempty"`
	Button  string `json:"button,omitempty"`
	URL     string `json:"url,omitempty"`

	asked *askedIn // see InvitePerson
}

// news is the announcement of a message, checked, because it is the sender's word.
// It is nil when there is none or one that only a later version can show.
func (b Body) news() *news {
	var n news
	if len(b.News) == 0 || json.Unmarshal(b.News, &n) != nil {
		return nil
	}
	n.Title, n.Button = tidied(n.Title, maxHeadline), tidied(n.Button, maxButton)
	if n.Title == "" || len(n.Body) > maxNews {
		return nil
	}
	if n.Button == "" || buttonHost(n.URL) == "" {
		n.Button, n.URL = "", ""
	}
	return &n
}

// buttonHost is where a link goes, or nothing for one a button can't open.
func buttonHost(link string) string {
	u, err := url.Parse(link)
	if err != nil || u.Scheme != "https" && u.Scheme != "http" || u.Host == "" || u.User != nil || len(link) > 4000 {
		return ""
	}
	return linkcard.Site(u)
}

// announce puts the card on a message.
func (n *news) announce(m *Message, b Body) {
	v := &Announcement{Title: n.Title, Body: n.Body}
	if n.Button != "" {
		v.Button = &Button{Text: n.Button, URL: n.URL, Host: buttonHost(n.URL)}
	}
	files, _ := b.files()
	for _, a := range files {
		if a.ID != n.File || n.File == "" || !a.isPicture() {
			continue
		}
		v.Picture = a.refer().ref
		for i := range m.Files {
			if m.Files[i].ID == v.Picture {
				m.Files[i].Placed = true
			}
		}
	}
	m.Announcement = v
}

var (
	pictureLine = regexp.MustCompile(`^!\[[^\]\n]*\]\((<[^>\n]+>|[^)\n]+)\)$`)
	buttonLine  = regexp.MustCompile(`^\[([^\]\n]+)\]\(([^)\s]+)\)$`)
)

// ReadAnnouncement reads one as people and agents write it: a headline with #, a
// picture on a line of its own, words, and at the end a link that is the button.
func ReadAnnouncement(text string) (*Announce, error) {
	bad := func(s string) (*Announce, error) {
		return nil, fail("bad_announcement", s+" Nothing was sent.")
	}
	n := &Announce{}
	var lines []string
	problem := ""
	outsideFences(strings.ReplaceAll(strings.TrimSpace(text), "\r\n", "\n"), nil, func(line string, code bool) {
		bare := strings.TrimSpace(line)
		if m := pictureLine.FindStringSubmatch(bare); m != nil && !code {
			if n.Picture != "" {
				problem = "An announcement has one picture. Send the others as a message."
			}
			n.Picture = strings.Trim(m[1], "<>")
			return
		}
		if m := headingLine.FindStringSubmatch(line); m != nil && !code && n.Title == "" && strings.TrimSpace(strings.Join(lines, "")) == "" {
			n.Title, lines = m[1], nil
			return
		}
		if !code && pictureIn.MatchString(line) {
			problem = "Put the picture on a line of its own."
		}
		lines = append(lines, line)
	})
	switch {
	case problem != "":
		return bad(problem)
	case n.Title == "":
		return bad("Begin with # and the headline on one line. The picture may come before it.")
	}
	n.Body = strings.TrimSpace(strings.Join(lines, "\n"))
	at := strings.LastIndex(n.Body, "\n")
	if m := buttonLine.FindStringSubmatch(strings.TrimSpace(n.Body[at+1:])); m != nil && !inFence(n.Body) {
		n.Button, n.URL, n.Body = m[1], m[2], strings.TrimSpace(n.Body[:at+1])
	}
	return n, nil
}

// inFence says whether a text ends within a block of code.
func inFence(text string) (in bool) {
	outsideFences(text, nil, func(_ string, code bool) { in = code })
	return in
}

func (n *Announce) check() error {
	bad := func(s string) error { return fail("bad_announcement", s+" Nothing was sent.") }
	n.Title, n.Button = strings.Join(strings.Fields(n.Title), " "), strings.Join(strings.Fields(n.Button), " ")
	switch {
	case n.Title == "":
		return bad("There is no headline.")
	case utf8.RuneCountInString(n.Title) > maxHeadline:
		return bad(fmt.Sprintf("The headline is longer than %d characters. Say the rest under it.", maxHeadline))
	case len(n.Body) > maxNews:
		return bad("This is longer than 8 KB. Keep it to a few words, and let the button lead to the rest.")
	case strings.Contains(n.Picture, "://"):
		return bad("A picture is a file on this computer, not a link. Download it first.")
	case utf8.RuneCountInString(n.Button) > maxButton:
		return bad(fmt.Sprintf("The button has room for %d characters.", maxButton))
	case n.Button != "" && buttonHost(n.URL) == "":
		return bad("The button opens a web address, which begins with https://.")
	}
	return nil
}

func (n *Announce) inWords() string {
	out := "**" + strings.ReplaceAll(n.Title, "**", "") + "**"
	if n.Body != "" {
		out += "\n\n" + n.Body
	}
	if n.Button != "" {
		out += "\n\n[" + n.Button + "](" + n.URL + ")"
	}
	return out
}

// Announce makes an announcement in a chat.
func (c *Client) Announce(ctx context.Context, ref, as string, n Announce, x Extra) (*Message, error) {
	if err := n.check(); err != nil {
		return nil, err
	}
	x.news, x.NoPreview, x.Files = &n, true, nil
	if n.Picture != "" {
		x.Files = []string{atHome(n.Picture)}
	}
	return c.SendWith(ctx, ref, as, n.inWords(), x)
}

// putNews gives a message its announcement.
func (n *Announce) putNews(files []Attachment, b *Body) error {
	t := news{Title: n.Title, Body: n.Body, Button: n.Button, URL: n.URL, Asked: n.asked}
	if n.Picture != "" {
		if len(files) != 1 || !files[0].isPicture() {
			return fail("bad_announcement", "That file isn't a picture Hilltop can show. Nothing was sent.")
		}
		t.File = files[0].ID
	}
	var err error
	b.News, err = json.Marshal(t)
	return err
}
