package client

import (
	"encoding/json"
	"slices"
	"strings"
	"testing"
	"time"
)

const garage = "# Before I build the garage\nThree things.\n\n## Which doors?\n![Now](PIC)\n- [ ] Two single ones (suggested)\n- [ ] One wide one ![](PIC)\n\n" +
	"## What goes on the wall? (several)\n- [ ] Bikes\n- [ ] Tools\n- [ ] A map\n\n```sh\n## not a question\n```\n\n## Anything else?\n\nIf nobody answers: single doors and bikes."

func TestReadSeveralQuestions(t *testing.T) {
	q := must(ReadQuestion(strings.Replace(garage, "- [ ] A map\n\n```sh\n## not a question\n```\n", "- [ ] A map\n\n  ```sh\n  ## not a question\n  ```\n", 1)))
	if q.Title != "Before I build the garage" || q.Body != "Three things." || len(q.Choices) != 0 || q.Otherwise != "single doors and bikes." || len(q.Questions) != 3 {
		t.Fatalf("%+v", q)
	}
	if a, b, c := q.Questions[0], q.Questions[1], q.Questions[2]; a.Title != "Which doors?" || !a.Choices[0].Suggested || a.Choices[1].Picture != "PIC" || a.Several || !b.Several ||
		b.Title != "What goes on the wall?" || !strings.Contains(b.Choices[2].About, "## not a question") || c.Title != "Anything else?" || len(c.Choices) != 0 || c.Otherwise != "" {
		t.Fatalf("%+v", q.Questions)
	}
	if q := must(ReadQuestion("# Which roads? (choose several)\n- [ ] A\n- [ ] B")); q.Title != "Which roads?" || !q.Several {
		t.Fatalf("%+v", q)
	}
	for _, x := range []struct{ text, says string }{
		{"# A\n## B?\n- [ ] C", "only one"},
		{"# A\n- [ ] X\n## B?\n## C?", "Put the choices under"},
		{"# A\n## B?\nIf nobody answers: X\n## C?", "very end"},
		{"# A\n## B?\n- [ ] X\n- [ ] x\n## C?", "Question 1: Two choices"},
		{"# A" + strings.Repeat("\n## B?", 11), "up to 10 questions"},
	} {
		q, err := ReadQuestion(x.text)
		if err == nil {
			err = q.check()
		}
		if code(err) != "bad_question" || !strings.Contains(err.Error(), x.says) {
			t.Errorf("%q: %v", x.text, err)
		}
	}
}

// Several questions on one card. What someone leaves open still waits for them,
// and the agent hears all they said at once.
func TestSeveralQuestionsOnOneCard(t *testing.T) {
	p := newPlace(t)
	chat, all := p.meet("Sam", "Robin")
	sam, robin := all[0], all[1]
	must(sam.Bring(ctx, chat, "Wren", ""))
	wren := p.process(sam.Store.Dir(), "")
	l := p.listen(wren, "Wren")
	pic := p.file("a.png", aPicture(40, 30))
	q := must(ReadQuestion(strings.Replace(strings.ReplaceAll(garage, "PIC", pic), "```sh\n## not a question\n```\n\n", "", 1)))
	q.To = []string{"Robin"}
	m := must(wren.Ask(ctx, chat, "Wren", *q, Extra{}))
	at := m.Question
	if len(m.Files) != 1 || !m.Files[0].Placed || len(at.Questions) != 3 || at.Questions[0].Choices[1].File != m.Files[0].ID || !strings.Contains(at.Questions[0].Body, m.Files[0].ID) {
		t.Fatalf("%+v %+v", m.Files, at)
	}
	if want := "**Before I build the garage**\n\nThree things.\n\n**Question 1: Which doors?**\n\nNow\n\n1. Two single ones (suggested)\n2. One wide one\n\n**Question 2: What goes on the wall?** (choose as many as you like)\n\n1. Bikes\n2. Tools\n3. A map\n\n**Question 3: Anything else?**\n\nFor Robin. If nobody answers: single doors and bikes."; m.Text != want {
		t.Fatalf("%q", m.Text)
	}
	robin.Sync(ctx, chat)
	for _, x := range []Given{{Choices: []int{0}}, {Picks: []string{"1"}}, {Picks: []string{"1:3"}}, {Picks: []string{"1:1", "1:2"}}, {Words: []string{"4:Hi"}}, {Each: []Said{{Question: 0, Text: "x"}}}} {
		if code(second(robin.Answer(ctx, chat, "", m.ID, x))) != "bad_answer" {
			t.Errorf("%+v was taken", x)
		}
	}
	// Two of three, one with a note.
	must(robin.Answer(ctx, chat, "", m.ID, Given{Picks: []string{"1:one wide", "2:3", "2:1"}, Words: []string{"1:With a window: a round one."}}))
	at = p.question(robin, chat, "", m.ID)
	want := []Said{{Question: 1, Choices: []int{2}, Text: "With a window: a round one."}, {Question: 2, Choices: []int{1, 3}}}
	if !slices.EqualFunc(at.Mine.Each, want, sameSaid) || !at.Waiting || at.Answered != 0 || at.Questions[1].Choices[2].By[0].Name != "Robin" {
		t.Fatalf("%+v %+v", at, at.Mine)
	}
	w := l.next(5 * time.Second)
	if w == nil || w.Reason != "answer" || !slices.EqualFunc(w.Messages[0].Question.Answers[0].Each, want, sameSaid) {
		t.Fatalf("%+v", w)
	}
	// A reply on a notification is about the whole card, and keeps the rest.
	must(robin.SendWith(ctx, chat, "", "Paint it green", Extra{Seen: m.ID}))
	at = p.question(robin, chat, "", m.ID)
	if at.Mine.Text != "Paint it green" || !slices.EqualFunc(at.Mine.Each, want, sameSaid) || at.Waiting || at.Answered != 1 {
		t.Fatalf("%+v %+v", at, at.Mine)
	}
	must(robin.Answer(ctx, chat, "", m.ID, Given{Each: append(want, Said{Question: 3, Text: "No"})}))
	if at = p.question(sam, chat, "", m.ID); at.Answered != 1 || len(at.Answers[0].Each) != 3 || at.Answers[0].Text != "" {
		t.Fatalf("%+v", at)
	}
	must(wren.CloseQuestion(ctx, chat, "Wren", m.ID, Given{Picks: []string{"1:2"}, Text: "Building it."}))
	if at = p.question(robin, chat, "", m.ID); at.Closed == nil || at.Closed.Text != "Building it." || len(at.Closed.Each) != 1 || at.Closed.Each[0].Choices[0] != 2 {
		t.Fatalf("%+v", at.Closed)
	}
}

func sameSaid(a, b Said) bool {
	return a.Question == b.Question && a.Text == b.Text && slices.Equal(a.Choices, b.Choices)
}

func TestReadAnnouncement(t *testing.T) {
	n := must(ReadAnnouncement("![The harbor](my harbor.png)\n# Tiny Kart 0.4 is out\nNight races, and [two](https://example.org/two) new tracks.\n\n[See what's new](https://example.org/0.4)\n"))
	if *n != (Announce{Title: "Tiny Kart 0.4 is out", Body: "Night races, and [two](https://example.org/two) new tracks.", Picture: "my harbor.png", Button: "See what's new", URL: "https://example.org/0.4"}) {
		t.Fatalf("%+v", n)
	}
	if n = must(ReadAnnouncement("# Closed today\n## Why\nSnow.\n```\n[a](https://b.c)\n```")); n.Button != "" || !strings.HasPrefix(n.Body, "## Why") {
		t.Fatalf("%+v", n)
	}
	if n = must(ReadAnnouncement("# Out now\n[Get it](https://example.org)")); n.Body != "" || n.Button != "Get it" {
		t.Fatalf("%+v", n)
	}
	for _, x := range []struct{ text, says string }{
		{"Out now", "Begin with #"},
		{"# Out\n![](a.png)\n![](b.png)", "one picture"},
		{"# Out\nSee ![](a.png) this", "line of its own"},
		{"# Out\n![](https://example.org/a.png)", "Download it"},
		{"# Out\n[Open](file:///etc/passwd)", "begins with https"},
		{"# Out\n[Open](https://good.example@evil.example/)", "begins with https"},
		{"# " + strings.Repeat("a", 121), "longer than 120"},
	} {
		n, err := ReadAnnouncement(x.text)
		if err == nil {
			err = n.check()
		}
		if code(err) != "bad_announcement" || !strings.Contains(err.Error(), x.says) {
			t.Errorf("%q: %v", x.text, err)
		}
	}
}

func TestAnnounce(t *testing.T) {
	p := newPlace(t)
	chat, all := p.meet("Sam", "Robin")
	sam, robin := all[0], all[1]
	n := must(ReadAnnouncement("![](" + p.file("a.png", aPicture(40, 30)) + ")\n# Tiny Kart 0.4\nNight races.\n[See it](https://www.example.org/0.4)"))
	m := must(sam.Announce(ctx, chat, "", *n, Extra{}))
	robin.Sync(ctx, chat)
	got := must(robin.wholeMessage(chat, "", m.ID))
	a := got.Announcement
	if a == nil || a.Title != "Tiny Kart 0.4" || a.Body != "Night races." || a.Picture != got.Files[0].ID || !got.Files[0].Placed || a.Button == nil || a.Button.Host != "example.org" || got.Preview != nil {
		t.Fatalf("%+v %+v", got, a)
	}
	if got.Text != "**Tiny Kart 0.4**\n\nNight races.\n\n[See it](https://www.example.org/0.4)" || got.Question != nil {
		t.Fatalf("%q", got.Text)
	}
	if code(second(sam.Edit(ctx, chat, "", m.ID, "Other"))) != "is_announcement" {
		t.Fatal("it was edited")
	}
	r := must(robin.SendWith(ctx, chat, "", "Hooray", Extra{Reply: m.ID}))
	if r.ReplyTo == nil || r.ReplyTo.Excerpt != "Tiny Kart 0.4" {
		t.Fatalf("%+v", r.ReplyTo)
	}
	if code(second(sam.Announce(ctx, chat, "", Announce{Title: "A", Picture: p.file("b.txt", []byte("x"))}, Extra{}))) != "bad_announcement" {
		t.Fatal("a text went as the picture")
	}
	// What others send is looked at again.
	for raw, ok := range map[string]bool{`{"title":" "}`: false, `[1]`: false, `{"title":"A","button":"Go","url":"javascript:alert(1)"}`: true} {
		n := Body{News: json.RawMessage(raw)}.news()
		if (n != nil) != ok || n != nil && n.URL != "" {
			t.Errorf("%s: %+v", raw, n)
		}
	}
}
