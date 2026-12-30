package client

import (
	"database/sql"
	"encoding/json"
	"slices"
	"strings"
	"testing"
	"time"
)

func (p *place) question(c *Client, chat, as, id string) *Question {
	p.t.Helper()
	c.Sync(ctx, chat)
	m, err := c.wholeMessage(chat, as, id)
	if err != nil || m.Question == nil {
		p.t.Fatalf("no question: %+v %v", m, err)
	}
	return m.Question
}

func TestReadQuestion(t *testing.T) {
	q := must(ReadQuestion("# Which look for the start screen?\nAll run at **60 fps**.\n\n![Side by side](all.png)\n\n```sh\n- [ ] no choice\n```\n\n- [ ] Painterly ![](a b.png) (suggested)\n" +
		"- [x] **Pixel.** Quick, `16x16`: good\n  ![](<my pixel.png>)\n  About a week.\n\n  And a line.\n- [ ] Flat\n\nIf nobody answers: I start on Painterly.\nThen I show you.\n"))
	if q.Title != "Which look for the start screen?" || !strings.Contains(q.Body, "- [ ] no choice") || !strings.Contains(q.Body, "![Side by side](all.png)") || q.Otherwise != "I start on Painterly.\nThen I show you." {
		t.Fatalf("%+v", q)
	}
	if len(q.Choices) != 3 || q.Choices[1] != (AskChoice{Text: "**Pixel.** Quick, `16x16`: good", Picture: "my pixel.png", About: "About a week.\n\nAnd a line."}) || !q.Choices[0].Suggested || q.Choices[2].Text != "Flat" {
		t.Fatalf("%+v", q.Choices)
	}
	for _, x := range []struct{ text, says string }{
		{"Which look?\n- [ ] A", "Begin with #"},
		{"# Which?\n- [ ] A\n- [ ] B\nI like A.", "“I like A.” comes after the choices"},
		{"# Which?\n- [ ] A ![](a.png) ![](b.png)", "one picture"},
	} {
		if _, err := ReadQuestion(x.text); code(err) != "bad_question" || !strings.Contains(err.Error(), x.says) {
			t.Errorf("%q: %v", x.text, err)
		}
	}
	for _, x := range []struct {
		q    Ask
		says string
	}{
		{Ask{Title: "Which?", Choices: []AskChoice{{Text: "A"}, {Text: "a"}}}, "Two choices"},
		{Ask{Title: "Which?", Choices: []AskChoice{{Text: "A", Suggested: true}, {Text: "B", Suggested: true}}}, "Suggest one"},
		{Ask{Title: strings.Repeat("a", 301)}, "longer than 300"},
		{Ask{Title: " "}, "no question"},
	} {
		if err := x.q.check(); err == nil || !strings.Contains(err.Error(), x.says) {
			t.Errorf("%+v: %v", x.q, err)
		}
	}
}

// An agent asks two people with pictures, each answers their own way, it wakes
// for that although agents wait for their name, and it closes the question.
func TestAskAnswerClose(t *testing.T) {
	p := newPlace(t)
	chat, all := p.meet("Sam", "Robin", "Mina")
	sam, robin, mina := all[0], all[1], all[2]
	must(sam.Pause(ctx, chat, "", true))
	must(sam.Bring(ctx, chat, "Wren", ""))
	wren := p.process(sam.Store.Dir(), "")
	l := p.listen(wren, "Wren")
	a, b := p.file("a.png", aPicture(40, 30)), p.file("b.txt", []byte("notes"))
	q := must(ReadQuestion("# Which look?\nSee ![before](" + a + ") and **after**.\n- [ ] Painterly ![](" + a + ") (suggested)\n  A week.\n- [ ] Pixel ![](" + b + ")\n\nIf nobody answers: Painterly."))
	q.To = []string{"Sam", "@robin"}
	m := must(wren.Ask(ctx, chat, "Wren", *q, Extra{}))
	if len(m.Files) != 2 || !m.Files[0].Placed || !m.Files[1].Placed || m.Question.Choices[0].File != m.Files[0].ID || !strings.Contains(m.Question.Body, "![before](file:"+m.Files[0].ID+")") {
		t.Fatalf("%+v %+v", m.Files, m.Question)
	}
	if want := "**Which look?**\n\nSee before and **after**.\n\n1. Painterly (suggested)\n   A week.\n2. Pixel\n\nFor Sam and robin. If nobody answers: Painterly."; m.Text != want {
		t.Fatalf("%q", m.Text)
	}
	at := p.question(robin, chat, "", m.ID)
	if at.Asked != 2 || at.Answered != 0 || !at.Waiting || at.CanClose || len(at.For) != 2 {
		t.Fatalf("%+v", at)
	}
	if v := must(robin.Chat(chat)); v.Asks == nil || v.Asks.Message != m.ID || v.Asks.Pos != m.Pos || v.Asks.Thread != "" || v.Asks.Title != "Which look?" || v.Asks.From.Name != "Wren" || v.Unread != 1 {
		t.Fatalf("%+v", v.Asks)
	}
	if p.question(mina, chat, "", m.ID).Waiting || must(mina.Chat(chat)).Asks != nil {
		t.Fatal("Mina was not asked")
	}

	// A choice with a note. Saying it again posts nothing.
	must(robin.Answer(ctx, chat, "", m.ID, Given{Choices: []int{0}, Text: " With **bold** shapes.\n\nPlease. "}))
	n := len(p.serverLog(robin, chat))
	must(robin.Answer(ctx, chat, "", m.ID, Given{Choices: []int{0}, Text: "With **bold** shapes.\n\nPlease."}))
	if len(p.serverLog(robin, chat)) != n {
		t.Fatal("the same answer went twice")
	}
	w := l.next(5 * time.Second)
	if w == nil || w.Reason != "answer" || w.Answer != "close "+chat+" "+m.ID+" --as Wren" || len(w.Messages) != 1 || w.Messages[0].Question.Answered != 1 || w.Messages[0].Question.Answers[0].Text != "With **bold** shapes.\n\nPlease." || w.Messages[0].Question.Choices[0].By[0].Name != "Robin" {
		t.Fatalf("%+v", w)
	}
	if v := must(robin.Chat(chat)); v.Asks != nil {
		t.Fatal("it still asks Robin")
	}
	// Nobody else has anything to read, and the chat stays where it was.
	mina.Sync(ctx, chat)
	if v := must(mina.Chat(chat)); v.Unread != 1 || v.Last.ID != m.ID {
		t.Fatalf("%+v", v)
	}
	// Whoever wasn't asked can answer too, and isn't counted.
	must(mina.Answer(ctx, chat, "", m.ID, Given{Text: "Neither"}))
	if at = p.question(sam, chat, "", m.ID); at.Answered != 1 || len(at.Answers) != 2 || !at.CanClose || !at.Waiting {
		t.Fatalf("%+v", at)
	}
	// Changed, taken back, and passed.
	must(robin.Answer(ctx, chat, "", m.ID, Given{Choices: []int{1}}))
	if at = p.question(sam, chat, "", m.ID); len(at.Choices[0].By) != 0 || at.Choices[1].By[0].Name != "Robin" {
		t.Fatalf("%+v", at.Choices)
	}
	must(robin.Answer(ctx, chat, "", m.ID, Given{}))
	if at = p.question(robin, chat, "", m.ID); at.Mine != nil || !at.Waiting || at.Answered != 0 {
		t.Fatalf("%+v", at)
	}
	must(robin.Answer(ctx, chat, "", m.ID, Given{Pass: true}))
	if at = p.question(robin, chat, "", m.ID); at.Waiting || at.Answered != 1 || !at.Mine.Pass {
		t.Fatalf("%+v", at)
	}
	for _, x := range []struct {
		err  error
		want string
	}{
		{second(robin.Answer(ctx, chat, "", m.ID, Given{Choices: []int{0, 1}})), "bad_answer"},
		{second(robin.Answer(ctx, chat, "", m.ID, Given{Choices: []int{2}})), "bad_answer"},
		{second(robin.CloseQuestion(ctx, chat, "", m.ID, Given{Text: "Done"})), "not_yours"},
		{second(wren.Edit(ctx, chat, "Wren", m.ID, "Which?")), "is_question"},
	} {
		if code(x.err) != x.want {
			t.Errorf("%v, want %s", x.err, x.want)
		}
	}

	must(wren.CloseQuestion(ctx, chat, "Wren", m.ID, Given{Choices: []int{0}, Text: "Bold shapes go on the menu."}))
	at = p.question(sam, chat, "", m.ID)
	if at.Closed == nil || at.Closed.By.Name != "Wren" || !slices.Equal(at.Closed.Choices, []int{1}) || at.Waiting || at.CanClose || must(sam.Chat(chat)).Asks != nil {
		t.Fatalf("%+v", at)
	}
	if err := second(sam.Answer(ctx, chat, "", m.ID, Given{Choices: []int{0}})); code(err) != "closed" {
		t.Fatal(err)
	}
}

// Everyone is asked when nobody is named, a reply under it is an answer, and a
// person closes what their own agent asked.
func TestAskEveryone(t *testing.T) {
	p := newPlace(t)
	chat, all := p.meet("Sam", "Robin")
	sam, robin := all[0], all[1]
	must(sam.Bring(ctx, chat, "Wren", ""))
	must(sam.Bring(ctx, chat, "Finch", ""))
	m := must(sam.Ask(ctx, chat, "Wren", Ask{Title: "What should the corner be called?"}, Extra{}))
	if m.Question.Asked != 2 || len(m.Question.For) != 0 || !m.Everyone {
		t.Fatalf("%+v", m.Question)
	}
	robin.Sync(ctx, chat)
	must(robin.Send(ctx, chat, "", "Keeper's Bend, see my drawing", m.ID))
	if at := p.question(sam, chat, "", m.ID); at.Answered != 1 || !at.Waiting {
		t.Fatalf("%+v", at)
	}
	yours, asked, err := sam.Questions("", "")
	if err != nil || len(yours) != 1 || len(asked) != 0 || yours[0].Message.ID != m.ID {
		t.Fatal(yours, asked, err)
	}
	if _, asked, _ = sam.Questions(chat, "Wren"); len(asked) != 1 {
		t.Fatal(asked)
	}
	if err := second(sam.CloseQuestion(ctx, chat, "Finch", m.ID, Given{Text: "x"})); code(err) != "not_yours" {
		t.Fatal(err)
	}
	must(sam.CloseQuestion(ctx, chat, "", m.ID, Given{Text: "Answered in the thread."}))
	if at := p.question(robin, chat, "", m.ID); at.Closed == nil || at.Answered != 1 || at.Closed.By.Name != "Sam" || at.Closed.Text != "Answered in the thread." {
		t.Fatalf("%+v", at)
	}
	if err := second(sam.Ask(ctx, chat, "Wren", Ask{Title: "Which?", To: []string{"Nobody"}}, Extra{})); code(err) != "no_member" {
		t.Fatal(err)
	}
	if err := second(sam.Ask(ctx, chat, "Wren", Ask{Title: "Which?", Body: "![](https://example.org/a.png)"}, Extra{})); code(err) != "bad_question" {
		t.Fatal(err)
	}
}

// What a version before this one stored of a question and its answers is read
// again, once, and it never showed either as something it can't show.
func TestQuestionsFromBeforeTheUpdate(t *testing.T) {
	p := newPlace(t)
	chat, all := p.meet("Sam", "Robin")
	sam, robin := all[0], all[1]
	must(sam.Bring(ctx, chat, "Wren", ""))
	m := must(sam.Ask(ctx, chat, "Wren", Ask{Title: "Which look?", Choices: []AskChoice{{Text: "A"}, {Text: "B"}}}, Extra{}))
	must(sam.Answer(ctx, chat, "", m.ID, Given{Choices: []int{1}}))
	robin.Sync(ctx, chat)
	forget := func() {
		robin.Store.Update(func(tx *sql.Tx) error {
			for _, field := range []string{"questions", "answer"} {
				if _, err := tx.Exec(`UPDATE entries SET body=json_remove(body, '$.' || ?) WHERE body<>''`, field); err != nil {
					t.Fatal(err)
				}
			}
			return nil
		})
	}
	robin.Store.Update(func(tx *sql.Tx) error {
		_, err := tx.Exec(`DELETE FROM config WHERE key=?`, questionsReadConfig)
		return err
	})
	forget()
	old := must(robin.wholeMessage(chat, "", m.ID))
	if old.Question != nil || !strings.HasPrefix(old.Text, "**Which look?**") || len(old.Reactions) != 0 {
		t.Fatalf("%+v", old)
	}
	for range 2 { // the second time by the answer alone
		if err := reopen(robin.Store); err != nil {
			t.Fatal(err)
		}
		if at := p.question(robin, chat, "", m.ID); at.Answered != 1 || at.Choices[1].By[0].Name != "Sam" {
			t.Fatalf("%+v", at)
		}
		before := robin.Store.Version()
		must(0, reopen(robin.Store))
		if robin.Store.Version() != before {
			t.Fatal("it is read again and again")
		}
		forget()
	}
}

// Whoever wrote it, a card has only what it has a place for.
func TestQuestionFromElsewhere(t *testing.T) {
	q := &card{Title: "x", Choices: []option{{Text: "a"}, {Text: "b"}}}
	if g := q.fits(given{Choices: []int{5, -1, 1, 0}, Pass: true}); !slices.Equal(g.Choices, []int{1}) || g.Pass {
		t.Fatalf("%+v", g)
	}
	raw, _ := json.Marshal([]card{*q, *q})
	if (Body{Questions: raw}).question() != nil {
		t.Fatal("two questions are for a later version")
	}
}

// What is written in a notification of a question answers it, once. When it no
// longer waits, the words are a message, so they are never lost.
func TestANotificationAnswersAQuestion(t *testing.T) {
	p := newPlace(t)
	chat, all := p.meet("Sam", "Robin", "Mina")
	sam, robin, mina := all[0], all[1], all[2]
	m := must(sam.Ask(ctx, chat, "", Ask{Title: "Which look?", To: []string{"Robin"}, Choices: []AskChoice{{Text: "Painterly"}, {Text: "Flat"}}}, Extra{}))
	p.question(robin, chat, "", m.ID)
	written := Extra{ID: strings.Repeat("ab", 16), Seen: m.ID}
	for range 2 {
		if got := must(robin.SendWith(ctx, chat, "", " Flat, with **bold** shapes ", written)); got.ID != m.ID || got.Question.Mine == nil || got.Question.Mine.Text != "Flat, with **bold** shapes" || got.Question.Pending {
			t.Fatalf("%+v", got.Question)
		}
	}
	if v := must(robin.Chat(chat)); v.Unread != 0 || v.Asks != nil {
		t.Fatalf("%+v", v)
	}
	if at := p.question(sam, chat, "", m.ID); at.Answered != 1 || len(at.Answers) != 1 {
		t.Fatalf("%+v", at)
	}
	// Robin has answered, and Mina wasn't asked.
	must(robin.SendWith(ctx, chat, "", "And soon", Extra{Seen: m.ID}))
	p.question(mina, chat, "", m.ID)
	must(mina.SendWith(ctx, chat, "", "Nice", Extra{Seen: m.ID}))

	// In a thread, without a server at first.
	in := must(sam.Ask(ctx, chat, "", Ask{Title: "Ready?"}, Extra{Reply: m.ID}))
	p.question(robin, chat, "", in.ID)
	p.down.Store(true)
	written = Extra{ID: strings.Repeat("cd", 16), Reply: m.ID, Seen: in.ID}
	if got := must(robin.SendWith(ctx, chat, "", "Almost", written)); got.ID != in.ID || !got.Question.Pending {
		t.Fatalf("%+v", got.Question)
	}
	p.down.Store(false)
	if got := must(robin.SendWith(ctx, chat, "", "Almost", written)); got.Question.Pending || got.Question.Mine.Text != "Almost" {
		t.Fatalf("%+v", got.Question)
	}

	must(sam.CloseQuestion(ctx, chat, "", in.ID, Given{Text: "Tomorrow"}))
	p.question(mina, chat, "", in.ID)
	must(mina.SendWith(ctx, chat, "", "Too late?", Extra{Reply: m.ID, Seen: in.ID}))
	sam.Sync(ctx, chat)
	if got := texts(must(sam.Messages(chat, 0, 0, ""))); !strings.HasSuffix(got, " | And soon | Nice") {
		t.Fatal(got)
	}
	if got := texts(must(sam.Messages(chat, 0, 0, m.ID))); !strings.HasSuffix(got, " | Too late?") {
		t.Fatal(got)
	}
}
