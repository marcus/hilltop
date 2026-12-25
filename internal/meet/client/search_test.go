package client

import (
	"context"
	"database/sql"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func marked(ws []FoundWords) (s string) {
	for _, w := range ws {
		if w.Match {
			s += "[" + w.Text + "]"
		} else {
			s += w.Text
		}
	}
	return
}

func TestSearchFindsWhatWasSaid(t *testing.T) {
	ctx := context.Background()
	p := newPlace(t)
	robin, sam := p.person("Robin"), p.person("Sam")
	kart, _ := robin.Start(ctx, "Tiny Kart", "", "", "")
	joined, err := sam.Join(ctx, p.invite(robin, kart.ID, "all"), "Sam", "", "")
	if err != nil {
		t.Fatal(err)
	}
	say := func(c *Client, chat, reply, text string) *Message {
		t.Helper()
		m, err := c.Send(ctx, chat, "", text, reply)
		if err != nil {
			t.Fatal(err)
		}
		return m
	}
	find := func(c *Client, words, as string) *Found {
		t.Helper()
		f, err := c.Search(ctx, words, as, 0)
		if err != nil {
			t.Fatalf("%s: %v", words, err)
		}
		return f
	}
	first := say(robin, kart.ID, "", "The **drift** grip in [the plan](https://example.org/tuning) is 0.7")
	answer := say(sam, joined.ID, first.ID, "Drifting at the Café corner still slides, see drift_grip")
	say(robin, kart.ID, "", "カートは速いです 🎉")
	robin.Sync(ctx, "")

	for _, x := range []struct{ words, want string }{
		{"drift", "[Drift]ing at the Café corner still slides, see [drift]_grip | The [drift] grip in the plan is 0.7"},
		{"CAFE slid", "Drifting at the [Café] corner still [slid]es, see drift_grip"},
		{"grip plan", "The drift [grip] in the [plan] is 0.7"},
		{"rift", ""},
		{"drift nothing", ""},
		{"example.org", "…**drift** grip in [the plan](https://[example].[org]/tuning) is 0.7"},
		{"速い", "カートは[速い]です 🎉"},
		{"🎉", "カートは速いです [🎉]"},
		{`"grip*" NEAR (`, ""},
	} {
		var got []string
		for _, m := range find(robin, x.words, "").Messages {
			got = append(got, marked(m.Words))
		}
		if s := strings.Join(got, " | "); s != x.want {
			t.Errorf("%s found %q, want %q", x.words, s, x.want)
		}
	}
	m := find(robin, "corner", "").Messages[0]
	if m.ID != answer.ID || m.Thread != first.ID || m.InChat || m.From.Name != "Sam" || m.Title != "Tiny Kart" || m.At == 0 || m.Pos == 0 {
		t.Fatalf("a reply in a thread: %+v", m)
	}
	if f := find(robin, "sam", ""); len(f.Chats) != 1 || len(f.Chats[0].Members) != 1 || f.Chats[0].Members[0].Name != "Sam" {
		t.Fatalf("someone by name: %+v", f)
	}
	if _, err := robin.Search(ctx, "drift", "Wren", 0); refusalCode(err) != "no_agent" {
		t.Fatalf("an agent that isn't here: %v", err)
	}
	if f, _ := robin.Search(ctx, "drift", "", 1); len(f.Messages) != 1 || !f.More {
		t.Fatalf("one at a time: %+v", f)
	}

	// Sam leaves, and then deletes the chat.
	if _, err := sam.Leave(ctx, joined.ID); err != nil {
		t.Fatal(err)
	}
	if f := find(sam, "drift", ""); len(f.Messages)+len(f.Chats) != 0 {
		t.Fatalf("a chat Sam left: %+v", f)
	}
	if err := sam.Forget(joined.ID); err != nil {
		t.Fatal(err)
	}
	find(sam, "drift", "")
	var left int
	sam.Store.View(func(tx *sql.Tx) error { return tx.QueryRow(`SELECT COUNT(*) FROM said`).Scan(&left) })
	if left != 0 {
		t.Fatalf("%d messages of a deleted chat are still in the index", left)
	}
}

// What was here before search came is found too, and so is what an earlier
// version adds, or could not read when it came.
func TestSearchFindsWhatWasAlreadyHere(t *testing.T) {
	ctx := context.Background()
	p := newPlace(t)
	c := p.person("Robin")
	chat, _ := c.Start(ctx, "Tiny Kart", "", "", "")
	c.Send(ctx, chat.ID, "", "The windmill turns", "")
	c.Store.Update(func(tx *sql.Tx) error {
		for _, q := range []string{dropSearchSQL} {
			if _, err := tx.Exec(q); err != nil {
				t.Fatal(err)
			}
		}
		_, err := tx.Exec(`INSERT INTO entries(chat, id, pos, kind, seat, at, body) VALUES(?, 'later', 99, 'unknown', 'x', 1, '{"text":"windmill two"}')`, chat.ID)
		return err
	})
	again := p.process(p.dirs[c], "Robin")
	count := func() int {
		f, err := again.Search(ctx, "windmill", "", 0)
		if err != nil {
			t.Fatal(err)
		}
		return len(f.Messages)
	}
	if n := count(); n != 1 {
		t.Fatalf("found %d, want the one that was here", n)
	}
	again.Store.Update(func(tx *sql.Tx) error {
		_, err := tx.Exec(`UPDATE entries SET kind='message' WHERE id='later'`)
		return err
	})
	if n := count(); n != 2 {
		t.Fatalf("found %d, want the one that can be read now too", n)
	}
}

func refusalCode(err error) string {
	if e, ok := err.(*Error); ok {
		return e.Code
	}
	return ""
}

func TestWordsAroundAMatch(t *testing.T) {
	long := strings.Repeat("one two three four ", 30) + "the windmill turns " + strings.Repeat("five six seven eight ", 30)
	got := marked(newQuery("windmill").around(long))
	if !strings.HasPrefix(got, "…") || !strings.HasSuffix(got, "…") || !strings.Contains(got, " the [windmill] turns ") || len([]rune(got)) > 170 {
		t.Fatal(got)
	}
	if got := marked(newQuery("x").around("no such thing")); got != "no such thing" {
		t.Fatal(got)
	}
}

func TestSearchFindsFilesByName(t *testing.T) {
	ctx := context.Background()
	p := newPlace(t)
	c := p.person("Robin")
	chat, _ := c.Start(ctx, "Tiny Kart", "", "", "")
	send := func(text string, names ...string) {
		t.Helper()
		x := Extra{}
		for _, n := range names {
			path := filepath.Join(t.TempDir(), n)
			os.WriteFile(path, []byte(n), 0600)
			x.Files = append(x.Files, path)
		}
		if _, err := c.SendWith(ctx, chat.ID, "", text, x); err != nil {
			t.Fatal(err)
		}
	}
	send("", "laps.csv", "corner.csv")
	send("All the laps so far", "tuning.csv")
	for words, want := range map[string]string{"laps.csv": "All the [laps] so far (tuning.csv) | (laps.csv)", "corn": "(corner.csv)", "far tun": "All the laps so [far] (tuning.csv)", "laps": "All the [laps] so far () | (laps.csv)"} {
		f, err := c.Search(ctx, words, "", 0)
		if err != nil {
			t.Fatal(err)
		}
		var got []string
		for _, m := range f.Messages {
			got = append(got, strings.TrimSpace(marked(m.Words)+" ("+strings.Join(m.Files, ", ")+")"))
		}
		if s := strings.Join(got, " | "); s != want {
			t.Errorf("%s found %q, want %q", words, s, want)
		}
	}
}

// One odd message, which a member with a changed client can send, leaves search
// working for everything else: when it arrives, and when the index is made.
func TestSearchPastAnOddMessage(t *testing.T) {
	p := newPlace(t)
	robin, sam, chat := p.two()
	find := func(words string, want int) {
		t.Helper()
		if f, err := sam.Search(ctx, words, "", 0); err != nil || len(f.Messages) != want {
			t.Errorf("%s: %+v, %v", words, f, err)
		}
	}
	must(robin.Send(ctx, chat, "", "The banana corner", ""))
	sam.Sync(ctx, chat)
	find("banana", 1)
	for _, files := range []any{[]any{"laps", 7, nil, []any{1}}, map[string]any{"a": "laps"}, "laps", 7} {
		p.forge(robin, chat, map[string]any{"kind": "message", "text": "odd", "attachments": files})
	}
	must(robin.Send(ctx, chat, "", "A cherry corner", ""))
	sam.Sync(ctx, chat)
	find("cherry", 1)
	find("corner", 2)
	if err := sam.Store.Update(func(tx *sql.Tx) error { _, err := tx.Exec(`DROP TABLE said`); return err }); err != nil {
		t.Fatal(err)
	}
	find("corner", 2)
}

// Whatever happens to the index, the chat opens and a message is saved. The
// next search makes the index again.
func TestADamagedIndexLosesNoMessage(t *testing.T) {
	ctx := context.Background()
	for _, damage := range []string{
		`UPDATE said_data SET block=x'00ff00ff00ff'`, `DELETE FROM said_data`, `DELETE FROM said_config`, `UPDATE said_config SET v=99`,
		`DROP TABLE said_data`, `DROP TABLE said_docsize`, `DROP TABLE said`, `DROP TABLE said_config`,
	} {
		p := newPlace(t)
		c := p.person("Robin")
		chat, _ := c.Start(ctx, "Tiny Kart", "", "", "")
		c.Send(ctx, chat.ID, "", "The windmill turns", "")
		if f, err := c.Search(ctx, "windmill", "", 0); err != nil || len(f.Messages) != 1 {
			t.Fatal(f, err)
		}
		if err := c.Store.Update(func(tx *sql.Tx) error { _, err := tx.Exec(damage); return err }); err != nil {
			t.Fatal(damage, err)
		}
		again := p.process(p.dirs[c], "Robin")
		if _, err := again.Send(ctx, chat.ID, "", "Another windmill", ""); err != nil {
			t.Fatalf("%s: a message was lost: %v", damage, err)
		}
		if f, err := again.Search(ctx, "windmill", "", 0); err != nil || len(f.Messages) != 2 {
			t.Errorf("%s: %+v %v", damage, f, err)
		}
	}
}

// With no room for the index, everything else goes on, and a search says why.
func TestSearchWithoutRoom(t *testing.T) {
	ctx := context.Background()
	p := newPlace(t)
	c := p.person("Robin")
	chat, _ := c.Start(ctx, "Tiny Kart", "", "", "")
	c.Send(ctx, chat.ID, "", strings.Repeat("The windmill turns ", 500), "")
	db := c.Store.(*sqlStore).db
	room := func(more int) {
		var pages int
		db.QueryRow(`PRAGMA page_count`).Scan(&pages)
		db.QueryRow(fmt.Sprintf(`PRAGMA max_page_count=%d`, pages+more)).Scan(&pages)
	}
	room(1)
	if _, err := c.Search(ctx, "windmill", "", 0); refusalCode(err) != "no_search" {
		t.Fatalf("no room: %v", err)
	}
	if _, err := c.Send(ctx, chat.ID, "", "Still here", ""); err != nil {
		t.Fatal(err)
	}
	room(1000)
	if f, err := c.Search(ctx, "still", "", 0); err != nil || len(f.Messages) != 1 {
		t.Fatal(f, err)
	}
}
