package server

// "Prove first" in docs/plans/active/people-and-groups.md, over real HTTP like
// the tests in safety_test.go, with what a member of a group could send.

import (
	"bytes"
	"database/sql"
	"encoding/json"
	"io"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/meet/proto"
)

// tick lets time pass, so that before and after are not the same moment.
func (w *world) tick() int64 {
	w.mu.Lock()
	defer w.mu.Unlock()
	w.now = w.now.Add(time.Second)
	return w.now.UnixMilli()
}

// room is a chat beside others, as whoever knows its key has it.
type room struct {
	proto.StartChat
	key []byte
}

// at is the same person in another chat of the group.
func (p *who) at(r room) *who {
	q := *p
	q.chat, q.key = r.Chat, r.key
	return &q
}

func (p *who) place(chat, id, seat string, since int64) proto.Place {
	x := proto.Place{ID: id, Seat: seat, By: p.id, Since: since}
	proto.SignPlace(p.private, chat, &x)
	return x
}

func (p *who) about(r room) *proto.Sealed {
	plain, _ := json.Marshal(map[string]any{"key": r.key, "title": "Sound"})
	s, _ := proto.Seal(p.key, 1, p.private, proto.ForAbout, r.Chat, p.id, "", plain)
	return &s
}

// startIn starts a chat beside p's, with the others in it.
func (w *world) startIn(p *who, open bool, others ...*who) room {
	w.t.Helper()
	r := room{key: cryptokit.Random(32)}
	r.StartChat = proto.StartChat{Group: p.chat, Starter: p.id, Open: open, KeyID: proto.KeyID(r.key)}
	r.Chat = proto.ChatIn(r.Group, r.Starter, r.Open, r.KeyID)
	if open {
		r.About = p.about(r)
	}
	card := p.at(r).seal(proto.ForCard, "", `{"person":"Robin"}`)
	r.Card = &card
	own := p.place(r.Chat, r.Chat, p.id, 0)
	r.Place = &own
	if code, _, b := w.do("POST", "/v1/chats/"+p.chat+"/chats", p.cred, r.StartChat, nil); code != 200 {
		w.t.Fatalf("start in a group: %d %s", code, b)
	}
	for _, o := range others {
		w.add(p.at(r), o, 0)
	}
	return r
}

func (w *world) give(p *who, places ...proto.Place) string {
	for i := range places {
		places[i].Box = []byte("sealed to them")
	}
	_, code, _ := w.do("POST", "/v1/chats/"+p.chat+"/places", p.cred, proto.PlacesRequest{Places: places}, nil)
	return code
}

// add puts someone in a chat as p, reading from the given time.
func (w *world) add(p, whom *who, since int64) {
	w.t.Helper()
	if code := w.give(p, p.place(p.chat, cryptokit.ID(), whom.id, since)); code != "" {
		w.t.Fatalf("add: %q", code)
	}
}

func (w *world) enter(p *who, r room) *who {
	w.t.Helper()
	w.add(p.at(r), p, 0)
	return p.at(r)
}

func (w *world) state(p *who) (st proto.StateResponse, code string) {
	_, code, _ = w.do("GET", "/v1/chats/"+p.chat+"/state", p.cred, nil, &st)
	return
}

func (w *world) endPlace(actor *who, target string) string {
	st, _ := w.state(actor)
	place := ""
	for _, s := range st.Seats {
		if s.ID == target {
			place = s.Place
		}
	}
	sig, _ := proto.SignEndPlace(actor.private, actor.chat, actor.id, target, place)
	_, code, _ := w.do("POST", "/v1/chats/"+actor.chat+"/seats/"+target+"/end", actor.cred, proto.EndRequest{Sig: sig, Place: place}, nil)
	return code
}

func (w *world) chats(p *who) (r proto.GroupChats) {
	w.t.Helper()
	if _, code, _ := w.do("GET", "/v1/chats/"+p.chat+"/chats", p.cred, nil, &r); code != "" {
		w.t.Fatalf("the group's chats: %q", code)
	}
	return
}

// sees reports whether a post reaches p by the log, from wherever p asks.
func (w *world) sees(p *who, id string) bool {
	for _, after := range []int64{0, -5, 1, 2} {
		res, _ := w.log(p, after)
		for _, e := range res.Entries {
			if e.ID == id {
				return true
			}
		}
	}
	return false
}

func silent(t *testing.T, name string, ch <-chan proto.StreamEvent) {
	t.Helper()
	select {
	case ev, open := <-ch:
		if open {
			t.Errorf("%s heard %+v", name, ev)
		}
	case <-time.After(150 * time.Millisecond):
	}
}

// Someone in the group who isn't in an unlisted chat can't read it, learn its
// name or tell that it exists, though they hold every key the group gave them
// and are told its ID.
func TestAnUnlistedChatIsHiddenFromTheGroup(t *testing.T) {
	w := newWorld(t)
	robin := w.start()
	sam, lee := w.mustJoin(robin, "all"), w.mustJoin(robin, "all")
	sound := w.startIn(robin, true)
	w.enter(lee, sound)
	before, _ := w.state(lee)
	streams := map[string]<-chan proto.StreamEvent{"the group": w.stream(lee), "an open chat": w.stream(lee.at(sound))}
	for _, s := range streams {
		next(t, s)
	}

	ideas := w.startIn(robin, false, sam)
	secret, _ := w.post(robin.at(ideas), "a surprise for Lee")
	w.post(sam.at(ideas), "good idea")
	file := w.putFile(robin.at(ideas), 100)

	for name, s := range streams {
		silent(t, name, s)
	}
	if after, _ := w.state(lee); after.Rev != before.Rev || after.Head != before.Head || len(after.Seats) != len(before.Seats) {
		t.Errorf("the group's first chat moved: %+v, then %+v", before, after)
	}
	for _, p := range []*who{robin, sam} {
		if n := len(w.chats(p).Chats); n != 2 {
			t.Errorf("someone who is in it sees %d chats", n)
		}
	}
	list := w.chats(lee)
	if len(list.Chats) != 1 || list.Chats[0].Chat != sound.Chat {
		t.Errorf("Lee's list: %+v", list)
	}
	_, _, raw := w.do("GET", "/v1/chats/"+lee.chat+"/chats", lee.cred, nil, nil)
	if bytes.Contains(raw, []byte(ideas.Chat)) {
		t.Error("Lee's list names it")
	}

	// Told its ID, Lee gets the answers that a chat that never was gives.
	key := cryptokit.Random(32)
	guess := lee.at(room{proto.StartChat{Chat: ideas.Chat}, key})
	id := cryptokit.ID()
	sig, _ := proto.SignEndPlace(lee.private, ideas.Chat, lee.id, robin.id, ideas.Chat)
	groupSig, _ := proto.SignEnd(lee.private, ideas.Chat, lee.id, lee.id)
	mine := lee.place(ideas.Chat, cryptokit.ID(), lee.id, 0)
	mine.Box = []byte("x")
	started := ideas.StartChat
	started.KeyID = proto.KeyID(key)
	linkID, proof, _, _ := proto.LinkParts(cryptokit.Random(32))
	invented := cryptokit.ID()
	for _, r := range []struct {
		method, path string
		in           any
	}{
		{"GET", "/log?after=0", nil},
		{"GET", "/state", nil},
		{"GET", "/chats", nil},
		{"POST", "/chats", started},
		{"POST", "/log", proto.PostRequest{ID: id, Body: guess.seal(proto.ForEntry, id, "hi")}},
		{"POST", "/places", proto.PlacesRequest{Places: []proto.Place{mine}}},
		{"PUT", "/about", proto.PutAbout{About: *lee.about(room{proto.StartChat{Chat: ideas.Chat}, key})}},
		{"PUT", "/seat", proto.PutSeat{}},
		{"PUT", "/push", proto.PutChatPush{Token: strings.Repeat("ab", 32), Environment: "production", Tag: cryptokit.ID()}},
		{"POST", "/links", proto.CreateLink{ID: linkID, ProofHash: cryptokit.Hash(proof), Note: []byte("x"), History: "all"}},
		{"POST", "/seats/" + robin.id + "/end", proto.EndRequest{Sig: sig, Place: ideas.Chat}},
		{"POST", "/seats/" + lee.id + "/end", proto.EndRequest{Sig: groupSig}},
		{"POST", "/files", proto.BeginFile{ID: cryptokit.ID(), Size: 10}},
		{"GET", "/files/" + file + "/0", nil},
		{"POST", "/asks", proto.AskFile{File: file}},
		{"POST", "/replay", proto.ReplayRequest{Start: &started, Places: []proto.Entry{{ID: mine.ID, Kind: proto.Joined, Seat: lee.id, By: lee.id, Sig: mine.Sig}}}},
	} {
		code, refusal, real := w.do(r.method, "/v1/chats/"+ideas.Chat+r.path, lee.cred, r.in, nil)
		_, _, fake := w.do(r.method, "/v1/chats/"+invented+r.path, lee.cred, r.in, nil)
		if code != 404 || refusal != proto.ErrNotFound || !bytes.Equal(real, fake) {
			t.Errorf("%s %s: %d %s, and an invented chat answered %s", r.method, r.path, code, real, fake)
		}
	}
	if ev := next(t, w.stream(guess)); ev.Chats[0].Gone != proto.ErrNotFound || ev.Chats[0].Head != 0 {
		t.Errorf("Lee's stream of it: %+v", ev)
	}
	// Starting it through the group, with every part but the key, tells nothing.
	for _, chat := range []string{ideas.Chat, invented} {
		x := started
		x.Chat = chat
		if _, code, _ := w.do("POST", "/v1/chats/"+lee.chat+"/chats", lee.cred, x, nil); code != proto.ErrBadRequest {
			t.Errorf("starting it again: %q", code)
		}
	}
	// None of Lee's keys open what is in it.
	res, _ := w.log(sam.at(ideas), 0)
	for _, e := range res.Entries {
		if e.ID != secret {
			continue
		}
		for name, k := range map[string][]byte{"the group's": lee.key, "an open chat's": sound.key} {
			if _, err := proto.Open(k, *e.Body, proto.ForEntry, ideas.Chat, e.Seat, e.ID); err == nil {
				t.Errorf("%s key opens it", name)
			}
		}
	}
	// Once added, from now on, Lee has it, and nothing from before.
	now := w.tick()
	w.add(sam.at(ideas), lee, now)
	w.tick()
	later, _ := w.post(robin.at(ideas), "happy birthday")
	if w.sees(lee.at(ideas), secret) || !w.sees(lee.at(ideas), later) {
		t.Error("added from now on, Lee sees what was said before, or not what is said now")
	}
	if n := len(w.chats(lee).Chats); n != 2 {
		t.Errorf("and lists %d chats", n)
	}
}

// putFile uploads a file and posts it, and returns its ID.
func (w *world) putFile(p *who, size int64) string {
	w.t.Helper()
	id := cryptokit.ID()
	if _, code, _ := w.do("POST", "/v1/chats/"+p.chat+"/files", p.cred, proto.BeginFile{ID: id, Size: size}, nil); code != "" {
		w.t.Fatalf("a file: %q", code)
	}
	req, _ := http.NewRequest("PUT", w.url+"/v1/chats/"+p.chat+"/files/"+id+"/0", bytes.NewReader(make([]byte, proto.PieceSize(size, 0))))
	req.Header.Set("Authorization", "Bearer "+p.cred)
	res, err := http.DefaultClient.Do(req)
	if err != nil || res.StatusCode != 200 {
		w.t.Fatalf("a piece: %v %v", err, res)
	}
	res.Body.Close()
	post := cryptokit.ID()
	if _, code, _ := w.do("POST", "/v1/chats/"+p.chat+"/log", p.cred, proto.PostRequest{ID: post, Body: p.seal(proto.ForEntry, post, "a file"), Files: []string{id}}, nil); code != "" {
		w.t.Fatalf("a post with a file: %q", code)
	}
	return id
}

func (w *world) fetch(p *who, file string) string {
	_, code, _ := w.do("GET", "/v1/chats/"+p.chat+"/files/"+file+"/0", p.cred, nil, nil)
	return code
}

// Someone who joined the group from now on gets nothing earlier from any open
// chat: looking inside, entering, being added, by its files or from someone who
// sees more.
func TestFromNowOnHoldsInEveryOpenChat(t *testing.T) {
	w := newWorld(t)
	robin := w.start()
	sound, video := w.startIn(robin, true), w.startIn(robin, true)
	w.tick()
	var early []string
	var files []string
	for _, r := range []room{sound, video} {
		id, _ := w.post(robin.at(r), "before Sam")
		early, files = append(early, id), append(files, w.putFile(robin.at(r), 10))
	}
	w.tick()
	sam, lee := w.mustJoin(robin, "now"), w.mustJoin(robin, "all")
	w.tick()
	check := func(when string, p *who, want bool) {
		t.Helper()
		for i, r := range []room{sound, video} {
			if w.sees(p.at(r), early[i]) != want {
				t.Errorf("%s, chat %d: sees what was said before: %v", when, i, !want)
			}
			if code := w.fetch(p.at(r), files[i]); (code == "") != want {
				t.Errorf("%s, chat %d: a file from before answers %q", when, i, code)
			}
		}
	}
	check("looking inside", sam, false)
	check("Lee looking inside", lee, true)
	w.enter(sam, sound)
	w.add(robin.at(video), sam, 0)
	w.enter(lee, sound)
	w.enter(lee, video)
	check("in the chat", sam, false)
	check("Lee in the chat", lee, true)
	// Leaving and coming back starts no earlier.
	if code := w.endPlace(sam.at(sound), sam.id); code != "" {
		t.Fatal(code)
	}
	w.enter(sam, sound)
	check("back again", sam, false)
	// Sam's own guest gets what Sam can see, no more.
	pat := w.mustJoin(sam, "all")
	check("Sam's guest", pat, false)
	later, _ := w.post(robin.at(sound), "after Sam")
	for name, p := range map[string]*who{"Sam": sam, "Sam's guest": pat} {
		if !w.sees(p.at(sound), later) {
			t.Errorf("%s doesn't see what is said now", name)
		}
	}
	// A place in an open chat says nothing of its own about history.
	if code := w.endPlace(sam.at(sound), sam.id); code != "" {
		t.Fatal(code)
	}
	if code := w.give(robin.at(sound), robin.place(sound.Chat, cryptokit.ID(), sam.id, 5)); code != proto.ErrBadRequest {
		t.Errorf("a place with a time in an open chat: %q", code)
	}
}

// In an unlisted chat whoever adds someone says from when. They can't share
// more than they see.
func TestNobodySharesMoreThanTheySee(t *testing.T) {
	w := newWorld(t)
	robin := w.start()
	sam, lee, pat := w.mustJoin(robin, "all"), w.mustJoin(robin, "all"), w.mustJoin(robin, "all")
	ideas := w.startIn(robin, false)
	w.tick()
	early, _ := w.post(robin.at(ideas), "before Sam")
	now := w.tick()
	w.add(robin.at(ideas), sam, now)
	for _, since := range []int64{0, now - 1} {
		if code := w.give(sam.at(ideas), sam.place(ideas.Chat, cryptokit.ID(), lee.id, since)); code != proto.ErrBadRequest {
			t.Errorf("Sam sharing what Sam can't see: %q", code)
		}
	}
	w.add(sam.at(ideas), lee, now)
	w.add(robin.at(ideas), pat, 0)
	for name, x := range map[string]struct {
		p    *who
		want bool
	}{"Sam": {sam, false}, "Lee": {lee, false}, "Pat": {pat, true}} {
		if w.sees(x.p.at(ideas), early) != x.want {
			t.Errorf("%s sees what was said before: %v", name, !x.want)
		}
	}
}

// Nobody gives a place as someone else, takes one in an unlisted chat, or
// places a seat that isn't in the group.
func TestAPlaceIsItsGivers(t *testing.T) {
	w := newWorld(t)
	robin := w.start()
	sam, lee := w.mustJoin(robin, "all"), w.mustJoin(robin, "all")
	other := w.start()
	ideas, sound := w.startIn(robin, false, sam), w.startIn(robin, true)
	forged := robin.place(ideas.Chat, cryptokit.ID(), lee.id, 0)
	forged.Sig = sam.place(ideas.Chat, forged.ID, lee.id, 0).Sig
	elsewhere := robin.place(sound.Chat, cryptokit.ID(), lee.id, 0)
	for name, x := range map[string]struct {
		by *who
		p  proto.Place
	}{
		"signed by another":       {sam, forged},
		"another's":               {sam, robin.place(ideas.Chat, cryptokit.ID(), lee.id, 0)},
		"of another chat":         {robin, elsewhere},
		"for a stranger":          {robin, robin.place(ideas.Chat, cryptokit.ID(), other.id, 0)},
		"from a time to come":     {robin, robin.place(ideas.Chat, cryptokit.ID(), lee.id, w.now.UnixMilli()+60000)},
		"with the first one's ID": {robin, robin.place(ideas.Chat, ideas.Chat, lee.id, 0)},
		"for oneself, unlisted":   {sam, sam.place(ideas.Chat, ideas.Chat, sam.id, 0)},
	} {
		if code := w.give(x.by.at(ideas), x.p); code != proto.ErrBadRequest {
			t.Errorf("a place %s: %q", name, code)
		}
	}
	// Looking into an open chat isn't being there: no posts and nobody added.
	if _, code := w.post(lee.at(sound), "hi"); code != proto.ErrForbidden {
		t.Errorf("a post from someone who only looks: %q", code)
	}
	if code := w.give(lee.at(sound), lee.place(sound.Chat, cryptokit.ID(), sam.id, 0)); code != proto.ErrForbidden {
		t.Errorf("adding someone while only looking: %q", code)
	}
	if st, _ := w.state(robin.at(ideas)); len(st.Seats) != 2 {
		t.Errorf("%d are in it", len(st.Seats))
	}
}

// slowPiece begins an upload that never ends by itself.
func (w *world) slowPiece(p *who) (answer <-chan string, more io.Writer) {
	w.t.Helper()
	id := cryptokit.ID()
	if _, code, _ := w.do("POST", "/v1/chats/"+p.chat+"/files", p.cred, proto.BeginFile{ID: id, Size: 5000}, nil); code != "" {
		w.t.Fatalf("a file: %q", code)
	}
	pr, pw := io.Pipe()
	w.t.Cleanup(func() { pw.Close() })
	req, _ := http.NewRequest("PUT", w.url+"/v1/chats/"+p.chat+"/files/"+id+"/0", pr)
	req.ContentLength = proto.PieceSize(5000, 0)
	req.Header.Set("Authorization", "Bearer "+p.cred)
	ch := make(chan string, 1)
	go func() {
		res, err := http.DefaultClient.Do(req)
		if err != nil {
			ch <- "cut"
			return
		}
		defer res.Body.Close()
		var pe proto.Error
		json.NewDecoder(res.Body).Decode(&pe)
		ch <- pe.Code
	}()
	pw.Write([]byte("begun"))
	return ch, pw
}

func (w *world) uploads(n int) {
	w.t.Helper()
	for range 500 {
		w.s.transfers.mu.Lock()
		have := len(w.s.transfers.all)
		w.s.transfers.mu.Unlock()
		if have == n {
			return
		}
		time.Sleep(10 * time.Millisecond)
	}
	w.t.Fatalf("not %d uploads on their way", n)
}

// Leaving the group or being removed from it ends every chat at once, on open
// streams and for uploads on their way. The others learn of it in each chat.
func TestLeavingTheGroupEndsEveryChatAtOnce(t *testing.T) {
	for _, kind := range []string{proto.Left, proto.Removed} {
		w := newWorld(t)
		robin := w.start()
		sam, lee := w.mustJoin(robin, "all"), w.mustJoin(robin, "all")
		sound, ideas := w.startIn(robin, true), w.startIn(sam, false, lee) // Robin can't know of the second
		video := w.startIn(robin, true)                                    // Lee only looks in here
		w.enter(lee, sound)
		all := []*who{lee, lee.at(sound), lee.at(ideas)}
		var streams []<-chan proto.StreamEvent
		var answers []<-chan string
		for _, p := range all {
			s := w.stream(p)
			next(t, s)
			streams = append(streams, s)
			a, _ := w.slowPiece(p)
			answers = append(answers, a)
		}
		samsPiece, _ := w.slowPiece(sam.at(ideas))
		w.uploads(4)

		actor := robin
		if kind == proto.Left {
			actor = lee
		}
		if code := w.end(actor, lee.id); code != "" {
			t.Fatalf("%s: %q", kind, code)
		}
		for i, s := range streams {
			gone, open, late := false, true, time.After(2*time.Second)
			for open { // it closes, since nothing is left to report on
				var ev proto.StreamEvent
				select {
				case ev, open = <-s:
				case <-late:
					t.Fatalf("%s: stream %d is still open", kind, i)
				}
				for _, c := range ev.Chats {
					gone = gone || c.Gone == kind
				}
			}
			if !gone {
				t.Errorf("%s: stream %d never said so", kind, i)
			}
		}
		for i, a := range answers {
			select {
			case code := <-a:
				if code != kind && code != "cut" {
					t.Errorf("%s: upload %d answers %q", kind, i, code)
				}
			case <-time.After(3 * time.Second):
				t.Errorf("%s: upload %d goes on", kind, i)
			}
		}
		for i, p := range append(all, lee.at(video)) {
			if _, code := w.log(p, 0); code != kind {
				t.Errorf("%s: log %d answers %q", kind, i, code)
			}
			if _, code := w.post(p, "still here?"); code != kind {
				t.Errorf("%s: post %d answers %q", kind, i, code)
			}
			if _, code := w.state(p); code != kind {
				t.Errorf("%s: state %d answers %q", kind, i, code)
			}
			if code := w.give(p, p.place(p.chat, cryptokit.ID(), lee.id, 0)); code != kind {
				t.Errorf("%s: entering %d answers %q", kind, i, code)
			}
		}
		if _, code, _ := w.do("GET", "/v1/chats/"+lee.chat+"/chats", lee.cred, nil, nil); code != kind {
			t.Errorf("%s: the list answers %q", kind, code)
		}
		// Sam's upload goes on, and Sam can check who ended Lee's place.
		select {
		case code := <-samsPiece:
			t.Errorf("%s: someone else's upload broke off: %q", kind, code)
		case <-time.After(100 * time.Millisecond):
		}
		for _, r := range []room{sound, ideas} {
			reader := sam.at(r)
			res, _ := w.log(reader, 0)
			n := 0
			for _, e := range res.Entries {
				if e.Kind == kind && e.Seat == lee.id && proto.EndSigned(e.Sig, sam.chat, actor.id, lee.id) {
					n++
				}
			}
			if n != 1 {
				t.Errorf("%s: a chat says so %d times", kind, n)
			}
		}
	}
}

// Leaving one chat, or being removed from it, leaves the others as they were.
func TestLeavingOneChatLeavesTheRest(t *testing.T) {
	w := newWorld(t)
	robin := w.start()
	sam := w.mustJoin(robin, "all")
	sound, ideas := w.startIn(robin, true), w.startIn(robin, false, sam)
	w.enter(sam, sound)
	streams := []<-chan proto.StreamEvent{w.stream(sam.at(ideas)), w.stream(sam)}
	for _, s := range streams {
		next(t, s)
	}
	if code := w.endPlace(sam.at(sound), robin.id); code != proto.ErrForbidden {
		t.Errorf("removing the longest-standing member: %q", code)
	}
	if code := w.endPlace(robin.at(ideas), sam.id); code != "" {
		t.Fatal(code)
	}
	if ev := next(t, streams[0]); ev.Chats[0].Gone != proto.ErrRemoved {
		t.Errorf("the stream says %+v", ev)
	}
	if _, code := w.log(sam.at(ideas), 0); code != proto.ErrRemoved {
		t.Errorf("the log answers %q", code)
	}
	for name, p := range map[string]*who{"the group": sam, "the open chat": sam.at(sound)} {
		if _, code := w.post(p, "still here"); code != "" {
			t.Errorf("%s: %q", name, code)
		}
	}
	// Sam can be added again, and that place ends on its own.
	w.tick()
	w.add(robin.at(ideas), sam, 0)
	if _, code := w.post(sam.at(ideas), "back"); code != "" {
		t.Errorf("added again: %q", code)
	}
	if code := w.endPlace(sam.at(ideas), sam.id); code != "" {
		t.Errorf("leaving after that: %q", code)
	}
	if _, code := w.log(sam.at(ideas), 0); code != proto.ErrLeft {
		t.Errorf("the log answers %q", code)
	}
	// The last one out ends the chat, and the group goes on.
	if code := w.endPlace(robin.at(ideas), robin.id); code != "" {
		t.Fatal(code)
	}
	if n := len(w.chats(robin).Chats); n != 1 {
		t.Errorf("%d chats are left", n)
	}
	// The last one out of the group ends them all.
	w.end(robin, robin.id)
	w.end(sam, sam.id)
	for _, table := range []string{"chats", "seats", "log", "links", "files", "chat_push"} {
		var n int
		w.s.Store.(*DB).db.QueryRow(`SELECT COUNT(*) FROM ` + table).Scan(&n)
		if n != 0 {
			t.Errorf("%d rows left in %s after everyone left", n, table)
		}
	}
}

// copyOf is what someone's app has of a chat, to give back after a restore.
type copyOf struct {
	r       room
	places  []proto.Entry
	entries []proto.Entry
	group   []proto.Entry // the first chat's, which goes first
}

func (w *world) keep(p *who, r room) copyOf {
	w.t.Helper()
	st, code := w.state(p.at(r))
	if code != "" {
		w.t.Fatalf("nothing to keep: %q", code)
	}
	res, _ := w.log(p.at(r), 0)
	first, _ := w.log(p, 0)
	return copyOf{r, st.Places, res.Entries, first.Entries}
}

// giveBack is what an app does with it.
func (w *world) giveBack(p *who, k copyOf) string {
	w.t.Helper()
	if code := w.replay(p, k.group...); code != "" {
		return code
	}
	start := k.r.StartChat
	start.Place, start.Card = nil, nil
	if start.Open {
		start.About = p.about(k.r)
	}
	boxes := map[string][]byte{}
	for _, e := range append(k.places, k.entries...) {
		boxes[e.Seat] = []byte("sealed to them again")
	}
	_, code, _ := w.do("POST", "/v1/chats/"+k.r.Chat+"/replay", p.cred, proto.ReplayRequest{Start: &start, Places: k.places, Entries: k.entries, Boxes: boxes}, nil)
	return code
}

// After an older snapshot is restored, chats started and places given since
// come back, from whoever comes first, with history as it was. Once is enough.
func TestPlacesComeBackAfterARestore(t *testing.T) {
	for _, open := range []bool{true, false} {
		for _, first := range []string{"the starter", "someone added later", "one added from now on"} {
			w := newWorld(t)
			robin := w.start()
			sam, lee, kit := w.mustJoin(robin, "all"), w.mustJoin(robin, "all"), w.mustJoin(robin, "all")
			old := w.startIn(robin, open)
			w.tick()
			restore := w.snapshot(w.dir())
			forgotten := w.startIn(robin, open)
			said := map[string]string{}
			var keeps []map[*who]copyOf
			for _, r := range []room{old, forgotten} {
				w.tick()
				w.add(robin.at(r), sam, 0)
				w.tick()
				said[r.Chat], _ = w.post(sam.at(r), "since the snapshot")
				now := w.tick()
				if open {
					now = 0
				}
				w.add(sam.at(r), lee, now) // rests on Sam's place, and that on Robin's
				w.tick()
				w.post(lee.at(r), "hi")
				keep := map[*who]copyOf{}
				for _, p := range []*who{robin, sam, lee} {
					keep[p] = w.keep(p, r)
				}
				keeps = append(keeps, keep)
			}
			restore()
			w.tick()
			order := map[string][]*who{"the starter": {robin, lee, sam}, "someone added later": {sam, robin, lee}, "one added from now on": {lee, sam, robin}}[first]
			for i, r := range []room{old, forgotten} {
				for range 2 {
					for _, p := range order {
						if code := w.giveBack(p, keeps[i][p]); code != "" {
							t.Fatalf("open %v, %s first: giving chat %d back: %q", open, first, i, code)
						}
					}
				}
				for name, x := range map[string]struct {
					p    *who
					want bool
				}{"Robin": {robin, true}, "Sam": {sam, true}, "Lee": {lee, open}} {
					if _, code := w.post(x.p.at(r), "back"); code != "" {
						t.Errorf("open %v, %s first: %s can't write in chat %d: %q", open, first, name, i, code)
					}
					if w.sees(x.p.at(r), said[r.Chat]) != x.want {
						t.Errorf("open %v, %s first: %s sees what was said before Lee came: %v", open, first, name, !x.want)
					}
				}
				res, _ := w.log(robin.at(r), 0)
				ids, joined := map[string]int{}, 0
				for _, e := range res.Entries {
					if ids[e.ID]++; ids[e.ID] > 1 {
						t.Errorf("an entry came back twice: %+v", e)
					}
					if e.Kind == proto.Joined {
						joined++
						if !proto.PlaceSigned(r.Chat, e.AsPlace()) {
							t.Errorf("a place came back that nobody signed: %+v", e)
						}
					}
				}
				if joined != 3 {
					t.Errorf("open %v, %s first: %d places came back in chat %d", open, first, joined, i)
				}
				if st, _ := w.state(robin.at(r)); st.Eldest != robin.id || len(st.Seats) != 3 {
					t.Errorf("open %v, %s first: %d are in chat %d, and %q is longest there", open, first, len(st.Seats), i, st.Eldest)
				}
			}
			// The rest of the group learned nothing of the unlisted ones.
			if n := len(w.chats(kit).Chats); open != (n == 2) || !open && n != 0 {
				t.Errorf("open %v: Kit lists %d chats", open, n)
			}
		}
	}
}

// Who left or was removed since the snapshot is out again, in every chat and
// for good, whoever gives back what and in whatever order.
func TestEndingsHoldAfterARestore(t *testing.T) {
	for _, before := range []bool{false, true} { // whether the chats are in the snapshot
		for _, open := range []bool{true, false} {
			w := newWorld(t)
			robin := w.start()
			sam, lee, pat := w.mustJoin(robin, "all"), w.mustJoin(robin, "all"), w.mustJoin(robin, "all")
			restore := w.snapshot(w.dir())
			one, two := w.startIn(robin, open, sam, lee, pat), w.startIn(sam, open, lee, pat)
			if before {
				restore = w.snapshot(w.dir())
			}
			w.tick()
			stale := []copyOf{w.keep(pat, one), w.keep(pat, two)} // Pat's app has not been online since
			lees := []copyOf{w.keep(lee, one), w.keep(lee, two)}
			w.tick()
			// Lee is removed from the first alone, and Sam from the whole group.
			if code := w.endPlace(robin.at(one), lee.id); code != "" {
				t.Fatal(code)
			}
			w.tick()
			if code := w.end(robin, sam.id); code != "" {
				t.Fatal(code)
			}
			keep := w.keep(robin, one)
			restore()
			w.tick()

			// Lee comes first, and is let in for as long as nobody has said more.
			for _, k := range lees {
				if code := w.giveBack(lee, k); code != "" {
					t.Fatalf("before %v, open %v: %q", before, open, code)
				}
			}
			for range 2 {
				if code := w.giveBack(robin, keep); code != "" {
					t.Fatal(code)
				}
				for _, k := range stale {
					if code := w.giveBack(pat, k); code != "" {
						t.Fatal(code)
					}
				}
			}
			again := w.giveBack(lee, lees[0])
			if want := map[bool]string{true: proto.ErrForbidden, false: proto.ErrRemoved}[open]; again != proto.ErrRemoved && again != want {
				t.Errorf("before %v, open %v: Lee gives the first back and gets %q", before, open, again)
			}
			if _, code := w.post(lee.at(one), "still here?"); code != proto.ErrRemoved {
				t.Errorf("before %v, open %v: Lee writes in the first and gets %q", before, open, code)
			}
			if _, code := w.log(lee.at(one), 0); !open && code != proto.ErrRemoved {
				t.Errorf("before %v: Lee reads the first and gets %q", before, code)
			}
			if _, code := w.post(lee.at(two), "still here"); code != "" {
				t.Errorf("before %v, open %v: Lee is out of the second: %q", before, open, code)
			}
			for name, p := range map[string]*who{"the group": sam, "the first": sam.at(one), "the second": sam.at(two)} {
				if _, code := w.log(p, 0); code != proto.ErrRemoved && !(name != "the group" && !open && code == proto.ErrNotFound) {
					t.Errorf("before %v, open %v: Sam reads %s and gets %q", before, open, name, code)
				}
			}
			for name, p := range map[string]*who{"the first": pat.at(one), "the second": pat.at(two)} {
				st, code := w.state(p)
				if code != "" {
					t.Errorf("before %v, open %v: Pat is out of %s: %q", before, open, name, code)
				}
				for _, s := range st.Seats {
					if s.State == "in" && (s.ID == sam.id || name == "the first" && s.ID == lee.id) {
						t.Errorf("before %v, open %v: someone who went is in %s", before, open, name)
					}
				}
			}
		}
	}
}

// The end of a place can come back before the place does, when whoever has it
// came later. Then the place stays ended.
func TestAnEndingComesBackBeforeItsPlace(t *testing.T) {
	w := newWorld(t)
	robin := w.start()
	sam, lee, pat := w.mustJoin(robin, "all"), w.mustJoin(robin, "all"), w.mustJoin(robin, "all")
	restore := w.snapshot(w.dir())
	ideas := w.startIn(robin, false, sam, lee)
	stale := w.keep(sam, ideas)
	w.add(robin.at(ideas), pat, w.tick())
	w.tick()
	if code := w.endPlace(robin.at(ideas), lee.id); code != "" {
		t.Fatal(code)
	}
	keep := w.keep(pat, ideas)
	restore()
	for _, e := range keep.entries {
		if e.Seat == lee.id && e.Kind == proto.Joined {
			t.Fatal("Pat has Lee's place, so this shows nothing")
		}
	}
	if code := w.giveBack(pat, keep); code != "" {
		t.Fatal(code)
	}
	if code := w.giveBack(sam, stale); code != "" {
		t.Fatal(code)
	}
	if _, code := w.log(lee.at(ideas), 0); code != proto.ErrNotFound {
		t.Errorf("Lee reads it and gets %q", code)
	}
	if code := w.giveBack(lee, stale); code != proto.ErrNotFound {
		t.Errorf("Lee gives it back and gets %q", code)
	}
}

// A restore opens no chat to someone who wasn't in it, and to nobody more than
// they could see.
func TestARestoreLetsNobodyIntoAChat(t *testing.T) {
	w := newWorld(t)
	robin := w.start()
	sam, lee := w.mustJoin(robin, "all"), w.mustJoin(robin, "all")
	old := w.startIn(robin, false, sam)
	restore := w.snapshot(w.dir())
	forgotten := w.startIn(robin, false, sam)
	sound := w.startIn(robin, true)
	w.tick()
	early, _ := w.post(robin.at(sound), "before Kit")
	keeps := []copyOf{w.keep(robin, old), w.keep(robin, forgotten)}
	open := w.keep(robin, sound)
	restore()
	w.tick()

	try := func(when string) {
		t.Helper()
		for i, k := range keeps {
			for name, places := range map[string][]proto.Entry{
				"what others have": k.places,
				"a place of Lee's": {entryOf(lee.place(k.r.Chat, cryptokit.ID(), lee.id, 0))},
				"the starter's":    {entryOf(lee.place(k.r.Chat, k.r.Chat, lee.id, 0))},
				"one for Lee as if": {k.places[0], func() proto.Entry {
					p := lee.place(k.r.Chat, cryptokit.ID(), lee.id, 0)
					p.By = robin.id
					return entryOf(p)
				}()},
			} {
				forged := k
				forged.places = places
				if code := w.giveBack(lee, forged); code != proto.ErrNotFound {
					t.Errorf("%s, chat %d, with %s: %q", when, i, name, code)
				}
			}
			if _, code := w.log(lee.at(k.r), 0); code != proto.ErrNotFound {
				t.Errorf("%s, chat %d: Lee reads it: %q", when, i, code)
			}
			guess := k
			guess.r.KeyID = proto.KeyID(cryptokit.Random(32))
			if code := w.giveBack(lee, guess); code != proto.ErrNotFound {
				t.Errorf("%s, chat %d: starting it without its key answers %q", when, i, code)
			}
		}
		if n := len(w.chats(lee).Chats); n != 0 && when == "before" {
			t.Errorf("%s: Lee lists %d chats", when, n)
		}
	}
	try("before")
	for _, k := range keeps {
		if code := w.giveBack(robin, k); code != "" {
			t.Fatal(code)
		}
	}
	try("after")

	// Kit joins after the restore, from now on. Then someone gives back what was
	// said before, in the group's first chat and in an open one.
	first, _ := w.post(robin, "in the first chat, before Kit")
	res, _ := w.log(robin, 0)
	var lost proto.Entry
	for _, e := range res.Entries {
		if e.ID == first {
			lost = e
		}
	}
	w.s.Store.(*DB).db.Exec(`DELETE FROM log WHERE chat=? AND id=?`, robin.chat, first)
	w.tick()
	kit := w.mustJoin(robin, "now")
	w.tick()
	if code := w.replay(robin, lost); code != "" {
		t.Fatal(code)
	}
	if code := w.giveBack(robin, open); code != "" {
		t.Fatal(code)
	}
	w.enter(kit, sound)
	if w.sees(kit, first) || w.sees(kit.at(sound), early) {
		t.Error("Kit joined from now on, and sees what was given back from before")
	}
	if !w.sees(lee, first) || !w.sees(lee.at(sound), early) {
		t.Error("it didn't come back at all")
	}
}

func entryOf(p proto.Place) proto.Entry {
	return proto.Entry{ID: p.ID, Kind: proto.Joined, Seat: p.Seat, By: p.By, Since: p.Since, Sig: p.Sig, At: 1}
}

// Someone removed from an unlisted chat is back in it for a moment after a
// restore. Whoever they let in meanwhile goes when the removal comes back. The
// one who started it can't start it again either.
func TestARemovedStarterStaysOut(t *testing.T) {
	w := newWorld(t)
	robin := w.start()
	sam, lee := w.mustJoin(robin, "all"), w.mustJoin(robin, "all")
	early := w.snapshot(w.dir())
	ideas := w.startIn(sam, false, robin)
	restore := w.snapshot(w.dir())
	// Sam leaves and is added again, so Robin is the longest-standing one now.
	w.tick()
	w.endPlace(sam.at(ideas), sam.id)
	w.tick()
	w.add(robin.at(ideas), sam, 0)
	sams := w.keep(sam, ideas)
	w.tick()
	if code := w.endPlace(robin.at(ideas), sam.id); code != "" {
		t.Fatal(code)
	}
	keep := w.keep(robin, ideas)
	for name, back := range map[string]func(){"with the chat": restore, "without it": early} {
		back()
		w.tick()
		if code := w.giveBack(sam, sams); code != "" {
			t.Fatalf("%s: %q", name, code)
		}
		if code := w.giveBack(sam, sams); code != "" {
			t.Fatalf("%s: %q", name, code)
		}
		w.add(sam.at(ideas), lee, 0)
		if code := w.giveBack(robin, keep); code != "" {
			t.Fatalf("%s: %q", name, code)
		}
		for who, p := range map[string]*who{"Sam": sam, "whoever Sam added": lee} {
			if _, code := w.log(p.at(ideas), 0); code != proto.ErrRemoved && code != proto.ErrLeft {
				t.Errorf("%s: %s reads it and gets %q", name, who, code)
			}
		}
		again := sams
		again.places = nil
		for _, id := range []string{ideas.Chat, cryptokit.ID()} {
			e := entryOf(sam.place(ideas.Chat, id, sam.id, 0))
			e.At = w.tick()
			again.places = append(again.places, e)
		}
		for _, k := range []copyOf{sams, again} {
			if code := w.giveBack(sam, k); code != proto.ErrRemoved && code != proto.ErrLeft {
				t.Errorf("%s: Sam starts it again and gets %q", name, code)
			}
		}
		if _, code := w.log(robin.at(ideas), 0); code != "" {
			t.Errorf("%s: Robin is out: %q", name, code)
		}
	}
}

// Someone went and came back since the snapshot. Whoever gives back the older
// place or its end last, they are in.
func TestTheNewestPlaceCounts(t *testing.T) {
	w := newWorld(t)
	robin := w.start()
	sam, pat, kit := w.mustJoin(robin, "all"), w.mustJoin(robin, "all"), w.mustJoin(robin, "all")
	ideas := w.startIn(robin, false, pat)
	restore := w.snapshot(w.dir())
	w.tick()
	w.add(robin.at(ideas), sam, 0)
	older := w.keep(pat, ideas)
	w.tick()
	if code := w.endPlace(sam.at(ideas), sam.id); code != "" {
		t.Fatal(code)
	}
	now := w.tick()
	w.add(robin.at(ideas), kit, now)
	w.tick()
	w.add(robin.at(ideas), sam, now)
	newer, all := w.keep(kit, ideas), w.keep(robin, ideas)
	restore()
	for i, x := range []struct {
		p *who
		k copyOf
	}{{kit, newer}, {pat, older}, {robin, all}} {
		if code := w.giveBack(x.p, x.k); code != "" {
			t.Fatal(code)
		}
		if _, code := w.post(sam.at(ideas), "here"); code != "" {
			t.Errorf("after %d gave back, Sam is out: %q", i+1, code)
		}
		if st, _ := w.state(sam.at(ideas)); len(st.Places) == 0 || st.Places[len(st.Places)-1].Since != now {
			t.Errorf("after %d gave back, Sam is in by an older place: %+v", i+1, st.Places)
		}
	}
}

// Someone who joined the group since the snapshot is not in it any more, so
// they are in none of its chats. Once they join again, with the seat they had,
// their places come back.
func TestAPlaceWaitsForItsSeat(t *testing.T) {
	w := newWorld(t)
	robin := w.start()
	ideas := w.startIn(robin, false)
	restore := w.snapshot(w.dir())
	sam := w.mustJoin(robin, "all")
	w.tick()
	w.add(robin.at(ideas), sam, 0)
	robins, sams := w.keep(robin, ideas), w.keep(sam, ideas)
	restore()
	if code := w.giveBack(robin, robins); code != "" {
		t.Fatal(code)
	}
	if st, _ := w.state(robin.at(ideas)); len(st.Seats) != 1 {
		t.Errorf("%d are in it, and one is in the group", len(st.Seats))
	}
	if _, code := w.log(sam.at(ideas), 0); code != proto.ErrNotFound {
		t.Errorf("Sam reads it and gets %q", code)
	}
	if code, _ := w.join(w.invite(robin, "now"), sam); code != "" {
		t.Fatal(code)
	}
	if code := w.giveBack(sam, sams); code != "" {
		t.Fatal(code)
	}
	if _, code := w.post(sam.at(ideas), "back"); code != "" {
		t.Errorf("Sam is back in the group and not in the chat: %q", code)
	}
}

// Someone outside the group gets nothing from any of its chats, open or not,
// and can't tell that they exist.
func TestAStrangerGetsNothingFromAGroup(t *testing.T) {
	w := newWorld(t)
	robin := w.start()
	other := w.start()
	stranger := w.newSeat(robin.chat, robin.key)
	invented := cryptokit.ID()
	for _, open := range []bool{true, false} {
		r := w.startIn(robin, open)
		file := w.putFile(robin.at(r), 10)
		id := cryptokit.ID()
		for _, x := range []struct {
			method, path string
			in           any
		}{
			{"GET", "/log?after=0", nil},
			{"GET", "/state", nil},
			{"GET", "/chats", nil},
			{"POST", "/log", proto.PostRequest{ID: id, Body: stranger.at(r).seal(proto.ForEntry, id, "hi")}},
			{"POST", "/places", proto.PlacesRequest{Places: []proto.Place{stranger.place(r.Chat, id, stranger.id, 0)}}},
			{"PUT", "/about", proto.PutAbout{About: *stranger.about(r)}},
			{"GET", "/files/" + file + "/0", nil},
			{"POST", "/asks", proto.AskFile{File: file}},
			{"POST", "/replay", proto.ReplayRequest{Start: &r.StartChat}},
		} {
			for _, cred := range []string{"", stranger.cred, other.cred, robin.id} {
				code, refusal, real := w.do(x.method, "/v1/chats/"+r.Chat+x.path, cred, x.in, nil)
				_, _, fake := w.do(x.method, "/v1/chats/"+invented+x.path, cred, x.in, nil)
				if code != 404 || refusal != proto.ErrNotFound || !bytes.Equal(real, fake) {
					t.Errorf("open %v: %s %s: %d %s, and an invented chat answered %s", open, x.method, x.path, code, real, fake)
				}
			}
		}
	}
	if code, _, _ := w.do("GET", "/v1/chats/"+robin.chat+"/chats", stranger.cred, nil, nil); code != 404 {
		t.Errorf("the group's chats: %d", code)
	}
}

// "From now on" is after everything said so far, also what was said in the same
// moment, and before whatever comes next.
func TestNowComesAfterWhatWasSaid(t *testing.T) {
	w := newWorld(t)
	robin := w.start()
	sam := w.mustJoin(robin, "all")
	ideas := w.startIn(robin, false)
	before, _ := w.post(robin.at(ideas), "before")
	st, _ := w.state(robin.at(ideas))
	w.add(robin.at(ideas), sam, st.Now)
	after, _ := w.post(robin.at(ideas), "after")
	if w.sees(sam.at(ideas), before) || !w.sees(sam.at(ideas), after) {
		t.Error("Sam reads from the wrong moment")
	}
	// Someone new is told that there are chats, though none has changed since.
	if lee := w.mustJoin(robin, "now"); w.first(lee) != 0 {
		t.Error("Lee is told of a chat only the others are in")
	}
	w.startIn(robin, true)
	if kit := w.mustJoin(robin, "now"); w.first(kit) == 0 {
		t.Error("Kit isn't told of the open chat")
	}
}

func (w *world) first(p *who) int64 {
	st, _ := w.state(p)
	return st.Chats
}

// A phone that has said nothing about a chat may not know of it, so it is told
// by way of the group's first one. Only those who are in the new chat are.
func TestAPushFindsItsWayToANewChat(t *testing.T) {
	w := newWorld(t)
	robin := w.start()
	sam, lee := w.mustJoin(robin, "now"), w.mustJoin(robin, "now")
	hears := func(p *who, chat string, snooze int64) {
		t.Helper()
		if code, _, b := w.do("PUT", "/v1/chats/"+chat+"/push", p.cred, proto.PutChatPush{Token: p.id, Environment: "production", Tag: cryptokit.ID(), SnoozeUntil: snooze}, nil); code != 200 {
			t.Fatalf("%d %s", code, b)
		}
	}
	for _, p := range []*who{robin, sam, lee} {
		hears(p, p.chat, 1<<53) // notified of nothing in the first chat
	}
	db := w.s.Store.(*DB)
	told := func(chat string, from *who, want ...*who) {
		t.Helper()
		var got []PushTarget
		if err := db.tx(func(tx *sql.Tx) (err error) { got, err = chatTargets(tx, chat, seat{id: from.id}, w.tick()); return }); err != nil {
			t.Fatal(err)
		}
		if len(got) != len(want) {
			t.Fatalf("told %+v, want %d", got, len(want))
		}
		for i, p := range want {
			if got[i].Seat != p.id || got[i].Token != p.id || !db.PushWanted(got[i], w.tick()) {
				t.Errorf("told %+v", got[i])
			}
		}
	}
	ideas := w.startIn(robin, false, sam)
	told(robin.chat, robin)
	told(ideas.Chat, robin, sam)
	told(ideas.Chat, sam, robin)
	hears(sam, ideas.Chat, 1<<53)
	told(ideas.Chat, robin) // Sam wants to hear nothing of it
	hears(sam, ideas.Chat, 0)
	told(ideas.Chat, robin, sam)
}

// back sets the server's clock back.
func (w *world) back(by time.Duration) {
	w.mu.Lock()
	defer w.mu.Unlock()
	w.now = w.now.Add(-by)
}

// "From now on" holds when all of it happens in the same moment, when a lot was
// said in it, and when the server's clock was set back since.
func TestFromNowOnWhateverTheClockSays(t *testing.T) {
	for name, change := range map[string]func(w *world){
		"in the same moment":      func(w *world) {},
		"with the clock set back": func(w *world) { w.back(time.Hour) },
	} {
		t.Run(name, func(t *testing.T) {
			w := newWorld(t)
			robin := w.start()
			kit := w.mustJoin(robin, "all")
			sound := w.startIn(robin, true)
			var before string
			for range 5 {
				before, _ = w.post(robin.at(sound), "before Sam")
			}
			change(w)
			sam := w.mustJoin(robin, "now")
			after, _ := w.post(robin.at(sound), "after Sam")
			if w.sees(sam.at(sound), before) || !w.sees(sam.at(sound), after) {
				t.Error("looking inside, Sam reads from the wrong moment")
			}
			w.enter(sam, sound)
			if w.sees(sam.at(sound), before) || !w.sees(sam.at(sound), after) {
				t.Error("in the chat, Sam reads from the wrong moment")
			}
			// The other way round, someone who joined first misses nothing.
			change(w)
			if id, _ := w.post(robin, "hello Sam"); !w.sees(sam, id) || !w.sees(kit, id) {
				t.Error("Sam misses what was said in the first chat")
			}
			// Someone who goes can be added back at once.
			ideas := w.startIn(robin, false)
			for range 3 {
				w.post(robin.at(ideas), "hi")
			}
			w.add(robin.at(ideas), sam, 0)
			change(w)
			if code := w.endPlace(sam.at(ideas), sam.id); code != "" {
				t.Fatal(code)
			}
			w.add(robin.at(ideas), sam, 0)
			if _, code := w.post(sam.at(ideas), "back"); code != "" {
				t.Errorf("Sam was added back and gets %q", code)
			}
		})
	}
}

// Two people add someone, and one of them doesn't hear that it worked. Asking
// again doesn't bring them back once they have left.
func TestAddingTwiceBringsNobodyBack(t *testing.T) {
	for _, open := range []bool{true, false} {
		w := newWorld(t)
		robin := w.start()
		sam, lee := w.mustJoin(robin, "all"), w.mustJoin(robin, "all")
		r := w.startIn(robin, open)
		w.add(robin.at(r), sam, 0)
		first, second := robin.place(r.Chat, cryptokit.ID(), lee.id, 0), sam.place(r.Chat, cryptokit.ID(), lee.id, 0)
		for range 2 {
			if a, b := w.give(robin.at(r), first), w.give(sam.at(r), second); a != "" || b != "" {
				t.Fatalf("open %v: %q, %q", open, a, b)
			}
		}
		w.tick()
		if code := w.endPlace(lee.at(r), lee.id); code != "" {
			t.Fatal(code)
		}
		w.tick()
		w.give(robin.at(r), first)
		w.give(sam.at(r), second)
		if _, code := w.post(lee.at(r), "why am I here"); code == "" {
			t.Errorf("open %v: Lee left and is back in", open)
		}
		w.add(sam.at(r), lee, 0) // asked anew, it is meant
		if _, code := w.post(lee.at(r), "hi"); code != "" {
			t.Errorf("open %v: Lee was added again and gets %q", open, code)
		}
	}
}
