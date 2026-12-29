package server

import (
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/meet/proto"
)

// link asks for one, and returns its secret and the refusal, if any.
func (w *world) link(p *who, history string, onlyChat bool) ([]byte, string) {
	w.t.Helper()
	secret := cryptokit.Random(32)
	id, proof, noteKey, _ := proto.LinkParts(secret)
	note, _ := proto.SealNote(noteKey, id, p.key)
	code, refusal, _ := w.do("POST", "/v1/chats/"+p.chat+"/links", p.cred, proto.CreateLink{ID: id, ProofHash: cryptokit.Hash(proof), Note: note, History: history, OnlyChat: onlyChat}, nil)
	if code >= 500 {
		w.t.Errorf("a link: %d, which a client takes for a server that is down", code)
	}
	return secret, refusal
}

// guest joins with a link of p's as someone who can only chat.
func (w *world) guest(p *who) *who {
	w.t.Helper()
	secret, code := w.link(p, "all", true)
	g := w.newSeat(p.chat, p.key)
	if code == "" {
		code, _ = w.join(secret, g)
	}
	if code != "" {
		w.t.Fatalf("a guest: %q", code)
	}
	return g
}

// agent joins with a link of its person's, on a computer of its own.
func (w *world) agent(p *who) *who {
	w.t.Helper()
	a := w.newSeat(p.chat, p.key)
	id, proof, _, _ := proto.LinkParts(w.invite(p, "all"))
	if _, code, _ := w.do("POST", "/v1/links/"+id+"/join", "", proto.JoinRequest{Proof: proof, Seat: a.id, CredentialHash: cryptokit.Hash(a.cred), Card: a.seal(proto.ForCard, "", `{"agents":["Scout"]}`), Agent: true}, nil); code != "" {
		w.t.Fatalf("an agent: %q", code)
	}
	return a
}

func (w *world) onlyChat(by *who, target string, on any) string {
	w.t.Helper()
	_, code, _ := w.do("PUT", "/v1/chats/"+by.chat+"/seats/"+target+"/only-chat", by.cred, map[string]any{"on": on}, nil)
	return code
}

// onlyChatAt says it as a client does after a restore, with the time it had.
func (w *world) onlyChatAt(by *who, target string, on bool, at any) string {
	w.t.Helper()
	_, code, _ := w.do("PUT", "/v1/chats/"+by.chat+"/seats/"+target+"/only-chat", by.cred, map[string]any{"on": on, "at": at}, nil)
	return code
}

func (w *world) limited(reader *who, seat string) bool {
	w.t.Helper()
	st, code := w.state(reader)
	if code != "" {
		w.t.Fatalf("state: %q", code)
	}
	for _, s := range st.Seats {
		if s.ID == seat {
			return s.OnlyChat
		}
	}
	w.t.Fatal("no such seat")
	return false
}

// saidAt is when it was last said of a seat, on or off.
func (w *world) saidAt(reader *who, seat string) int64 {
	w.t.Helper()
	st, _ := w.state(reader)
	for _, s := range st.Seats {
		if s.ID == seat {
			return s.OnlyChatAt
		}
	}
	w.t.Fatal("no such seat")
	return 0
}

func (w *world) tryStart(p *who, open bool) string {
	w.t.Helper()
	r := room{key: cryptokit.Random(32)}
	r.StartChat = proto.StartChat{Group: p.chat, Starter: p.id, Open: open, KeyID: proto.KeyID(r.key)}
	r.Chat = proto.ChatIn(r.Group, r.Starter, r.Open, r.KeyID)
	if open {
		r.About = p.about(r)
	}
	card, own := p.at(r).seal(proto.ForCard, "", `{"person":"Guest"}`), p.place(r.Chat, r.Chat, p.id, 0)
	r.Card, r.Place = &card, &own
	_, code, _ := w.do("POST", "/v1/chats/"+p.chat+"/chats", p.cred, r.StartChat, nil)
	return code
}

// bringsNobody tries every way there is to bring someone in, as p, who is in the
// room. kit is in the group and not in the room.
func (w *world) bringsNobody(when string, p *who, r room, kit *who) {
	w.t.Helper()
	for _, history := range []string{"now", "all", "seat"} {
		for _, only := range []bool{false, true} {
			want := proto.ErrOnlyChat
			if only && history == "seat" {
				want = proto.ErrBadRequest // it copies a seat and makes none
			}
			if _, code := w.link(p, history, only); code != want {
				w.t.Errorf("%s: a link with history %s, only chat %v: %q", when, history, only, code)
			}
		}
	}
	for _, open := range []bool{true, false} {
		if code := w.tryStart(p, open); code != proto.ErrOnlyChat {
			w.t.Errorf("%s: a chat beside it, open %v: %q", when, open, code)
		}
	}
	id := cryptokit.ID()
	places := []proto.Place{p.place(r.Chat, id, kit.id, 0)}
	if code := w.give(p.at(r), places...); code != proto.ErrOnlyChat {
		w.t.Errorf("%s: adding someone: %q", when, code)
	}
	if code := w.give(p.at(r), p.place(r.Chat, cryptokit.ID(), p.id, 0), places[0]); code != proto.ErrOnlyChat {
		w.t.Errorf("%s: adding someone along with themselves: %q", when, code)
	}
	byName := proto.ErrOnlyChat
	if _, device, _, _ := proto.ParseBearer(p.cred); device == "" {
		byName = proto.ErrNotFound // which takes an account
	}
	for path, in := range map[string]any{
		"/v1/usernames/find":                   proto.FindUser{Username: "lee", Chat: p.chat},
		"/v1/chats/" + p.chat + "/invitations": proto.SendInvitation{ID: id, Username: "lee", Box: []byte("x")},
	} {
		if _, code, _ := w.do("POST", path, p.cred, in, nil); code != byName {
			w.t.Errorf("%s: %s: %q", when, path, code)
		}
	}
	for _, on := range []bool{true, false} {
		for name, target := range map[string]string{"themselves": p.id, "someone else": kit.id} {
			if code := w.onlyChat(p, target, on); code != proto.ErrOnlyChat {
				w.t.Errorf("%s: saying %v of %s: %q", when, on, name, code)
			}
		}
	}
}

func TestAGuestWhoOnlyChats(t *testing.T) {
	w := newWorld(t)
	robin := w.start()
	kit := w.mustJoin(robin, "all")
	sound, ideas := w.startIn(robin, true), w.startIn(robin, false)
	secret, _ := w.link(robin, "all", true)
	if st, _ := w.state(kit); len(st.Links) != 1 || !st.Links[0].OnlyChat {
		t.Errorf("the others see %+v", st.Links)
	}
	sam := w.newSeat(robin.chat, robin.key)
	if code, _ := w.join(secret, sam); code != "" {
		t.Fatal(code)
	}
	// From the first moment, and everyone can see it, Sam too.
	for _, p := range []*who{robin, kit, sam} {
		if !w.limited(p, sam.id) || w.limited(p, robin.id) || w.limited(p, kit.id) {
			t.Error("not everyone sees that Sam, and nobody else, can only chat")
		}
	}
	w.add(robin.at(ideas), sam, 0) // others can put them somewhere
	in := w.enter(sam, sound)      // an open chat is there to be entered
	w.bringsNobody("in an open chat", sam, sound, kit)
	w.bringsNobody("in an unlisted chat", sam, ideas, kit)
	if n := len(w.chats(sam).Chats); n != 2 {
		t.Errorf("%d chats beside it", n)
	}

	// Everything else goes on.
	for _, p := range []*who{sam, in, sam.at(ideas)} {
		id, code := w.post(p, "hi")
		if code != "" || !w.sees(p, id) {
			t.Errorf("writing and reading: %q", code)
		}
		w.putFile(p, 10)
	}
	card := in.seal(proto.ForCard, "", `{"person":"Samuel"}`)
	if _, code, _ := w.do("PUT", "/v1/chats/"+in.chat+"/seat", in.cred, proto.PutSeat{Card: &card}, nil); code != "" {
		t.Errorf("a new name: %q", code)
	}
	if code := w.endPlace(in, sam.id); code != "" {
		t.Errorf("leaving the open chat: %q", code)
	}
	w.enter(sam, sound)
	if code := w.end(sam, sam.id); code != "" {
		t.Errorf("leaving: %q", code)
	}

	// The same link again under another word is another link.
	id, proof, _, _ := proto.LinkParts(cryptokit.Random(32))
	r := proto.CreateLink{ID: id, ProofHash: cryptokit.Hash(proof), Note: []byte("x"), History: "now", OnlyChat: true}
	for _, x := range []struct {
		only bool
		want string
	}{{true, ""}, {true, ""}, {false, proto.ErrConflict}} {
		r.OnlyChat = x.only
		if _, code, _ := w.do("POST", "/v1/chats/"+robin.chat+"/links", robin.cred, r, nil); code != x.want {
			t.Errorf("the link again, only chat %v: %q", x.only, code)
		}
	}
	var h proto.Health
	if w.do("GET", "/v1/health", "", nil, &h); h.OnlyChat != 1 {
		t.Errorf("health: %+v", h)
	}
}

// Links that someone made before they could only chat, or an agent of theirs did,
// let nobody in any more, and don't open again.
func TestLinksFromBeforeOnlyChatting(t *testing.T) {
	w := newWorld(t)
	db := w.s.Store.(*DB)
	robin := w.start()
	sam, kit := w.mustJoin(robin, "all"), w.mustJoin(robin, "all")
	sound := w.startIn(robin, true)
	scout := w.agent(sam)
	w.enter(sam, sound)
	w.enter(scout, sound)
	links := map[string][]byte{"now": w.invite(sam, "now"), "all": w.invite(sam, "all"), "seat": w.invite(sam, "seat"), "the agent's": w.invite(scout, "all")}
	kits := w.invite(kit, "all")
	closed := func(when string) {
		t.Helper()
		for name, secret := range links {
			p := w.newSeat(robin.chat, robin.key)
			if name == "seat" {
				p = sam
			}
			if code, _ := w.join(secret, p); code != proto.ErrLinkRevoked {
				t.Errorf("%s: joining with the link %s: %q", when, name, code)
			}
			id, proof, _, _ := proto.LinkParts(secret)
			if _, code, _ := w.do("POST", "/v1/links/"+id+"/look", "", proto.LookRequest{Proof: proof}, nil); code != proto.ErrLinkRevoked {
				t.Errorf("%s: looking at the link %s: %q", when, name, code)
			}
		}
	}
	if code := w.onlyChat(robin, sam.id, true); code != "" {
		t.Fatal(code)
	}
	st, _ := w.state(robin)
	for _, l := range st.Links {
		if l.State == "open" && l.MadeBy != kit.id {
			t.Errorf("Robin still sees %+v", l)
		}
	}
	closed("told later")
	w.bringsNobody("told later", sam, sound, kit)
	w.bringsNobody("their agent", scout, sound, kit)

	// A server from before this may have run in between.
	for name, secret := range links {
		id, _, _, _ := proto.LinkParts(secret)
		if res, err := db.db.Exec(`UPDATE links SET state='open' WHERE id=?`, id); err != nil {
			t.Fatal(name, err)
		} else if n, _ := res.RowsAffected(); n != 1 {
			t.Fatalf("no link %s", name)
		}
	}
	closed("made on an older server")

	if code := w.onlyChat(robin, sam.id, false); code != "" {
		t.Fatal(code)
	}
	closed("once lifted")
	w.mustJoin(sam, "all")
	w.mustJoin(scout, "all")
	if code, _ := w.join(kits, w.newSeat(robin.chat, robin.key)); code != "" {
		t.Errorf("someone else's link: %q", code)
	}
}

// Whoever may remove someone may say that they only chat, and nobody else. Those
// who only chat never may, and the next in line takes over.
func TestWhoSaysWhoOnlyChats(t *testing.T) {
	w := newWorld(t)
	robin := w.start()
	sam := w.mustJoin(robin, "all")
	lee := w.mustJoin(sam, "all") // whom Sam invited
	kit := w.mustJoin(robin, "all")
	side := w.startIn(sam, true) // where Sam has been longest
	w.enter(lee, side)
	stranger := w.start()
	stranger.chat = robin.chat

	for name, x := range map[string]struct {
		by     *who
		target string
		want   string
	}{
		"an inviter who isn't the eldest": {sam, lee.id, proto.ErrForbidden},
		"the eldest of a side chat":       {sam.at(side), lee.id, proto.ErrBadRequest},
		"the eldest, in a side chat":      {robin.at(side), lee.id, proto.ErrForbidden}, // where Robin only looks
		"of the eldest":                   {lee, robin.id, proto.ErrForbidden},
		"of oneself":                      {robin, robin.id, proto.ErrForbidden},
		"of nobody":                       {robin, cryptokit.ID() + cryptokit.ID(), proto.ErrBadRequest},
		"a stranger":                      {stranger, lee.id, proto.ErrNotFound},
	} {
		for _, on := range []bool{true, false} {
			if code := w.onlyChat(x.by, x.target, on); code != x.want {
				t.Errorf("%s says %v: %q", name, on, code)
			}
		}
	}
	if w.limited(robin, lee.id) {
		t.Fatal("one of them went through")
	}
	eldest := func(p *who) string { st, _ := w.state(p); return st.Eldest }

	news := w.stream(lee.at(side))
	next(t, news)
	if eldest(lee.at(side)) != sam.id {
		t.Fatal("Sam isn't the eldest there")
	}
	if code := w.onlyChat(robin, sam.id, true); code != "" {
		t.Fatal(code)
	}
	next(t, news) // who may remove others there is someone else now
	if got := eldest(lee.at(side)); got != lee.id {
		t.Errorf("the eldest of the side chat is %q", got)
	}
	if code := w.endPlace(sam.at(side), lee.id); code != proto.ErrForbidden {
		t.Errorf("Sam removes someone from the side chat: %q", code)
	}
	if code := w.onlyChat(robin, sam.id, true); code != "" || !w.limited(robin, sam.id) {
		t.Errorf("saying it again: %q", code)
	}
	// Without a word it is neither on nor off.
	for _, body := range []any{map[string]any{}, map[string]any{"on": nil}, map[string]any{"on": "no"}} {
		if _, code, _ := w.do("PUT", "/v1/chats/"+robin.chat+"/seats/"+sam.id+"/only-chat", robin.cred, body, nil); code != proto.ErrBadRequest {
			t.Errorf("%v: %q", body, code)
		}
	}
	if !w.limited(robin, sam.id) {
		t.Error("a request that didn't say lifted it")
	}
	if code := w.onlyChat(robin, sam.id, false); code != "" || w.limited(robin, sam.id) {
		t.Errorf("off: %q", code)
	}
	w.onlyChat(robin, sam.id, true)

	// Robin leaves. Sam has been here longest by now, and Lee is next in line.
	if code := w.end(robin, robin.id); code != "" {
		t.Fatal(code)
	}
	if got := eldest(sam); got != lee.id {
		t.Errorf("after Robin comes %q", got)
	}
	if code := w.end(sam, kit.id); code != proto.ErrForbidden {
		t.Errorf("Sam removes someone: %q", code)
	}
	if code := w.onlyChat(sam, sam.id, false); code != proto.ErrOnlyChat {
		t.Errorf("Sam lifts it: %q", code)
	}
	if code := w.onlyChat(kit, sam.id, false); code != proto.ErrForbidden {
		t.Errorf("Kit lifts it: %q", code)
	}
	if code := w.onlyChat(lee, kit.id, true); code != "" {
		t.Errorf("Lee says it of Kit: %q", code)
	}
	// Then Lee goes too, and everyone who is left can only chat.
	pat := w.guest(lee)
	if code := w.end(lee, lee.id); code != "" {
		t.Fatal(code)
	}
	if got := eldest(sam); got != "" {
		t.Errorf("among those who only chat, %q may remove the others", got)
	}
	for _, p := range []*who{sam, kit, pat} {
		if code := w.end(p, map[bool]string{true: sam.id, false: kit.id}[p != sam]); p != kit && code != proto.ErrForbidden {
			t.Errorf("one of them removes another: %q", code)
		}
	}
	if _, code := w.post(sam, "just us"); code != "" {
		t.Errorf("talking: %q", code)
	}
	if code := w.end(sam, sam.id); code != "" {
		t.Errorf("leaving: %q", code)
	}
}

// signUp makes an account, and returns its device's token.
func (w *world) signUp(username string) proto.AccountAuthResponse {
	w.t.Helper()
	acc, _, _ := makeAccount(w.t, &accountWorld{t: w.t, hs: &httptest.Server{URL: w.url}}, username, "correct-horse", nil)
	return acc
}

func (w *world) claim(p *who, acc proto.AccountAuthResponse) string {
	w.t.Helper()
	sig, _ := proto.SignClaim(p.private, p.chat, p.id, acc.AccountID)
	_, code, _ := w.do("PUT", "/v1/chats/"+p.chat+"/seats/"+p.id+"/claim", acc.DeviceToken, proto.ClaimSeatRequest{Sig: sig}, nil)
	return code
}

func (p *who) as(acc proto.AccountAuthResponse) *who {
	q := *p
	_, device, secret, _ := proto.ParseBearer(acc.DeviceToken)
	q.cred = proto.FormatSeatToken(device, secret, p.id)
	return &q
}

// It is on the seat. Whatever happens to that, it stays.
func TestOnlyChattingStaysWithTheSeat(t *testing.T) {
	w := newWorld(t)
	robin := w.start()
	kit := w.mustJoin(robin, "all")
	sound := w.startIn(robin, true)
	sam, lee := w.guest(robin), w.mustJoin(robin, "all")
	w.enter(sam, sound)
	w.enter(lee, sound)

	// A new credential.
	cred := cryptokit.Token()
	sig, _ := proto.SignRotateCred(sam.private, sam.chat, sam.id, cryptokit.Hash(cred))
	if _, code, _ := w.do("PUT", "/v1/chats/"+sam.chat+"/seat-credential", sam.cred, proto.RotateCredentialRequest{CredentialHash: cryptokit.Hash(cred), Sig: sig}, nil); code != "" {
		t.Fatal(code)
	}
	sam.cred = cred
	w.bringsNobody("with another credential", sam, sound, kit)

	// An account of their own takes the seat over.
	acc := w.signUp("sam")
	if code := w.claim(sam, acc); code != "" {
		t.Fatal(code)
	}
	w.bringsNobody("signed in", sam.as(acc), sound, kit)
	if !w.limited(robin, sam.id) {
		t.Error("an account lifted it")
	}

	// Someone joins signed in, by a link for a guest.
	pat, theirs := w.newSeat(robin.chat, robin.key), w.signUp("pat")
	secret, _ := w.link(robin, "all", true)
	id, proof, _, _ := proto.LinkParts(secret)
	if _, code, _ := w.do("POST", "/v1/links/"+id+"/join", theirs.DeviceToken, proto.JoinRequest{Proof: proof, Seat: pat.id, CredentialHash: cryptokit.Hash(pat.cred), Card: pat.seal(proto.ForCard, "", `{"person":"Pat"}`)}, nil); code != "" {
		t.Fatal(code)
	}
	pat = pat.as(theirs)
	w.enter(pat, sound)
	w.bringsNobody("joined signed in", pat, sound, kit)

	// Lee invites Finch by username and is told after that. Finch has no invitation then.
	lees, finchs := w.signUp("lee"), w.signUp("finch")
	w.claim(lee, lees)
	lee = lee.as(lees)
	contact, _ := cryptokit.Public(cryptokit.Random(32))
	w.do("PUT", "/v1/invitations", finchs.DeviceToken, proto.PutInvitations{Contact: contact}, nil)
	id, _, _, _ = proto.LinkParts(w.invite(lee, "all"))
	if _, code, _ := w.do("POST", "/v1/chats/"+lee.chat+"/invitations", lee.cred, proto.SendInvitation{ID: id, Username: "finch", Box: []byte("sealed")}, nil); code != "" {
		t.Fatal(code)
	}
	waiting := func() int {
		var res proto.InvitationsResponse
		w.do("GET", "/v1/invitations", finchs.DeviceToken, nil, &res)
		return len(res.Invitations)
	}
	if waiting() != 1 {
		t.Fatal("Finch wasn't invited")
	}
	w.onlyChat(robin, lee.id, true)
	if waiting() != 0 {
		t.Error("Finch can still accept")
	}
	w.bringsNobody("an account told later", lee, sound, kit)

	// Saying that a person sits at an agent's seat, or giving it to someone else.
	w.onlyChat(robin, kit.id, false)
	scout := w.agent(kit)
	w.enter(scout, sound)
	w.onlyChat(robin, kit.id, true)
	no := false
	w.do("PUT", "/v1/chats/"+scout.chat+"/seat", scout.cred, proto.PutSeat{Agent: &no}, nil)
	w.bringsNobody("no longer an agent", scout, sound, pat)
	yes := true
	w.do("PUT", "/v1/chats/"+scout.chat+"/seat", scout.cred, proto.PutSeat{Agent: &yes}, nil)
	sig, _ = proto.SignEnd(kit.private, kit.chat, kit.id, kit.id)
	if _, code, _ := w.do("POST", "/v1/chats/"+kit.chat+"/seats/"+kit.id+"/end", kit.cred, proto.EndRequest{Sig: sig, GoesOn: robin.id}, nil); code != "" {
		t.Fatal(code)
	}
	w.bringsNobody("an agent that goes on with someone else", scout, sound, pat)
	// The other way round: someone's other seat, with an agent, goes for the one that only chats.
	other := w.mustJoin(robin, "all")
	pip := w.agent(other)
	w.enter(pip, sound)
	sig, _ = proto.SignEnd(other.private, other.chat, other.id, other.id)
	w.do("POST", "/v1/chats/"+other.chat+"/seats/"+other.id+"/end", other.cred, proto.EndRequest{Sig: sig, GoesOn: sam.id}, nil)
	w.bringsNobody("an agent that goes on with a guest", pip, sound, pat)
}

// On a closed server a guest gets no account at the address everyone has.
func TestAGuestMakesNoAccountOnAClosedServer(t *testing.T) {
	w := newWorld(t)
	robin := w.start()
	sam := w.guest(robin)
	w.s.Closed = true
	for name, cred := range map[string]string{"a guest": sam.cred, "nobody": ""} {
		if st, code, _ := w.do("POST", "/v1/accounts", cred, proto.CreateAccountRequest{Username: "sam"}, nil); st != http.StatusForbidden || code != proto.ErrForbidden {
			t.Errorf("%s makes an account: %d %q", name, st, code)
		}
	}
	if !w.limited(robin, sam.id) {
		t.Error("it was lifted")
	}
}

// A new seat has only what its link says. The server can't know that the same
// person sits there, and doesn't try to.
func TestLeavingAndComingBackIsANewSeat(t *testing.T) {
	w := newWorld(t)
	robin := w.start()
	open := w.invite(robin, "all") // for somebody else
	sam := w.guest(robin)
	if code := w.end(sam, sam.id); code != "" {
		t.Fatal(code)
	}
	again := w.newSeat(robin.chat, robin.key)
	if code, _ := w.join(open, again); code != "" {
		t.Fatal(code)
	}
	if !w.limited(robin, sam.id) || w.limited(robin, again.id) {
		t.Error("the seat Sam left can only chat, and the new one can do everything")
	}
	w.mustJoin(again, "all")
	if _, code := w.link(sam, "all", false); code != proto.ErrLeft {
		t.Errorf("a link from the seat Sam left: %q", code)
	}
}

// A restored server knows it from the snapshot, and nobody gets around it with
// what they give back.
func TestOnlyChattingAfterARestore(t *testing.T) {
	w := newWorld(t)
	robin := w.start()
	kit := w.mustJoin(robin, "all")
	sam := w.guest(robin)
	sound := w.startIn(robin, true)
	w.enter(sam, sound)
	restore := w.snapshot(w.dir())
	ideas := w.startIn(robin, false, sam)
	said, _ := w.post(sam.at(ideas), "since the snapshot")
	kept := w.keep(sam, ideas)
	restore()
	w.bringsNobody("after a restore", sam, sound, kit)

	give := func(r room, req proto.ReplayRequest) string {
		_, code, _ := w.do("POST", "/v1/chats/"+r.Chat+"/replay", sam.cred, req, nil)
		return code
	}
	in := func(r room, seat string) bool {
		st, _ := w.state(robin.at(r))
		for _, s := range st.Seats {
			if s.ID == seat && s.State == "in" {
				return true
			}
		}
		return false
	}
	// A place that Sam makes up, or someone Sam makes up.
	nobody := w.newSeat(sam.chat, sam.key)
	for name, by := range map[string]*who{"Sam": sam, "nobody": nobody} {
		w.do("POST", "/v1/chats/"+sound.Chat+"/replay", sam.cred, proto.ReplayRequest{Entries: []proto.Entry{
			entryOf(by.place(sound.Chat, cryptokit.ID(), by.id, 0)), entryOf(by.place(sound.Chat, cryptokit.ID(), kit.id, 0))}}, nil)
		if in(sound, kit.id) {
			t.Errorf("Kit is in by the word of %s", name)
		}
	}
	// A chat that Sam makes up, whoever is said to have started it.
	for name, starter := range map[string]*who{"Sam": sam, "nobody": nobody, "Robin": robin} {
		r := room{key: cryptokit.Random(32)}
		r.StartChat = proto.StartChat{Group: sam.chat, Starter: starter.id, Open: true, KeyID: proto.KeyID(r.key)}
		r.Chat = proto.ChatIn(r.Group, r.Starter, r.Open, r.KeyID)
		r.About = sam.about(r)
		places := []proto.Entry{entryOf(sam.place(r.Chat, cryptokit.ID(), sam.id, 0))}
		if starter != robin { // whose word Sam doesn't have
			places = append(places, entryOf(starter.place(r.Chat, r.Chat, starter.id, 0)))
		}
		if code := give(r, proto.ReplayRequest{Start: &r.StartChat, Places: places}); code != proto.ErrNotFound {
			t.Errorf("a chat that %s is said to have started: %q", name, code)
		}
	}
	if n := len(w.chats(robin).Chats); n != 1 {
		t.Errorf("%d chats beside it", n)
	}
	// What Robin did comes back, also from Sam.
	if code := w.giveBack(sam, kept); code != "" {
		t.Fatalf("giving back Robin's chat: %q", code)
	}
	if !w.sees(robin.at(ideas), said) || !in(ideas, sam.id) {
		t.Error("it didn't come back")
	}
	w.bringsNobody("in what came back", sam, ideas, kit)
}

// Whatever someone says gets a later time than what was said before, by a clock
// that stands still or goes back too. What a device remembers from before a
// restore counts by its time, and only until someone says something new.
func TestWhenItWasSaidWhoOnlyChats(t *testing.T) {
	w := newWorld(t)
	robin := w.start()
	sam, kit := w.mustJoin(robin, "all"), w.mustJoin(robin, "all")
	is := func(when string, on bool, at int64) {
		t.Helper()
		if got, said := w.limited(robin, sam.id), w.saidAt(robin, sam.id); got != on || said != at {
			t.Errorf("%s: %v since %d, want %v since %d", when, got, said, on, at)
		}
	}
	is("nothing was said", false, 0)
	early := w.snapshot(w.dir())
	lee := w.guest(robin)
	if w.saidAt(robin, lee.id) == 0 {
		t.Error("a guest who joins has no time")
	}
	w.onlyChat(robin, sam.id, true)
	first := w.saidAt(robin, sam.id)
	restore := w.snapshot(w.dir())
	w.onlyChat(robin, sam.id, false)
	second := w.saidAt(robin, sam.id)
	w.back(time.Hour)
	before, _ := w.state(robin)
	w.onlyChat(robin, sam.id, false) // it is off already
	third := w.saidAt(robin, sam.id)
	if after, _ := w.state(robin); after.Rev == before.Rev {
		t.Error("nobody hears that it was said again")
	}
	if first == 0 || second <= first || third <= second {
		t.Fatalf("said at %d, %d and %d", first, second, third)
	}
	if code := w.onlyChatAt(robin, sam.id, true, third+1); code != "" {
		t.Error(code)
	}
	is("remembered, on a server that forgot nothing", false, third)

	restore()
	w.back(24 * time.Hour) // the new machine's clock is far behind
	is("restored", true, first)
	for name, at := range map[string]int64{"an older time": first - 1, "the same time": first, "zero": 0, "a time before time": -1} {
		if code := w.onlyChatAt(robin, sam.id, false, at); code != "" {
			t.Errorf("%s: %q", name, code)
		}
		is(name, true, first)
	}
	for name, x := range map[string]struct {
		by, target *who
		want       string
	}{"another member": {kit, sam, proto.ErrForbidden}, "the guest": {sam, sam, proto.ErrOnlyChat}, "another guest": {lee, sam, proto.ErrOnlyChat}, "of oneself": {robin, robin, proto.ErrForbidden}} {
		if code := w.onlyChatAt(x.by, x.target.id, false, third); code != x.want {
			t.Errorf("%s: %q", name, code)
		}
		is(name, true, first)
	}
	for _, x := range []struct {
		on bool
		at int64
	}{{false, second}, {true, second}, {false, third}} { // what comes last wins, and a tie changes nothing
		if code := w.onlyChatAt(robin, sam.id, x.on, x.at); code != "" {
			t.Error(code)
		}
		is("remembered", false, max(second, min(x.at, third)))
	}
	w.onlyChat(robin, sam.id, false) // as it is already
	now := w.saidAt(robin, sam.id)
	if now <= third {
		t.Errorf("said at %d, after %d", now, third)
	}
	if code := w.onlyChatAt(robin, sam.id, true, now+1000); code != "" {
		t.Error(code)
	}
	is("remembered, after someone said it anew", false, now)

	// A guest that this server never knew comes in again as one. That is a new word too.
	early()
	secret, _ := w.link(robin, "all", true)
	if code, _ := w.join(secret, lee); code != "" {
		t.Fatal(code)
	}
	w.onlyChatAt(robin, lee.id, false, w.saidAt(robin, lee.id)+1000)
	if !w.limited(robin, lee.id) {
		t.Error("something from before lifted what the new link says")
	}
}

// An agent that starts to only chat because it goes on with a guest does so from
// then on.
func TestAnAgentGoesOnWithAGuest(t *testing.T) {
	w := newWorld(t)
	robin := w.start()
	sam, other := w.guest(robin), w.mustJoin(robin, "all")
	free, held := w.agent(other), w.agent(other)
	w.onlyChat(robin, held.id, true)
	before := w.saidAt(robin, held.id)
	now := w.tick()
	sig, _ := proto.SignEnd(other.private, other.chat, other.id, other.id)
	if _, code, _ := w.do("POST", "/v1/chats/"+other.chat+"/seats/"+other.id+"/end", other.cred, proto.EndRequest{Sig: sig, GoesOn: sam.id}, nil); code != "" {
		t.Fatal(code)
	}
	if !w.limited(robin, free.id) || w.saidAt(robin, free.id) != now || !w.limited(robin, held.id) || w.saidAt(robin, held.id) != before {
		t.Errorf("one since %d, want %d, and one since %d, want %d", w.saidAt(robin, free.id), now, w.saidAt(robin, held.id), before)
	}
}
