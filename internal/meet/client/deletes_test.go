package client

import (
	"database/sql"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/meet/proto"
)

// remembers is every word a profile has kept of a chat's log.
func remembers(c *Client, chat string) (all string) {
	c.Store.View(func(tx *sql.Tx) error {
		return tx.QueryRow(`SELECT group_concat(body || wire, char(10)) FROM entries WHERE chat=?`, chat).Scan(&all)
	})
	return
}

// keptFiles is how many files a profile has copies of.
func keptFiles(c *Client, chat string) int {
	all, _ := os.ReadDir(c.fileFolder(chat))
	return len(all)
}

// full counts the server's posts that still have a body.
func (p *place) full(chat string, ids ...string) (n int) {
	for _, id := range ids {
		n += len(p.rows(`SELECT id FROM log WHERE chat=? AND id=? AND body IS NOT NULL`, chat, id))
	}
	return
}

func edits(c *Client, chat, of string) (ids []string) {
	c.Store.View(func(tx *sql.Tx) (err error) {
		ids, err = idsOf(tx, `SELECT id FROM entries WHERE chat=? AND kind='edit' AND reply_to=?`, chat, of)
		return
	})
	return
}

func TestDeletingAMessage(t *testing.T) {
	p, robin, sam, chat := kart(t)
	asked := must(sam.Send(ctx, chat, "", "Which corner?", ""))
	// In the thread and in the chat, with a file, edited, answered and seen.
	m := must(robin.SendWith(ctx, chat, "", "The hairpin", Extra{Reply: asked.ID, AlsoToChat: true, Files: []string{p.file("laps.csv", []byte("1,2"))}}))
	edit(robin, chat, "", m.ID, "The chicane, see www.example.com")
	opened := must(robin.Send(ctx, chat, "", "Shall we widen it?", ""))
	answer := must(sam.Send(ctx, chat, "Finch", "Yes, by a metre", opened.ID))
	must(sam.React(ctx, chat, "", m.ID, "👍", false))
	must(sam.Fetch(ctx, chat, m.ID, "", "", func(Progress) {}))
	finch := p.listen(sam, "Finch")
	was := append(edits(robin, chat, m.ID), m.ID)
	if len(was) != 2 || p.full(chat, was...) != 2 || keptFiles(sam, chat) != 1 || len(p.rows(`SELECT id FROM files`)) != 1 {
		t.Fatalf("before: %v", was)
	}
	if _, err := sam.Delete(ctx, chat, "", m.ID); code(err) != "not_yours" {
		t.Errorf("Sam deleting Robin's: %v", err)
	}
	if _, err := sam.Delete(ctx, chat, "", answer.ID); code(err) != "not_yours" {
		t.Errorf("Sam deleting Finch's: %v", err)
	}

	got := must(robin.Delete(ctx, chat, "", m.ID[:8]))
	if got.ID != m.ID || !got.Deleted || got.Text != "" || got.Files != nil || got.Reactions != nil || got.Edited || got.Pending {
		t.Errorf("it returns %+v", got)
	}
	if got := must(robin.Delete(ctx, chat, "", opened.ID)); !got.Deleted || got.Replies == nil || got.Replies.Count != 1 {
		t.Errorf("one with an answer returns %+v", got)
	}
	if n := p.full(chat, append(was, opened.ID)...); n != 0 {
		t.Errorf("the server still has %d of them", n)
	}
	if n := len(p.rows(`SELECT id FROM files`)); n != 0 {
		t.Errorf("the server still has %d files", n)
	}
	if left, _ := filepath.Glob(filepath.Join(p.dir, "files", "*", "*")); len(left) != 0 {
		t.Errorf("on the server's disk: %v", left)
	}
	lee := p.person("Lee")
	must(lee.Join(ctx, p.invite(robin, chat, "all"), "", "", ""))
	for name, c := range map[string]*Client{"Robin": robin, "Sam": sam, "Lee, who came later": lee} {
		c.Sync(ctx, chat)
		var talk []Message
		for _, m := range must(c.Messages(chat, 0, 0, "")) {
			if m.Kind == "message" {
				talk = append(talk, m)
			} else if m.Kind == "unverified" {
				t.Errorf("%s: %+v", name, m)
			}
		}
		if len(talk) != 2 || talk[0].ID != asked.ID || talk[0].Replies != nil || !talk[1].Deleted || talk[1].Replies == nil {
			t.Errorf("%s sees %+v", name, talk)
		}
		if ms := must(c.Messages(chat, 0, 0, opened.ID)); len(ms) != 2 || ms[1].ReplyTo.Excerpt != "Message deleted" {
			t.Errorf("%s, in the thread: %+v", name, ms)
		}
		for _, words := range []string{"hairpin", "chicane", "laps", "widen"} {
			if found := must(c.Search(ctx, words, "", 0)).Messages; len(found) != 0 {
				t.Errorf("%s finds %q", name, words)
			}
			if strings.Contains(remembers(c, chat), words) {
				t.Errorf("%s keeps %q", name, words)
			}
		}
		if s := must(c.Shared(chat, "", "", 0, 0)); len(s.Files)+len(s.Links) != 0 {
			t.Errorf("%s, shared: %+v", name, s)
		}
		if n := keptFiles(c, chat); n != 0 {
			t.Errorf("%s keeps %d files", name, n)
		}
	}
	// An agent deletes its own, and nobody wakes for any of it.
	must(sam.Delete(ctx, chat, "Finch", answer.ID))
	robin.Sync(ctx, chat)
	if got := texts(must(robin.Messages(chat, 0, 0, ""))); got != "Which corner?" {
		t.Errorf("with its last answer gone too: %q", got)
	}
	if w := finch.next(time.Second); w != nil {
		t.Errorf("Finch woke: %+v", w)
	}
	if _, err := robin.Delete(ctx, chat, "", m.ID); code(err) != "no_message" {
		t.Errorf("deleting it twice: %v", err)
	}
}

// Finch is asleep while it is named and the message deleted.
func TestADeletedMessageWakesNobodyLater(t *testing.T) {
	p, robin, sam, chat := kart(t)
	m := must(robin.Send(ctx, chat, "", "@Finch the hairpin?", ""))
	must(robin.Delete(ctx, chat, "", m.ID))
	if w := p.listen(sam, "Finch").next(time.Second); w != nil {
		t.Errorf("Finch woke: %+v", w)
	}
}

func TestDeletingOnesStillOnTheirWay(t *testing.T) {
	p, robin, sam, chat := kart(t)
	heard := func(when, want string) {
		t.Helper()
		syncAll(robin, sam)
		for _, c := range []*Client{robin, sam} {
			if got := texts(must(c.Messages(chat, 0, 0, ""))); got != want {
				t.Errorf("%s: %q", when, got)
			}
		}
	}
	robin.Local = true
	offline := must(robin.Send(ctx, chat, "", "Written on a train", ""))
	edit(robin, chat, "", offline.ID, "Written in a tunnel")
	held := must(robin.SendFiles(ctx, chat, "", "With a file", "", []string{p.file("laps.csv", []byte("1,2"))}))
	for _, m := range []*Message{offline, held} {
		if got := must(robin.Delete(ctx, chat, "", m.ID)); !got.Deleted || got.Text != "" {
			t.Errorf("deleted offline: %+v", got)
		}
	}
	if keptFiles(robin, chat) != 0 || strings.Contains(remembers(robin, chat), "tunnel") {
		t.Error("Robin keeps what never went")
	}
	robin.Local = false
	heard("never sent", "")
	if n := p.full(chat, offline.ID, held.ID); n != 0 {
		t.Errorf("the server got %d", n)
	}

	// This one reaches the server and the answer doesn't come back.
	real := robin.HTTP.Transport
	robin.HTTP.Transport = roundTripFunc(func(r *http.Request) (*http.Response, error) {
		if real == nil {
			real = http.DefaultTransport
		}
		res, err := real.RoundTrip(r)
		if err == nil && strings.HasSuffix(r.URL.Path, "/log") && r.Method == "POST" {
			res.Body.Close()
			return nil, errors.New("cut off")
		}
		return res, err
	})
	lost := must(robin.Send(ctx, chat, "", "Did this go?", ""))
	robin.HTTP.Transport = real
	if p.full(chat, lost.ID) != 1 || !lost.Pending {
		t.Fatalf("it went: %+v", lost)
	}
	robin.Local = true
	must(robin.Delete(ctx, chat, "", lost.ID))
	robin.Local = false
	heard("sent without knowing", "")
	if p.full(chat, lost.ID) != 0 {
		t.Error("the server keeps it")
	}

	// And this one is overtaken by its deleting.
	ch := must(robin.Store.Chat(chat))
	slow := must(robin.sealedPost(ch, "Slow words"))
	robin.Store.Update(func(tx *sql.Tx) error {
		_, err := robin.post(tx, ch, Body{Kind: "delete", ReplyTo: slow.ID})
		return err
	})
	robin.Sync(ctx, chat)
	if err := robin.in(ctx, ch, "POST", "/log", slow, nil); err != nil {
		t.Fatal(err)
	}
	heard("overtaken", "")
	if p.full(chat, slow.ID) != 0 {
		t.Error("the server keeps the slow one")
	}
}

// The post of a message with a file is out while its writer deletes it. The
// server may have it, so it hears of the deleting.
func TestDeletingAMessageWithAFileOnItsWay(t *testing.T) {
	for _, how := range []string{"its answer was lost", "it is still going"} {
		t.Run(how, func(t *testing.T) {
			p, robin, sam, chat := kart(t)
			m := &Message{}
			posting, deleted := make(chan struct{}), make(chan struct{})
			var once sync.Once
			undo := through(robin, func(r *http.Request, next func() (*http.Response, error)) (*http.Response, error) {
				first := false
				if r.Method == "POST" && strings.HasSuffix(r.URL.Path, "/log") {
					once.Do(func() { first = true })
				}
				if first && how == "it is still going" {
					close(posting)
					<-deleted
				}
				res, err := next()
				if first && err == nil && how != "it is still going" {
					res.Body.Close()
					return nil, errors.New("cut off")
				}
				return res, err
			})
			defer undo()
			file := p.file("laps.csv", []byte("1,2"))
			if how == "it is still going" {
				sent := make(chan struct{})
				go func() {
					defer close(sent)
					robin.SendFiles(ctx, chat, "", "Our laps", "", []string{file})
				}()
				<-posting
				app := p.process(robin.Store.Dir(), "")
				app.Local = true // it can't wait for the other
				m = &must(app.Messages(chat, 0, 1, ""))[0]
				must(app.Delete(ctx, chat, "", m.ID))
				close(deleted)
				<-sent
			} else {
				m = must(robin.SendFiles(ctx, chat, "", "Our laps", "", []string{file}))
				if p.full(chat, m.ID) != 1 {
					t.Fatalf("it went: %+v", m)
				}
				robin.Local = true
				must(robin.Delete(ctx, chat, "", m.ID))
				robin.Local = false
			}
			syncAll(robin, sam)
			if n := p.full(chat, m.ID) + len(p.rows(`SELECT id FROM files`)); n != 0 {
				t.Error("the server keeps it")
			}
			if got := reads(sam, chat); got != "" || strings.Contains(remembers(sam, chat), "laps") {
				t.Errorf("Sam reads %q", got)
			}
		})
	}
}

func (c *Client) sealedPost(ch *chatRow, text string) (r proto.PostRequest, err error) {
	r.ID = cryptokit.ID()
	raw, _ := json.Marshal(Body{Kind: "message", Text: text})
	r.Body, err = c.seal(ch, proto.ForEntry, r.ID, raw)
	return
}

// The server forgets that messages were deleted, and some of its members never
// heard of it. Whoever connects first, the words don't come back for long.
func TestDeletedMessagesAfterARestore(t *testing.T) {
	for _, first := range []string{"Sam, who never heard", "Robin, who deleted them"} {
		t.Run(first, func(t *testing.T) {
			p, robin, sam, chat := kart(t)
			before := must(robin.Send(ctx, chat, "", "Before the backup", ""))
			edit(robin, chat, "", before.ID, "Before the backup, again")
			syncAll(robin, sam)
			snap := p.snapshot()
			after := must(robin.Send(ctx, chat, "", "After the backup", ""))
			must(sam.Send(ctx, chat, "", "Agreed", after.ID))
			syncAll(robin, sam)
			ids := append(edits(robin, chat, before.ID), before.ID, after.ID)
			must(robin.Delete(ctx, chat, "", before.ID))
			must(robin.Delete(ctx, chat, "", after.ID))
			p.restore(snap)
			if p.full(chat, ids...) != 2 {
				t.Fatal("the backup has the first and its edit")
			}
			if strings.HasPrefix(first, "Sam") {
				syncAll(sam, robin, sam)
			} else {
				syncAll(robin, sam)
			}
			if n := p.full(chat, ids...); n != 0 {
				t.Errorf("the server has %d again", n)
			}
			lee := p.person("Lee")
			must(lee.Join(ctx, p.invite(robin, chat, "all"), "", "", ""))
			robin.Sync(ctx, chat)
			for name, c := range map[string]*Client{"Robin": robin, "Sam": sam, "Lee": lee} {
				c.Sync(ctx, chat)
				if strings.Contains(remembers(c, chat), "the backup") {
					t.Errorf("%s has the words", name)
				}
				ms := must(c.Messages(chat, 0, 0, after.ID))
				if len(ms) != 2 || !ms[0].Deleted || ms[1].Text != "Agreed" || ms[1].ReplyTo.Excerpt != "Message deleted" {
					t.Errorf("%s, the thread: %+v", name, ms)
				}
				if n := len(must(c.Messages(chat, 0, 0, ""))); n != len(must(robin.Messages(chat, 0, 0, ""))) {
					t.Errorf("%s has %d lines", name, n)
				}
			}
		})
	}
}

func TestDeletingOnAnOlderServer(t *testing.T) {
	p, robin, _, chat := kart(t)
	m := must(robin.Send(ctx, chat, "", "Oops", ""))
	old := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/v1/health" {
			json.NewEncoder(w).Encode(proto.Health{Hilltop: "meeting-place", Protocol: 1, Files: 1, Straight: true, Groups: 1, Invitations: 1})
			return
		}
		(*p.handler.Load()).ServeHTTP(w, r)
	}))
	defer old.Close()
	robin.Store.Update(func(tx *sql.Tx) error { _, err := tx.Exec(`UPDATE chats SET server=?`, old.URL); return err })
	if _, err := robin.Delete(ctx, chat, "", m.ID); code(err) != "old_server" {
		t.Errorf("deleting: %v", err)
	}
	// Out of reach, nothing here knows that server to do it.
	old.Close()
	robin.Store.Update(func(tx *sql.Tx) error { _, err := tx.Exec(`DELETE FROM config WHERE key LIKE 'deletes:%'`); return err })
	if _, err := robin.Delete(ctx, chat, "", m.ID); code(err) != "offline" {
		t.Errorf("deleting offline: %v", err)
	}
	if got := texts(must(robin.Messages(chat, 0, 0, ""))); got != "Oops" {
		t.Errorf("it says %q", got)
	}
}

// Sam edits a message on the phone, offline, and deletes it on the Mac.
func TestAnEditThatComesAfterTheDeleting(t *testing.T) {
	p := newPlace(t)
	robin, mac, phone, chat := p.twoAccounts()
	must(mac.Join(ctx, p.invite(robin, chat, "all"), "", "", ""))
	m := must(mac.Send(ctx, chat, "", "The hairpin", ""))
	syncAll(robin, mac, phone)
	phone.Local = true
	edit(phone, chat, "", m.ID, "The chicane")
	phone.Local = false
	was := edits(phone, chat, m.ID)
	must(mac.Delete(ctx, chat, "", m.ID))
	syncAll(phone, mac, phone, mac, robin)
	if len(was) != 1 || len(p.rows(`SELECT id FROM log WHERE chat=? AND id=?`, chat, was[0])) != 1 {
		t.Fatalf("the edit never went: %v", was)
	}
	if p.full(chat, was[0], m.ID) != 0 {
		t.Error("the server keeps the words")
	}
	for _, c := range []*Client{robin, mac, phone} {
		if strings.Contains(remembers(c, chat), "chicane") || reads(c, chat) != "" {
			t.Errorf("someone keeps them: %q", reads(c, chat))
		}
	}
	n := len(p.rows(`SELECT id FROM log WHERE chat=?`, chat))
	syncAll(mac, phone, mac, phone)
	if now := len(p.rows(`SELECT id FROM log WHERE chat=?`, chat)); now != n {
		t.Errorf("they go on deleting it, %d and then %d", n, now)
	}
}
