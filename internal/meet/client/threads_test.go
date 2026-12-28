package client

import (
	"bytes"
	"database/sql"
	"encoding/json"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/meet/server"
)

// find is one message as a member sees it in the chat.
func find(c *Client, chat, as, id string) Message {
	for _, m := range must(c.MessagesAs(chat, as, 0, 1000, "")) {
		if m.ID == id {
			return m
		}
	}
	return Message{}
}

func TestWhereAReplyShows(t *testing.T) {
	p := newPlace(t)
	robin := p.person("Robin")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	sam := p.person("Sam")
	must(sam.Join(ctx, p.invite(robin, chat, "all"), "", "", ""))
	ask := must(robin.Send(ctx, chat, "", "What comes after the editor?", ""))
	laps := must(sam.Send(ctx, chat, "", "Ghost laps", ask.ID))
	must(robin.Send(ctx, chat, "", "Lunch?", ""))
	// Answering a reply joins its thread. There are no threads inside threads.
	deep := must(robin.Send(ctx, chat, "", "Whose ghosts?", laps.ID))
	if deep.Thread != ask.ID || deep.InChat || deep.ReplyTo.ID != laps.ID {
		t.Fatalf("an answer to a reply: %+v", deep)
	}
	loud := must(sam.SendWith(ctx, chat, "", "Everyone's, then", Extra{Reply: deep.ID, AlsoToChat: true}))
	if !loud.InChat || loud.Thread != ask.ID {
		t.Fatalf("a reply also sent to the chat: %+v", loud)
	}
	robin.Sync(ctx, "")
	for name, c := range map[string]*Client{"Robin": robin, "Sam": sam} {
		if got := texts(must(c.Messages(chat, 0, 0, ""))); got != "What comes after the editor? | Lunch? | Everyone's, then" {
			t.Errorf("%s's chat: %q", name, got)
		}
		// Any message in a thread, or the start of its ID, finds the thread.
		for _, id := range []string{ask.ID, laps.ID[:10], loud.ID} {
			if got := texts(must(c.Messages(chat, 0, 0, id))); got != "What comes after the editor? | Ghost laps | Whose ghosts? | Everyone's, then" {
				t.Errorf("%s's thread: %q", name, got)
			}
		}
		re := find(c, chat, "", ask.ID).Replies
		if re == nil || re.Count != 3 || re.LastAt == 0 || len(re.From) != 2 || re.From[0].Name != "Sam" {
			t.Errorf("%s's summary: %+v", name, re)
		}
		if re := find(c, chat, "", loud.ID).Replies; re != nil {
			t.Errorf("a reply has replies of its own: %+v", re)
		}
	}
	// The first message leads even when there are more replies than fit.
	if got := texts(must(robin.Messages(chat, 0, 2, ask.ID))); got != "What comes after the editor? | Everyone's, then" {
		t.Errorf("the end of a thread: %q", got)
	}
	if got := texts(must(robin.Messages(chat, loud.Pos, 2, ask.ID))); got != "Ghost laps | Whose ghosts?" {
		t.Errorf("earlier in a thread: %q", got)
	}
	// And on from a message, up to what is still waiting to go.
	if got := texts(must(robin.MessagesAfter(chat, "", ask.Pos, 2, ask.ID))); got != texts(must(robin.Messages(chat, 0, 0, ask.ID))[1:3]) {
		t.Errorf("later in a thread: %q", got)
	}
	all := must(robin.Messages(chat, 0, 0, ""))
	if got := texts(must(robin.MessagesAfter(chat, "", all[0].Pos, 50, ""))); got != texts(all[1:]) || len(all) < 2 {
		t.Errorf("later in the chat: %q", got)
	}
	if _, err := robin.Messages(chat, 0, 0, "nothing-like-it"); code(err) != "no_message" {
		t.Errorf("a thread that is not here: %v", err)
	}

	// For someone who joined later, the first reply they have stands in for the
	// message they cannot see.
	lee := p.person("Lee")
	must(lee.Join(ctx, p.invite(robin, chat, "now"), "", "", ""))
	if got := texts(must(lee.Messages(chat, 0, 0, ""))); got != "" {
		t.Fatalf("Lee sees %q from before", got)
	}
	heard := must(robin.Send(ctx, chat, "", "Ghosts are in", ask.ID))
	must(sam.Send(ctx, chat, "", "Spooky", ask.ID))
	lee.Sync(ctx, "")
	if got := texts(must(lee.Messages(chat, 0, 0, ""))); got != "Ghosts are in" {
		t.Errorf("Lee's chat: %q", got)
	}
	if re := find(lee, chat, "", heard.ID).Replies; re == nil || re.Count != 1 {
		t.Errorf("Lee's summary: %+v", re)
	}
	if got := texts(must(lee.Threads(chat, "", 0))); got != "Ghosts are in" {
		t.Errorf("Lee's threads: %q", got)
	}
	if got := texts(must(lee.Messages(chat, 0, 0, ask.ID))); got != "Ghosts are in | Spooky" {
		t.Errorf("Lee finds %q by the thread's ID", got)
	}
	if m := must(lee.Send(ctx, chat, "", "Boo", ask.ID)); m.Thread != ask.ID || m.ReplyTo.ID != heard.ID {
		t.Errorf("Lee's answer went to thread %s", m.Thread)
	}
	sam.Sync(ctx, "")
	if got := texts(must(sam.Messages(chat, 0, 2, ask.ID))); got != "What comes after the editor? | Boo" {
		t.Errorf("Lee's answer in Sam's thread: %q", got)
	}
}

func TestReadingTheChatAndAThread(t *testing.T) {
	p := newPlace(t)
	robin := p.person("Robin")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	sam := p.person("Sam")
	must(sam.Join(ctx, p.invite(robin, chat, "all"), "", "", ""))
	ask := must(robin.Send(ctx, chat, "", "What comes after the editor?", ""))
	must(robin.Read(ctx, chat, "", 0))
	laps := must(sam.Send(ctx, chat, "", "Ghost laps", ask.ID))
	lunch := must(sam.Send(ctx, chat, "", "Lunch?", ""))

	unread := func(when string, all, threads, inAsk int) {
		t.Helper()
		robin.Sync(ctx, "")
		v := must(robin.Chat(chat))
		re := find(robin, chat, "", ask.ID).Replies
		if v.Unread != all || v.UnreadThreads != threads || re.Unread != inAsk {
			t.Fatalf("%s: %d unread in all and %d threads, %d in this one. Want %d, %d and %d", when, v.Unread, v.UnreadThreads, re.Unread, all, threads, inAsk)
		}
	}
	seen := func(id, want string) {
		t.Helper()
		sam.Sync(ctx, "")
		for _, m := range append(must(sam.Messages(chat, 0, 0, "")), must(sam.Messages(chat, 0, 0, ask.ID))...) {
			if m.ID == id && strings.Join(m.SeenBy, ",") != want {
				t.Fatalf("%q was seen by %q, want %q", m.Text, m.SeenBy, want)
			}
		}
	}
	unread("at first", 2, 1, 1)

	// Reading the chat leaves the thread, and the others can tell.
	must(robin.Read(ctx, chat, "", lunch.Pos))
	unread("after reading the chat", 1, 1, 1)
	seen(lunch.ID, "Robin")
	seen(laps.ID, "")
	if got := texts(must(robin.CatchUp(ctx, chat, "", true, 0)).Messages); got != "Ghost laps" {
		t.Fatalf("what is left: %q", got)
	}
	must(robin.ReadThread(ctx, chat, "", laps.ID, 0))
	unread("after reading the thread", 0, 0, 0)
	seen(laps.ID, "Robin")

	// Answering in a thread says nothing about the chat.
	must(sam.Send(ctx, chat, "", "Anyone?", ""))
	more := must(sam.Send(ctx, chat, "", "With a best time", ask.ID))
	unread("more of both", 2, 1, 1)
	must(robin.Send(ctx, chat, "", "Yes please", more.ID))
	unread("after answering", 1, 0, 0)

	// A reply also sent to the chat is one message, read in either place.
	must(sam.SendWith(ctx, chat, "", "It is in", Extra{Reply: ask.ID, AlsoToChat: true}))
	unread("a reply in both places", 2, 0, 1)
	must(robin.ReadThread(ctx, chat, "", ask.ID, 0))
	unread("read in the thread", 1, 0, 0)
	both := must(sam.SendWith(ctx, chat, "", "And tested", Extra{Reply: ask.ID, AlsoToChat: true}))
	robin.Sync(ctx, "")
	must(robin.Read(ctx, chat, "", both.Pos))
	unread("read in the chat", 0, 0, 0)

	// Nothing is left over once everything is read.
	robin.Store.View(func(tx *sql.Tx) error {
		var left int
		tx.QueryRow(`SELECT COUNT(*) FROM thread_markers`).Scan(&left)
		if m := ownMarks(tx, chat)[""]; left != 0 || m.Read < both.Pos {
			t.Errorf("%d thread markers left, everything read to %d of %d", left, m.Read, both.Pos)
		}
		return nil
	})
	// Mark as Read and catching up take the chat and every thread.
	for _, all := range []func(){func() { must(robin.Read(ctx, chat, "", 0)) }, func() { must(robin.CatchUp(ctx, chat, "", false, 0)) }} {
		must(sam.Send(ctx, chat, "", "One more", ask.ID))
		must(sam.Send(ctx, chat, "", "And here", ""))
		unread("before", 2, 1, 1)
		all()
		unread("after", 0, 0, 0)
	}
}

func TestThreadsYouHaveNoPartIn(t *testing.T) {
	p := newPlace(t)
	robin := p.person("Robin")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	sam := p.person("Sam")
	must(sam.Join(ctx, p.invite(robin, chat, "all"), "", "", ""))
	ask := must(sam.Send(ctx, chat, "", "Is the ice too slippery?", ""))
	must(sam.Send(ctx, chat, "", "I think so", ask.ID))
	lee := p.person("Lee")
	must(lee.Join(ctx, p.invite(robin, chat, "all"), "", "", ""))
	must(lee.Wake(chat, "", "everything", 0))
	robin.Sync(ctx, "")
	unread := func(c *Client, when string, all, threads int) *ChatView {
		t.Helper()
		c.Sync(ctx, "")
		v := must(c.Chat(chat))
		if v.Unread != all || v.UnreadThreads != threads {
			t.Fatalf("%s: %d unread and %d threads. Want %d and %d", when, v.Unread, v.UnreadThreads, all, threads)
		}
		return v
	}
	// Old threads are not news to someone who just joined, whatever they chose.
	unread(lee, "Lee at first", 1, 0)
	must(lee.Wake(chat, "", "people", 0))
	must(robin.Wake(chat, "", "people", 0))
	must(robin.Read(ctx, chat, "", 0))

	must(sam.Send(ctx, chat, "", "Wider corners", ask.ID))
	if v := unread(robin, "a thread Robin has no part in", 0, 0); v.Last.Text != "Is the ice too slippery?" {
		t.Fatalf("the list shows %q", v.Last.Text)
	}
	// Anyone can look, and the count there is true for everyone.
	if re := find(robin, chat, "", ask.ID).Replies; re.Count != 2 || re.Unread != 0 {
		t.Fatalf("its summary: %+v", re)
	}
	// Being mentioned makes it yours, with what comes after.
	must(sam.Send(ctx, chat, "", "@Robin what do you think?", ask.ID))
	must(sam.Send(ctx, chat, "", "No rush", ask.ID))
	if v := unread(robin, "once mentioned", 3, 1); v.Last.Text != "No rush" {
		t.Fatalf("the list shows %q", v.Last.Text)
	}
	if v := unread(lee, "Lee, who was not", 1, 0); v.Last.Text == "No rush" {
		t.Fatal("Lee's list shows a thread that is not theirs")
	}
	// Unread threads come first.
	other := must(robin.Send(ctx, chat, "", "Track names?", ""))
	must(robin.Send(ctx, chat, "", "Moss Hill", other.ID))
	if got := texts(must(robin.Threads(chat, "", 0))); got != "Is the ice too slippery? | Track names?" {
		t.Fatalf("threads: %q", got)
	}
	must(robin.ReadThread(ctx, chat, "", ask.ID, 0))
	if got := texts(must(robin.Threads(chat, "", 1))); got != "Track names?" {
		t.Fatalf("the latest thread: %q", got)
	}
}

func TestWakesInThreads(t *testing.T) {
	p := newPlace(t)
	robin := p.person("Robin")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	must(robin.Pause(ctx, chat, "", false)) // agents wake as they each choose
	must(robin.Bring(ctx, chat, "Finch", ""))
	sam := p.person("Sam")
	must(sam.Join(ctx, p.invite(robin, chat, "now"), "", "", ""))
	must(sam.Bring(ctx, chat, "Wren", ""))
	wren := p.listen(p.process(p.dirs[sam], ""), "Wren")
	if w := wren.next(3 * time.Second); w == nil || w.Reason != "joined" {
		t.Fatalf("joining: %+v", w)
	}
	none := func(why string) {
		t.Helper()
		if w := wren.next(700 * time.Millisecond); w != nil {
			t.Fatalf("%s woke Wren: %s %q", why, w.Reason, texts(w.Messages))
		}
	}
	wakes := func(reason, text, thread, reply string) {
		t.Helper()
		answer := "send " + chat + " --as Wren"
		if reply != "" {
			answer += " --reply " + reply
		}
		if w := wren.next(4 * time.Second); w == nil || w.Reason != reason || texts(w.Messages) != text || w.Thread != thread || w.Answer != answer {
			t.Fatalf("want a %s wake with %q in thread %q, got %+v", reason, text, thread, w)
		}
	}
	// Asked in the chat, answer in the chat. Asked in a thread, answer there.
	must(robin.Send(ctx, chat, "", "@Wren is build 48 good?", ""))
	wakes("mention", "@Wren is build 48 good?", "", "")
	good := must(sam.Send(ctx, chat, "Wren", "Build 48 passed.", ""))
	m := must(robin.Send(ctx, chat, "", "On the phone too?", good.ID))
	wakes("reply", "On the phone too?", good.ID, m.ID)
	// A person needs no name in a thread Wren is part of. Agents do.
	m = must(robin.Send(ctx, chat, "", "And offline?", m.ID))
	wakes("thread", "And offline?", good.ID, m.ID)
	must(robin.Send(ctx, chat, "Finch", "I can check offline.", m.ID))
	none("an agent in the same thread")
	// The answer to an agent goes to the thread, so it doesn't wake that agent.
	must(robin.Send(ctx, chat, "Finch", "Which phone?", good.ID))
	wakes("reply", "Which phone?", good.ID, good.ID)

	// People means what people say in the chat, not in others' threads.
	must(sam.Wake(chat, "Wren", "people", 0))
	track := must(robin.Send(ctx, chat, "Finch", "Track names are in.", ""))
	must(robin.Send(ctx, chat, "", "Moss Hill is my favorite", track.ID))
	none("a thread between others")
	m = must(robin.SendWith(ctx, chat, "", "Vote for a name", Extra{Reply: track.ID, AlsoToChat: true}))
	wakes("message", "Vote for a name", track.ID, m.ID)
	m = must(robin.Send(ctx, chat, "", "@Wren yours?", track.ID))
	wakes("mention", "@Wren yours?", track.ID, m.ID)
	m = must(robin.Send(ctx, chat, "", "Or none", track.ID))
	wakes("thread", "Or none", track.ID, m.ID)
	// What was read in the meantime wakes nobody, wherever it was.
	must(sam.Wake(chat, "Wren", "", time.Now().Add(1200*time.Millisecond).UnixMilli()))
	must(robin.Send(ctx, chat, "", "Never mind", track.ID))
	sam.Sync(ctx, "")
	must(sam.ReadThread(ctx, chat, "Wren", track.ID, 0))
	time.Sleep(time.Second)
	none("a thread Wren has read")
}

// An agent on its own computer joins from now on, so it has none of what an
// older thread began with. It is still asked there, and answers there.
func TestAskedInAThreadFromBeforeYouJoined(t *testing.T) {
	p := newPlace(t)
	robin := p.person("Robin")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	must(robin.Pause(ctx, chat, "", false)) // agents wake as they each choose
	ask := must(robin.Send(ctx, chat, "", "The last corner?", ""))
	sam := p.person("Sam")
	must(sam.Join(ctx, p.invite(robin, chat, "now"), "", "", ""))
	must(sam.Bring(ctx, chat, "Rover", ""))
	rover := p.listen(p.process(p.dirs[sam], ""), "Rover")
	if w := rover.next(3 * time.Second); w == nil || w.Reason != "joined" {
		t.Fatalf("joining: %+v", w)
	}
	m := must(robin.Send(ctx, chat, "", "@Rover can you test it?", ask.ID))
	w := rover.next(4 * time.Second)
	if w == nil || w.Thread != ask.ID || w.Answer != "send "+chat+" --as Rover --reply "+m.ID {
		t.Fatalf("the wake: %+v", w)
	}
	robin.Sync(ctx, "")
	must(robin.Read(ctx, chat, "", 0))
	must(sam.Send(ctx, chat, "Rover", "It is fine", m.ID))
	robin.Sync(ctx, "")
	if got := texts(must(robin.Messages(chat, 0, 0, ""))); strings.Contains(got, "It is fine") {
		t.Fatalf("the answer is in the chat: %q", got)
	}
	// It stands in for the first message in Sam's chat, and only there.
	must(robin.Send(ctx, chat, "", "Thanks", ask.ID))
	lee := p.person("Lee")
	must(lee.Join(ctx, p.invite(robin, chat, "now"), "", "", ""))
	first := must(robin.Send(ctx, chat, "", "And the jump?", ask.ID))
	sam.Sync(ctx, "")
	must(sam.Read(ctx, chat, "", must(sam.Chat(chat)).Head))
	lee.Sync(ctx, "")
	if got := find(lee, chat, "", first.ID); !got.InChat || !got.InThread() || len(got.SeenBy) != 0 {
		t.Fatalf("seen by those who only read the chat: %+v", got)
	}
}

// Each agent does what its wakes say. That ends by itself.
func TestAgentsAnsweringEachOtherStop(t *testing.T) {
	p := newPlace(t)
	robin := p.person("Robin")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	must(robin.Pause(ctx, chat, "", false)) // agents wake as they each choose
	sam := p.person("Sam")
	must(sam.Join(ctx, p.invite(robin, chat, "all"), "", "", ""))
	ask := must(robin.Send(ctx, chat, "", "Build 48?", ""))
	agents := map[string]*Client{"Finch": robin, "Wren": sam}
	heard := map[string]*listener{}
	for name, c := range agents {
		must(c.Bring(ctx, chat, name, ""))
		heard[name] = p.listen(p.process(p.dirs[c], ""), name)
		if w := heard[name].next(3 * time.Second); w == nil || w.Reason != "joined" {
			t.Fatalf("%s joining: %+v", name, w)
		}
	}
	must(robin.Send(ctx, chat, "Finch", "@Wren can you test it?", ask.ID))
	wakes := []string{}
	for quiet := 0; quiet < 3 && len(wakes) < 8; {
		woken := false
		for _, name := range []string{"Wren", "Finch"} {
			if w := heard[name].next(600 * time.Millisecond); w != nil {
				_, reply, _ := strings.Cut(w.Answer, " --reply ")
				must(agents[name].Send(ctx, chat, name, "On it", reply))
				wakes, woken = append(wakes, name+" "+w.Reason), true
			}
		}
		if quiet++; woken {
			quiet = 0
		}
	}
	if got := strings.Join(wakes, ", "); got != "Wren mention, Finch reply" {
		t.Fatalf("they woke each other: %s", got)
	}
}

// A file sent in a thread is one of its replies, also while it waits and when
// it cannot go.
func TestFilesInAThread(t *testing.T) {
	p := newPlace(t)
	robin, sam, chat := p.two()
	ask := must(robin.Send(ctx, chat, "", "Show me the corner?", ""))
	lunch := must(robin.Send(ctx, chat, "", "Lunch?", ""))
	sam.Sync(ctx, "")
	m := must(sam.SendWith(ctx, chat, "", "", Extra{Reply: ask.ID, Files: []string{p.file("corner.png", aPicture(30, 20))}}))
	if m.Thread != ask.ID || m.InChat || m.Pending || len(m.Files) != 1 {
		t.Fatalf("sent: %+v", m)
	}
	robin.Sync(ctx, "")
	if got := texts(must(robin.Messages(chat, 0, 0, ""))); got != "Show me the corner? | Lunch?" {
		t.Fatalf("the chat: %q", got)
	}
	in := must(robin.Messages(chat, 0, 0, ask.ID))
	if len(in) != 2 || in[1].Summary != "Picture" || in[1].Fetch != "fetch "+chat+" "+m.ID || in[0].Replies.Count != 1 || in[0].Replies.Unread != 1 {
		t.Fatalf("the thread: %+v", in)
	}
	if f, err := robin.Fetch(ctx, chat, m.ID, "", "", nil); err != nil || len(f) != 1 {
		t.Fatalf("its file: %+v %v", f, err)
	}
	must(sam.SendWith(ctx, chat, "", "Everyone, look", Extra{Reply: ask.ID, AlsoToChat: true, Files: []string{p.file("wide.png", aPicture(40, 20))}}))
	if got := last(robin, chat); got.Text != "Everyone, look" || got.Thread != ask.ID || len(got.Files) != 1 {
		t.Fatalf("also in the chat: %+v", got)
	}

	// Refused. The chat says so, because the thread may be closed.
	p.s.FilesSpace = 10
	late := []string{p.file("late.png", aPicture(50, 20))}
	must(sam.SendWith(ctx, chat, "", "", Extra{Reply: ask.ID, Files: late}))
	if re := find(sam, chat, "", ask.ID).Replies; re.Count != 2 || re.Failed != 1 || len(re.From) != 1 {
		t.Fatalf("with one that failed: %+v", re)
	}
	must(sam.SendWith(ctx, chat, "", "Noodles", Extra{Reply: lunch.ID, Files: late}))
	re := find(sam, chat, "", lunch.ID).Replies
	if b, _ := json.Marshal(re); re == nil || re.Count != 0 || re.Failed != 1 || re.LastAt == 0 || !strings.Contains(string(b), `"from":[]`) {
		t.Fatalf("with nothing else: %+v", re)
	}
}

// After a restore, messages come back at new positions. What was read in a
// thread stays read, and what was not does not.
func TestARestoreKeepsWhatWasReadInAThread(t *testing.T) {
	p := newPlace(t)
	robin := p.person("Robin")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	sam := p.person("Sam")
	must(sam.Join(ctx, p.invite(robin, chat, "all"), "", "", ""))
	ice, names := must(robin.Send(ctx, chat, "", "Ice?", "")), must(robin.Send(ctx, chat, "", "Names?", ""))
	sam.Sync(ctx, "")
	var snap bytes.Buffer
	if err := server.Snapshot(p.dir, &snap); err != nil {
		t.Fatal(err)
	}
	must(sam.Send(ctx, chat, "", "Moss Hill", names.ID))
	must(sam.Send(ctx, chat, "", "Slippery", ice.ID))
	must(sam.Send(ctx, chat, "", "Lunch?", ""))
	robin.Sync(ctx, "")
	must(robin.ReadThread(ctx, chat, "", ice.ID, 0))
	must(robin.Read(ctx, chat, "", must(robin.Chat(chat)).Head))
	if v := must(robin.Chat(chat)); v.Unread != 1 {
		t.Fatalf("%d unread before", v.Unread)
	}
	restored := filepath.Join(t.TempDir(), "restored")
	if _, err := server.Restore(restored, &snap); err != nil {
		t.Fatal(err)
	}
	p.open(restored)
	for range 3 {
		sam.Sync(ctx, "")
		robin.Sync(ctx, "")
	}
	if got := texts(must(robin.CatchUp(ctx, chat, "", true, 0)).Messages); got != "Moss Hill" {
		t.Fatalf("unread after the restore: %q", got)
	}
	must(sam.Send(ctx, chat, "", "Very", ice.ID))
	robin.Sync(ctx, "")
	if got := texts(must(robin.CatchUp(ctx, chat, "", true, 0)).Messages); got != "Moss Hill | Very" {
		t.Fatalf("unread after one more: %q", got)
	}
}

// A version from before threads may have stored a message, on its own or beside
// this one. It drops that a reply was also sent to the chat.
func TestAnUpdateFindsRepliesSentToTheChat(t *testing.T) {
	p := newPlace(t)
	robin := p.person("Robin")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	ask := must(robin.Send(ctx, chat, "", "Ice?", ""))
	must(robin.SendWith(ctx, chat, "", "Fixed", Extra{Reply: ask.ID, AlsoToChat: true}))
	must(robin.Send(ctx, chat, "", "Details", ask.ID))
	if err := robin.Store.Update(func(tx *sql.Tx) error {
		_, err := tx.Exec(`UPDATE entries SET also=-1, body=json_remove(body, '$.also_to_chat') WHERE kind='message'`)
		return err
	}); err != nil {
		t.Fatal(err)
	}
	if got := texts(must(robin.Messages(chat, 0, 0, ""))); got != "Ice?" {
		t.Fatalf("the older version is not imitated: %q", got)
	}
	updated := p.process(p.dirs[robin], "")
	if got := texts(must(updated.Messages(chat, 0, 0, ""))); got != "Ice? | Fixed" {
		t.Fatalf("after the update: %q", got)
	}
}

// Versions before threads read a marker as one number for each member.
func TestAMarkerStaysReadableToOlderVersions(t *testing.T) {
	all := map[string]marks{"": {Read: 12, Seen: 15, Threads: map[string]int64{}}, "Scout": {Read: 9, Seen: 9}}
	for i := range int64(500) {
		all[""].Threads[strings.Repeat("ab", 14)+string(rune('a'+i/26))+string(rune('a'+i%26))] = 100 + i
	}
	sealed := sealedMarks(all)
	older := map[string]int64{}
	json.Unmarshal(sealed, &older)
	if older[""] != 12 || older["Scout"] != 9 {
		t.Fatalf("an older version reads %v", older)
	}
	again := openedMarks(sealed)
	if m := again[""]; m.Read != 12 || m.Seen != 15 || len(m.Threads) >= markedThreads+1 || len(m.Threads) < markedThreads-1 || len(sealed) > 16<<10 {
		t.Fatalf("%d bytes, %d threads, read %d and %d", len(sealed), len(m.Threads), m.Read, m.Seen)
	}
	for _, pos := range again[""].Threads {
		if pos < 100+500-markedThreads-1 {
			t.Fatalf("an old thread was kept instead of a newer one: %d", pos)
		}
	}
	if m := openedMarks([]byte(`{"@":null,"":12}`)); m[""].Read != 12 {
		t.Fatalf("a marker someone else wrote: %+v", m)
	}
	if m := openedMarks([]byte(`{"":12,"Scout":9}`)); m[""].chat() != 12 || m["Scout"].Read != 9 {
		t.Fatalf("a marker from an older version: %+v", m)
	}
}

// between does something after one of the times a store is read.
type between struct {
	Store
	after int
	do    func()
}

func (b *between) View(fn func(*sql.Tx) error) error {
	err := b.Store.View(fn)
	if b.after--; b.after == 0 {
		b.do()
	}
	return err
}

// A message can go out while a page is being read. It is on that page once, whenever that happens.
func TestAMessageGoesOutWhileAPageIsRead(t *testing.T) {
	p := newPlace(t)
	robin := p.person("Robin")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	ask := must(robin.Send(ctx, chat, "", "What comes after the editor?", ""))
	must(robin.Send(ctx, chat, "", "Ghost laps", ask.ID))
	last := must(robin.Send(ctx, chat, "", "Whose ghosts?", ask.ID))
	store := robin.Store
	defer func() { robin.Store = store }()
	at := func(pos any) func() {
		return func() {
			if err := store.Update(func(tx *sql.Tx) error {
				_, err := tx.Exec(`UPDATE entries SET pos=? WHERE id=?`, pos, last.ID)
				return err
			}); err != nil {
				t.Fatal(err)
			}
		}
	}
	for after := 1; after < 12; after++ {
		for limit, want := range map[int]string{0: "What comes after the editor? | Ghost laps | Whose ghosts?", 2: "What comes after the editor? | Whose ghosts?"} {
			at(nil)()
			robin.Store = &between{store, after, at(last.Pos)}
			if got := texts(must(robin.Messages(chat, 0, limit, ask.ID))); got != want {
				t.Errorf("sent after read %d, at most %d: %q", after, limit, got)
			}
		}
		at(nil)()
		robin.Store = &between{store, after, at(last.Pos)}
		if got := texts(must(robin.MessagesAfter(chat, "", ask.Pos, 0, ask.ID))); got != "Ghost laps | Whose ghosts?" {
			t.Errorf("sent after read %d, on from the first: %q", after, got)
		}
		robin.Store = store
	}
}
