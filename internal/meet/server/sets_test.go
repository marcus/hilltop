package server

// What a person with several devices relies on. The devices here do whatever
// they like. They are invented, and so is everything they say.

import (
	"bytes"
	"crypto/ed25519"
	"encoding/hex"
	"encoding/json"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/meet/proto"
)

// here is how the devices write the server's address.
const here = "https://chat.example.org"

type device struct {
	private []byte
	proto.Device
}

type person struct {
	t       *testing.T
	set     string
	shared  []byte
	key     []byte // signs the next statement. On a real device only before there is a password.
	last    proto.Statement
	said    []proto.SignedStatement
	devices map[string]device
}

func newDevice() device {
	private, public, _ := cryptokit.SigningKey()
	_, box, _ := cryptokit.Keypair()
	return device{private, proto.Device{ID: hex.EncodeToString(public), Box: hex.EncodeToString(box)}}
}

// newPerson is a set of one, as every app makes when it first runs.
func newPerson(t *testing.T, first string) *person {
	key, public, _ := cryptokit.SigningKey()
	p := &person{t: t, set: proto.SetID(hex.EncodeToString(public)), shared: cryptokit.Random(32), key: key, devices: map[string]device{first: newDevice()}}
	p.say(p.devices[first].Device)
	return p
}

// copy is the same person from here on, for telling another story.
func (p *person) copy() *person {
	q := *p
	q.said, q.devices = append([]proto.SignedStatement{}, p.said...), map[string]device{}
	for name, d := range p.devices {
		q.devices[name] = d
	}
	return &q
}

// next writes a statement that follows, and the key it names.
func (p *person) next(devices []proto.Device) (proto.Statement, []byte) {
	key, public, _ := cryptokit.SigningKey()
	s := proto.Statement{Set: p.set, N: int64(len(p.said)) + 1, By: hex.EncodeToString(ed25519.PrivateKey(p.key).Public().(ed25519.PublicKey)), Devices: devices, Key: hex.EncodeToString(public)}
	if len(p.said) > 0 {
		s.Prev = cryptokit.Hash(string(p.said[len(p.said)-1].B))
	}
	return s, key
}

func (p *person) sign(s proto.Statement, key []byte) {
	p.t.Helper()
	signed, err := proto.SignStatement(p.key, s)
	if err != nil {
		p.t.Fatal(err)
	}
	p.said, p.key, p.last = append(p.said, signed), key, s
}

func (p *person) say(devices ...proto.Device) { p.t.Helper(); p.sign(p.next(devices)) }

func (p *person) add(name string) {
	if _, known := p.devices[name]; !known {
		p.devices[name] = newDevice()
	}
	p.say(append(append([]proto.Device{}, p.last.Devices...), p.devices[name].Device)...)
}

func (p *person) remove(name string) {
	var rest []proto.Device
	for _, d := range p.last.Devices {
		if d.ID != p.devices[name].ID {
			rest = append(rest, d)
		}
	}
	p.say(rest...)
}

// joins ends this set, which becomes part of another.
func (p *person) joins(other *person) {
	s, _ := p.next([]proto.Device{})
	s.Key, s.Into = "", other.set
	p.sign(s, nil)
}

// shows is what one of the devices shows this server for the person's seats.
func (p *person) shows(name string) string { return p.showsFor(p.devices[name], here) }
func (p *person) showsFor(d device, server string) string {
	p.t.Helper()
	secret, err := proto.SharedAt(p.shared, server)
	if err != nil {
		p.t.Fatal(err)
	}
	s, err := proto.Show(d.private, p.set, secret)
	if err != nil {
		p.t.Fatal(err)
	}
	return s
}

// on is a seat as another of the person's devices uses it. d may be a device
// of a set that this one's became part of.
func (p *who) on(d device) *who {
	q := *p
	q.cred = p.me.showsFor(d, here) + "." + p.id
	return &q
}

func (w *world) bring(set string, r proto.PutStatements) string {
	_, code, _ := w.do("POST", "/v1/sets/"+set+"/statements", "", r, nil)
	return code
}

// tell brings the server everything a person has said. shows come from the
// devices that do it.
func (w *world) tell(p *person, shows ...string) string {
	return w.bring(p.set, proto.PutStatements{Statements: p.said, Shows: shows})
}

func (w *world) mustTell(p *person, shows ...string) {
	w.t.Helper()
	if code := w.tell(p, shows...); code != "" {
		w.t.Fatalf("the server refused a statement: %s", code)
	}
}

// word tells the server the same, and returns its word for what it has now.
func (w *world) word(p *person) string {
	w.t.Helper()
	var res proto.PutStatementsResponse
	if _, code, _ := w.do("POST", "/v1/sets/"+p.set+"/statements", "", proto.PutStatements{Statements: p.said}, &res); code != "" || res.N != int64(len(p.said)) || res.Had == "" {
		w.t.Fatalf("the server refused a statement: %s %+v", code, res)
	}
	return res.Had
}

// setWorld is a server whose people all have sets.
func setWorld(t *testing.T) *world { w := newWorld(t); w.sets = true; return w }

// with adds a device to someone's set and returns the seat as it uses it.
func (w *world) with(p *who, name string) *who {
	w.t.Helper()
	p.me.add(name)
	w.mustTell(p.me)
	return p.on(p.me.devices[name])
}

// refusedEverywhere tries every request there is about a chat.
func (w *world) refusedEverywhere(p *who, want string) {
	w.t.Helper()
	id, file := cryptokit.ID(), cryptokit.ID()
	linkID, proof, _, _ := proto.LinkParts(cryptokit.Random(32))
	card, marker := p.seal(proto.ForCard, "", "x"), p.seal(proto.ForMarker, "", "x")
	leave, _ := proto.SignEnd(p.private, p.chat, p.id, p.id)
	for _, r := range []struct {
		method, path string
		in           any
	}{
		{"GET", "/log?after=0", nil},
		{"GET", "/state", nil},
		{"POST", "/log", proto.PostRequest{ID: id, Body: p.seal(proto.ForEntry, id, "hi")}},
		{"POST", "/links", proto.CreateLink{ID: linkID, ProofHash: cryptokit.Hash(proof), Note: []byte("x"), History: "all"}},
		{"DELETE", "/links/" + linkID, nil},
		{"PUT", "/seat", proto.PutSeat{Card: &card, Marker: &marker}},
		{"POST", "/seats/" + p.id + "/end", proto.EndRequest{Sig: leave}},
		{"POST", "/replay", proto.ReplayRequest{}},
		{"POST", "/files", proto.BeginFile{ID: file, Size: 1}},
		{"PUT", "/files/" + file + "/0", nil},
		{"GET", "/files/" + file + "/0", nil},
	} {
		if status, code, _ := w.do(r.method, "/v1/chats/"+p.chat+r.path, p.cred, r.in, nil); status == 200 || code != want {
			w.t.Errorf("%s %s answers %d %q, not %q", r.method, r.path, status, code, want)
		}
	}
	if ev := next(w.t, w.stream(p)); len(ev.Chats) != 1 || ev.Chats[0].Gone != want {
		w.t.Errorf("a new stream says %+v, not %q", ev, want)
	}
}

func (w *world) works(p *who) {
	w.t.Helper()
	if _, code := w.post(p, "still here"); code != "" {
		w.t.Errorf("a device that stays can't post: %s", code)
	}
	if res, code := w.log(p, 0); code != "" || len(res.Entries) == 0 {
		w.t.Errorf("a device that stays can't read: %s", code)
	}
}

func ended(ch <-chan proto.StreamEvent) bool {
	for {
		select {
		case _, ok := <-ch:
			if !ok {
				return true
			}
		case <-time.After(2 * time.Second):
			return false
		}
	}
}

// Every promise the server makes holds for a seat that belongs to a set.
func TestEverythingHoldsForSets(t *testing.T) {
	withSets = true
	defer func() { withSets = false }()
	for name, f := range map[string]func(*testing.T){
		"stranger": TestStrangerGetsNothing, "links": TestSpentLinks, "leaving": TestLeavingEndsAccessAtOnce,
		"history": TestHistoryStopsWhereTheInviterSaid, "posing": TestMembersCannotPoseAsEachOther, "streams": TestStreamsAreForSeats,
		"endings": TestRemovingSomeoneAlwaysWorks, "endings after a restore": TestRemovingSomeoneAlwaysWorksAfterARestore,
		"files": TestAFileGoesToTheOthersWhole, "fetching": TestOnlyASeatCanFetchAFile, "file history": TestFilesFollowTheHistoryRule, "uploads": TestMembersCannotTouchEachOthersUploads,
	} {
		t.Run(name, f)
	}
}

func TestARemovedDeviceIsOut(t *testing.T) {
	w := setWorld(t)
	mac := w.start()
	laptop, phone := w.with(mac, "laptop"), w.with(mac, "phone")
	sam := w.mustJoin(laptop, "all")
	for _, p := range []*who{laptop, phone} {
		w.works(p)
	}
	other := w.start() // a chat the laptop has nothing to do with
	mine, theirs := w.invite(laptop, "all"), w.invite(phone, "all")
	begun := cryptokit.ID()
	w.begin(laptop, begun, 3)
	open, stays := w.stream(laptop), w.stream(phone)
	next(t, open)
	next(t, stays)

	// An upload that has started when the laptop goes, and ends afterwards.
	body, write := io.Pipe()
	done := make(chan string, 1)
	go func() {
		req, _ := http.NewRequest("PUT", w.url+piecePath(laptop.chat, begun, 0), body)
		req.Header.Set("Authorization", "Bearer "+laptop.cred)
		res, err := http.DefaultClient.Do(req)
		if err != nil {
			done <- err.Error()
			return
		}
		defer res.Body.Close()
		var pe proto.Error
		json.NewDecoder(res.Body).Decode(&pe)
		done <- pe.Code
	}()
	piece := cryptokit.Random(3 + 28)
	write.Write(piece[:10])

	mac.me.remove("laptop")
	w.mustTell(mac.me, mac.me.shows("phone"))

	if !ended(open) {
		t.Error("its open stream goes on")
	}
	write.Write(piece[10:])
	write.Close()
	if code := <-done; code != proto.ErrDeviceRemoved {
		t.Errorf("its upload ended with %q", code)
	}
	w.refusedEverywhere(laptop, proto.ErrDeviceRemoved)
	if code, _ := w.join(mine, w.newSeat(mac.chat, mac.key)); code != proto.ErrLinkRevoked {
		t.Errorf("a link it made answers %q", code)
	}
	if code, _ := w.join(theirs, w.newSeat(mac.chat, mac.key)); code != "" {
		t.Errorf("a link another device made answers %q", code)
	}
	// It starts no chat and joins none as the person, and it can't tie a seat.
	seat := w.newSeat(cryptokit.ID(), cryptokit.Random(32))
	seat.me, seat.cred = laptop.me, laptop.cred
	if status, code, _ := w.do("POST", "/v1/chats", seat.cred, proto.CreateChat{Chat: seat.chat, Seat: seat.id, Card: seat.seal(proto.ForCard, "", "x")}, nil); status == 200 || code != proto.ErrDeviceRemoved {
		t.Errorf("it starts a chat: %q", code)
	}
	if code, _ := w.join(w.invite(other, "all"), func() *who { s := *seat; s.chat, s.key = other.chat, other.key; return &s }()); code != proto.ErrDeviceRemoved {
		t.Errorf("it joins a chat: %q", code)
	}
	for _, p := range []*who{mac, phone, sam} {
		w.works(p)
	}
	// Not even the key brings it back as the device it was.
	again := mac.me.copy()
	again.add("laptop")
	if code := w.tell(again); code != proto.ErrBadRequest {
		t.Errorf("a device that was out is listed again: %q", code)
	}
	select {
	case _, ok := <-stays:
		if !ok {
			t.Error("the phone's stream was closed as well")
		}
	case <-time.After(5 * time.Second):
		t.Error("the phone's stream says nothing")
	}
	// It learns how it came to be out, and nothing that happens later.
	mac.me.add("tablet")
	w.mustTell(mac.me)
	for shown, want := range map[string]int{laptop.cred: 4, phone.cred: 5} {
		var res proto.StatementsResponse
		_, code, _ := w.do("GET", "/v1/sets/"+mac.me.set+"/statements", strings.TrimSuffix(shown, "."+mac.id), nil, &res)
		if code != "" || len(res.Statements) != want {
			t.Errorf("a device reads %d statements (%s), not %d", len(res.Statements), code, want)
		}
	}
	if _, code, _ := w.do("GET", "/v1/sets/"+mac.me.set+"/statements", other.cred, nil, nil); code != proto.ErrNotFound {
		t.Errorf("a stranger asking for statements gets %q", code)
	}
}

// A friend's server has only what it is brought, and anyone may bring it.
func TestARemovalReachesAnotherServer(t *testing.T) {
	w := setWorld(t)
	mac := w.start()
	laptop := w.with(mac, "laptop")
	link := w.invite(laptop, "all")
	mac.me.remove("laptop")
	w.works(laptop) // it hasn't heard
	// The laptop itself, or anyone else, brings the news and shows nothing.
	w.mustTell(mac.me)
	w.refusedEverywhere(laptop, proto.ErrDeviceRemoved)
	// What the laptop says about its links doesn't count. The mac's word does.
	w.mustTell(mac.me, laptop.me.shows("laptop"))
	var st proto.StateResponse
	if w.do("GET", "/v1/chats/"+mac.chat+"/state", mac.cred, nil, &st); len(st.Links) != 1 || st.Links[0].State != "open" {
		t.Fatalf("links: %+v", st.Links)
	}
	w.mustTell(mac.me, mac.me.shows("mac"))
	if code, _ := w.join(link, w.newSeat(mac.chat, mac.key)); code != proto.ErrLinkRevoked {
		t.Errorf("its link answers %q", code)
	}
}

func TestOnlyTheKeyChangesTheList(t *testing.T) {
	w := setWorld(t)
	mac := w.start()
	w.with(mac, "laptop")
	me := mac.me
	thief := newDevice()
	list := append(append([]proto.Device{}, me.last.Devices...), thief.Device)
	old := newPerson(t, "x") // any other key
	send := func(p *person, change func(*proto.Statement)) string {
		s, _ := me.next(list)
		change(&s)
		b, _ := json.Marshal(s)
		signer := me.key
		if p != nil {
			signer = p.key
		}
		sig, _ := cryptokit.Sign(signer, append([]byte("hilltop/m1/statement\n"), b...))
		return w.bring(me.set, proto.PutStatements{Statements: []proto.SignedStatement{{B: b, S: sig}}})
	}
	for name, f := range map[string]func() string{
		"another key":              func() string { return send(old, func(*proto.Statement) {}) },
		"another key that says so": func() string { return send(old, func(s *proto.Statement) { s.By = hex.EncodeToString(old.key[32:]) }) },
		"a number further on":      func() string { return send(nil, func(s *proto.Statement) { s.N++ }) },
		"a number from before":     func() string { return send(nil, func(s *proto.Statement) { s.N-- }) },
		"after another":            func() string { return send(nil, func(s *proto.Statement) { s.Prev = cryptokit.Hash("x") }) },
		"for another set":          func() string { return send(nil, func(s *proto.Statement) { s.Set = old.set }) },
		"a device twice": func() string {
			return send(nil, func(s *proto.Statement) { s.Devices = append(s.Devices, s.Devices[0]) })
		},
		"a name that is too long": func() string { return send(nil, func(s *proto.Statement) { s.Devices[0].Name = make([]byte, 513) }) },
		"an end with a list":      func() string { return send(nil, func(s *proto.Statement) { s.Key, s.Into = "", old.set }) },
		"an end with a key": func() string {
			return send(nil, func(s *proto.Statement) { s.Devices, s.Into = []proto.Device{}, old.set })
		},
		"an end in itself": func() string {
			return send(nil, func(s *proto.Statement) { s.Devices, s.Key, s.Into = []proto.Device{}, "", me.set })
		},
		"no key": func() string { return send(nil, func(s *proto.Statement) { s.Key = "" }) },
		"the first one, again": func() string {
			return w.bring(me.set, proto.PutStatements{Statements: []proto.SignedStatement{old.said[0]}})
		},
		"someone else's set":         func() string { return w.bring(old.set, proto.PutStatements{Statements: me.said}) },
		"nothing for an unknown set": func() string { return w.bring(old.set, proto.PutStatements{}) },
		"a first one for someone's set": func() string {
			s := proto.Statement{Set: old.set, N: 1, By: hex.EncodeToString(thief.private[32:]), Devices: []proto.Device{thief.Device}, Key: hex.EncodeToString(thief.private[32:])}
			signed, _ := proto.SignStatement(thief.private, s)
			return w.bring(old.set, proto.PutStatements{Statements: []proto.SignedStatement{signed}})
		},
		"a set that starts later": func() string { return w.bring(old.set, proto.PutStatements{Statements: me.said[1:]}) },
	} {
		list = append(append([]proto.Device{}, me.last.Devices...), thief.Device)
		if code := f(); code == "" {
			t.Errorf("%s is accepted", name)
		}
	}
	list = append(append([]proto.Device{}, me.last.Devices...), thief.Device)
	if code := send(nil, func(s *proto.Statement) { s.N++ }); code != proto.ErrStatements {
		t.Errorf("a gap answers %q, and the caller can't know what to bring", code)
	}
	if _, code := w.log(mac.on(thief), 0); code != proto.ErrStatements {
		t.Errorf("a device nobody listed gets %q", code)
	}
	w.works(mac)
}

// The bytes are read in one way. Go takes a field in any case, and the last of
// two with one name.
func TestAStatementIsReadOneWay(t *testing.T) {
	w := setWorld(t)
	me := w.start().me
	s, _ := me.next(me.last.Devices)
	good, _ := json.Marshal(s)
	send := func(b []byte) string {
		sig, _ := cryptokit.Sign(me.key, append([]byte("hilltop/m1/statement\n"), b...))
		return w.bring(me.set, proto.PutStatements{Statements: []proto.SignedStatement{{B: b, S: sig}}})
	}
	for name, f := range map[string]func(string) string{
		"a field in another case": func(b string) string { return strings.Replace(b, `"devices"`, `"Devices"`, 1) },
		"a field twice":           func(b string) string { return strings.Replace(b, `"devices"`, `"devices":[],"devices"`, 1) },
		"a field nobody knows":    func(b string) string { return strings.Replace(b, `"devices"`, `"more":1,"devices"`, 1) },
		"another order":           func(b string) string { return `{"n":2,` + strings.Replace(b[1:], `"n":2,`, "", 1) },
		"a space":                 func(b string) string { return b + " " },
		"a letter written as a code": func(b string) string {
			return strings.Replace(b, `"key":"`+s.Key[:1], `"key":"`+`\u00`+hex.EncodeToString([]byte(s.Key[:1])), 1)
		},
		"no list": func(b string) string {
			return b[:strings.Index(b, `"devices":`)] + `"devices":null,"key"` + strings.Split(b, `"key"`)[1]
		},
		"an empty name": func(b string) string { return strings.Replace(b, `"box"`, `"name":"","box"`, 1) },
	} {
		if bad := f(string(good)); bad == string(good) {
			t.Errorf("%s: the test changed nothing", name)
		} else if code := send([]byte(bad)); code != proto.ErrBadRequest {
			t.Errorf("%s answers %q", name, code)
		}
	}
	if code := send(good); code != "" {
		t.Errorf("the statement itself answers %q", code)
	}
}

// The server goes back to before a removal. The first device that stayed shuts
// the other out again, with whoever it let in since.
func TestARestoreDoesNotKeepARemovedDevice(t *testing.T) {
	for _, quick := range []bool{false, true} { // whether the removed device brings the news first
		w := setWorld(t)
		mac := w.start()
		laptop, phone := w.with(mac, "laptop"), w.with(mac, "phone")
		before := w.mustJoin(laptop, "all") // the person said they could stay
		restore := w.snapshot(w.dir())
		mac.me.remove("laptop")
		w.mustTell(mac.me, mac.me.shows("mac"))
		w.refusedEverywhere(laptop, proto.ErrDeviceRemoved)
		had := w.word(mac.me)
		restore()

		w.works(laptop) // until then it is in again
		guest := w.mustJoin(laptop, "all")
		friend := w.mustJoin(guest, "all")
		ours := w.mustJoin(phone, "all")
		passing := w.mustJoin(laptop, "all")
		stayed := w.mustJoin(passing, "all")
		if code := w.end(passing, passing.id); code != "" { // gone, and whoever they let in is not
			t.Fatal(code)
		}
		left := w.invite(laptop, "all")
		if quick {
			w.bring(mac.me.set, proto.PutStatements{Statements: mac.me.said, Shows: []string{mac.me.shows("laptop")}, Had: had})
			w.refusedEverywhere(laptop, proto.ErrDeviceRemoved)
		}
		for range 2 { // once more changes nothing
			if code := w.bring(mac.me.set, proto.PutStatements{Statements: mac.me.said, Shows: []string{phone.me.shows("phone")}, Had: had}); code != "" {
				t.Fatalf("the phone gives back what the server forgot: %s", code)
			}
		}
		w.refusedEverywhere(laptop, proto.ErrDeviceRemoved)
		w.refusedEverywhere(guest, proto.ErrRemoved)
		w.refusedEverywhere(friend, proto.ErrRemoved)
		w.refusedEverywhere(stayed, proto.ErrRemoved)
		w.refusedEverywhere(passing, proto.ErrLeft)
		if code, _ := w.join(left, w.newSeat(mac.chat, mac.key)); code != proto.ErrLinkRevoked {
			t.Errorf("a link it made since answers %q", code)
		}
		for _, p := range []*who{mac, phone, before, ours} {
			w.works(p)
		}
	}
}

// On a server that was restored long ago, a removal is an ordinary one. People
// the device let in stay unless the person says otherwise.
func TestGuestsStayWhenTheRemovalIsNew(t *testing.T) {
	w := setWorld(t)
	mac := w.start()
	laptop := w.with(mac, "laptop")
	had := w.word(mac.me)
	w.snapshot(w.dir())()
	guest := w.mustJoin(laptop, "all")
	mac.me.remove("laptop")
	for _, word := range []string{had, w.word(mac.me)} {
		if code := w.bring(mac.me.set, proto.PutStatements{Statements: mac.me.said, Shows: []string{mac.me.shows("mac")}, Had: word}); code != "" {
			t.Fatal(code)
		}
	}
	w.works(guest)
	w.refusedEverywhere(laptop, proto.ErrDeviceRemoved)
	// The person's devices can tell who came in through the laptop. Others can't.
	var mine, theirs proto.StateResponse
	w.do("GET", "/v1/chats/"+mac.chat+"/state", mac.cred, nil, &mine)
	w.do("GET", "/v1/chats/"+mac.chat+"/state", guest.cred, nil, &theirs)
	x, _ := proto.ReadShown(mac.me.shows("mac"))
	found := false
	for _, s := range mine.Seats {
		found = found || s.ID == guest.id && s.Through == x.Mark(laptop.me.devices["laptop"].ID, mac.chat)
	}
	if !found {
		t.Errorf("the mac can't tell who the laptop let in: %+v", mine.Seats)
	}
	for _, s := range theirs.Seats {
		if s.Through != "" {
			t.Error("a guest is told which device let someone in")
		}
	}
}

// Only the server knows what it had before it was restored. Otherwise a member
// could remove people they have no say over, by taking a device of their own off
// their list and dating that back.
func TestOnlyTheServerSaysWhatItHad(t *testing.T) {
	w := setWorld(t)
	robin := w.start()
	mallory := w.mustJoin(robin, "all")
	w.with(robin, "phone")
	w.with(robin, "tablet") // so the word for robin's set goes as far as mallory needs
	before, robins := w.word(mallory.me), w.word(robin.me)
	w.snapshot(w.dir())()
	other := w.with(mallory, "other")
	sam := w.mustJoin(other, "all")
	if code := w.end(mallory, sam.id); code != proto.ErrForbidden {
		t.Fatalf("removing sam answers %q", code)
	}
	mallory.me.remove("other")
	now := w.word(mallory.me)
	p, q := strings.Split(before, "."), strings.Split(now, ".")
	for name, word := range map[string]string{
		"its word for now": now, "its word from before": before, "someone else's": robins,
		"another number": p[0] + ".3." + p[2], "a number alone": "3", "another epoch": p[0] + "." + q[1] + "." + q[2],
		"no proof": p[0] + ".3.", "nonsense": "a.b.c",
	} {
		if code := w.bring(mallory.me.set, proto.PutStatements{Statements: mallory.me.said, Shows: []string{mallory.me.shows("mac")}, Had: word}); code != "" {
			t.Errorf("%s: a statement is refused: %q", name, code)
		}
		if _, code := w.log(sam, 0); code != "" {
			t.Fatalf("%s: mallory removed sam: %q", name, code)
		}
	}
}

// A device that came along with its set was never out, so its guests are not
// those of a device that was out before the restore.
func TestComingAlongIsNotBeingOut(t *testing.T) {
	w := setWorld(t)
	mac, laptop := w.start(), w.start()
	one, two := mac.me, laptop.me
	one.devices["laptop"] = two.devices["mac"]
	one.add("laptop")
	one.add("phone")
	two.joins(one)
	had := map[*person]string{}
	bring := func(name string) {
		t.Helper()
		for _, p := range []*person{one, two} {
			r := proto.PutStatements{Statements: p.said, Shows: []string{one.shows(name), two.showsFor(one.devices[name], here)}, Had: had[p]}
			if code := w.bring(p.set, r); code != "" {
				t.Fatalf("%s brings statements: %s", name, code)
			}
		}
	}
	bring("mac")
	had[one], had[two] = w.word(one), w.word(two)
	w.snapshot(w.dir())()
	bring("laptop")
	guest := w.mustJoin(laptop, "all")
	friend := w.mustJoin(guest, "all")
	one.remove("laptop") // an ordinary removal, long after the restore
	bring("mac")
	bring("phone") // which slept through all of it
	w.refusedEverywhere(laptop, proto.ErrDeviceRemoved)
	w.works(guest)
	w.works(friend)
}

// The device in your hand can take itself off, also when it is the only one.
func TestSigningOutClosesItsLinks(t *testing.T) {
	w := setWorld(t)
	mac := w.start()
	phone := w.with(mac, "phone")
	sam := w.mustJoin(mac, "all")
	for _, x := range []struct {
		name string
		seat *who
	}{{"mac", mac}, {"phone", phone}} {
		link := w.invite(x.seat, "all")
		mac.me.remove(x.name)
		w.mustTell(mac.me, mac.me.shows(x.name))
		w.refusedEverywhere(x.seat, proto.ErrDeviceRemoved)
		if code, _ := w.join(link, w.newSeat(mac.chat, mac.key)); code != proto.ErrLinkRevoked {
			t.Errorf("after the %s signed out its link answers %q", x.name, code)
		}
	}
	w.works(sam)
	mac.me.add("tablet") // signing in again later
	w.mustTell(mac.me)
	w.works(mac.on(mac.me.devices["tablet"]))
}

// Two histories that part ways: the server keeps the one it heard first.
func TestTheFirstHistoryStays(t *testing.T) {
	w := setWorld(t)
	mac := w.start()
	other := mac.me.copy()
	mac.me.add("phone")
	other.add("tablet")
	w.mustTell(mac.me)
	if code := w.tell(other); code != proto.ErrConflict {
		t.Errorf("another history answers %q", code)
	}
	if _, code := w.log(mac.on(other.devices["tablet"]), 0); code != proto.ErrStatements {
		t.Errorf("a device from it gets %q", code)
	}
	w.works(mac.on(mac.me.devices["phone"]))
}

// A device that had chats of its own brings them along, all at once.
func TestASetBecomesPartOfAnother(t *testing.T) {
	w := setWorld(t)
	mac, laptop := w.start(), w.start()
	phone := w.with(mac, "phone")
	one, two := mac.me, laptop.me
	// The laptop was not always alone.
	old := w.with(laptop, "old")
	forgotten := w.invite(old, "all")
	two.remove("old")
	w.mustTell(two) // and nobody has said which links were its own
	open := w.stream(laptop)
	next(t, open)

	if _, code := w.log(laptop.on(one.devices["mac"]), 0); code != proto.ErrStatements {
		t.Errorf("the mac is in the laptop's chats already: %q", code)
	}
	// Someone else says so. Their word is not signed with the laptop's key.
	fake := two.copy()
	fake.key = newPerson(t, "x").key
	s, _ := two.next([]proto.Device{})
	s.Key, s.Into = "", one.set
	if signed, err := proto.SignStatement(fake.key, s); err == nil {
		if code := w.bring(two.set, proto.PutStatements{Statements: []proto.SignedStatement{signed}}); code != proto.ErrConflict {
			t.Errorf("someone else's word answers %q", code)
		}
	}

	one.devices["laptop"] = two.devices["mac"]
	one.add("laptop")
	two.joins(one)
	early := w.invite(laptop, "all")
	// The last statement may come before the other set's news.
	w.mustTell(two, two.shows("mac"))
	if _, code := w.log(laptop, 0); code != proto.ErrStatements {
		t.Errorf("in between, the laptop gets %q", code)
	}
	w.mustTell(one)
	for _, p := range []*who{mac, phone, laptop, laptop.on(one.devices["mac"]), laptop.on(one.devices["phone"]), mac.on(one.devices["laptop"])} {
		w.works(p)
	}
	w.refusedEverywhere(old, proto.ErrDeviceRemoved)
	// That set is over. Its last key was used, and no statement follows.
	again := two.copy()
	again.key = newPerson(t, "x").key
	if s, key := again.next([]proto.Device{newDevice().Device}); true {
		again.sign(s, key)
		if code := w.tell(again); code != proto.ErrConflict {
			t.Errorf("a set that is over goes on: %q", code)
		}
	}

	if code, _ := w.join(early, w.newSeat(laptop.chat, laptop.key)); code != "" {
		t.Errorf("a link by a device that came along answers %q", code)
	}
	w.mustTell(one, one.shows("mac"), two.showsFor(one.devices["mac"], here))
	if code, _ := w.join(forgotten, w.newSeat(laptop.chat, laptop.key)); code != proto.ErrLinkRevoked {
		t.Errorf("a link from before, by a device that was out, answers %q", code)
	}

	// From here the one list decides, for the laptop's own old chats too.
	stream, link := w.stream(laptop), w.invite(laptop, "all")
	next(t, stream)
	one.remove("laptop")
	w.mustTell(one, one.shows("mac"), two.showsFor(one.devices["mac"], here))
	if !ended(stream) {
		t.Error("the laptop's stream goes on")
	}
	w.refusedEverywhere(laptop, proto.ErrDeviceRemoved)
	w.refusedEverywhere(mac.on(one.devices["laptop"]), proto.ErrDeviceRemoved)
	if code, _ := w.join(link, w.newSeat(laptop.chat, laptop.key)); code != proto.ErrLinkRevoked {
		t.Errorf("a link it made in its old chat answers %q", code)
	}
	w.works(laptop.on(one.devices["phone"]))
}

// A stream may have been opened just before its device's set became part of
// another, so that nothing looked at it then. The other's list decides for it.
func TestAStreamFromBeforeASetMovedEnds(t *testing.T) {
	w := setWorld(t)
	mac, laptop := w.start(), w.start()
	one, two := mac.me, laptop.me
	one.devices["laptop"] = two.devices["mac"]
	one.add("laptop")
	w.mustTell(one)
	open, stays := w.stream(laptop), w.stream(mac)
	next(t, open)
	next(t, stays)
	two.joins(one)
	if _, _, _, err := w.s.Store.PutStatements(two.set, proto.PutStatements{Statements: two.said}, true, w.s.now()); err != nil {
		t.Fatal(err)
	}
	one.remove("laptop")
	w.mustTell(one)
	if !ended(open) {
		t.Error("the laptop's stream goes on")
	}
	w.post(mac, "hi")
	if ev := next(t, stays); len(ev.Chats) != 1 || ev.Chats[0].Gone != "" {
		t.Errorf("the mac's stream says %+v", ev)
	}
}

// Two sets that each name the other belong to nobody, and nothing hangs.
func TestSetsThatNameEachOther(t *testing.T) {
	w := setWorld(t)
	a, b := w.start(), w.start()
	a.me.joins(b.me)
	b.me.joins(a.me)
	w.mustTell(a.me)
	w.mustTell(b.me)
	w.refusedEverywhere(a, proto.ErrDeviceRemoved)
}

// A seat from before sets is tied to one once, by the word of the seat itself.
func TestTyingASeat(t *testing.T) {
	w := newWorld(t)
	robin := w.start()
	sam := w.mustJoin(robin, "all")
	open, link := w.stream(robin), w.invite(robin, "all")
	me, thief := newPerson(t, "mac"), newPerson(t, "x")
	w.mustTell(me)
	w.mustTell(thief)
	tie := func(p *person, name string, seat *who, signer []byte) (int, string) {
		x, _ := proto.ReadShown(p.shows(name))
		sig, _ := proto.SignTie(signer, x, seat.chat, seat.id)
		status, code, _ := w.do("PUT", "/v1/chats/"+seat.chat+"/seats/"+seat.id+"/set", p.shows(name), proto.Tie{Sig: sig}, nil)
		return status, code
	}
	if status, _ := tie(thief, "x", robin, sam.private); status == 200 {
		t.Fatal("another member ties the seat to their own set")
	}
	for range 2 {
		if _, code := tie(me, "mac", robin, robin.private); code != "" {
			t.Fatalf("tying answers %q", code)
		}
	}
	if status, code := tie(thief, "x", robin, robin.private); status == 200 || code != proto.ErrConflict {
		t.Errorf("a tied seat moves to another set: %q", code)
	}
	for gone := ""; gone != proto.ErrReplaced; { // a stream that showed the credential is over
		for _, c := range next(t, open).Chats {
			gone = c.Gone
		}
	}
	me.add("phone")
	me.add("laptop")
	me.remove("laptop")
	w.mustTell(me)
	if _, code := tie(me, "laptop", sam, sam.private); code != proto.ErrDeviceRemoved {
		t.Errorf("a removed device ties a seat: %q", code)
	}
	now := *robin
	now.me = me
	now.cred = me.shows("mac") + "." + robin.id
	w.works(&now)
	// A stream that shows the set is not disturbed by the same tie again.
	fine := w.stream(&now)
	next(t, fine)
	tie(me, "mac", robin, robin.private)
	w.post(sam, "hi")
	if ev := next(t, fine); len(ev.Chats) != 1 || ev.Chats[0].Gone != "" {
		t.Errorf("after the same tie again a stream says %+v", ev)
	}
	// The app from before sets takes 503 for a server that is away.
	if status, code, _ := w.do("GET", "/v1/chats/"+robin.chat+"/log", robin.cred, nil, nil); status != 503 || code != proto.ErrReplaced {
		t.Errorf("the old credential answers %d %q", status, code)
	}
	w.refusedEverywhere(robin, proto.ErrReplaced)
	w.works(sam)
	// What the seat did before counts as done by the device that tied it.
	x, _ := proto.ReadShown(me.shows("phone"))
	phone := now.on(me.devices["phone"])
	var st proto.StateResponse
	w.do("GET", "/v1/chats/"+robin.chat+"/state", phone.cred, nil, &st)
	for _, s := range st.Seats {
		if s.ID == sam.id && s.Through != x.Mark(me.devices["mac"].ID, robin.chat) {
			t.Error("nobody can tell which device let sam in")
		}
	}
	me.remove("mac")
	w.mustTell(me, me.shows("phone"))
	if code, _ := w.join(link, w.newSeat(robin.chat, robin.key)); code != proto.ErrLinkRevoked {
		t.Errorf("a link from before the tie, by a device that is out, answers %q", code)
	}
	if w.end(phone, robin.id) != "" {
		t.Fatal("leaving")
	}
	if _, code := tie(me, "phone", robin, robin.private); code != proto.ErrLeft {
		t.Errorf("a seat that left answers %q", code)
	}
}

// What a device shows one server is worth nothing at another, even when the
// false server passes on everything it was told.
func TestAFalseServerLearnsNothingUseful(t *testing.T) {
	w := setWorld(t)
	mac := w.start()
	shown := mac.me.showsFor(mac.me.devices["mac"], "https://false.example.org")
	p := *mac
	p.cred = shown + "." + mac.id
	w.refusedEverywhere(&p, proto.ErrNotFound)
	// It can't put its own secret beside the mac's signature either.
	x, _ := proto.ReadShown(mac.me.shows("mac"))
	y, _ := proto.ReadShown(shown)
	p.cred = strings.Replace(p.cred, y.Secret, x.Secret, 1)
	w.refusedEverywhere(&p, proto.ErrNotFound)
	// The same server under another spelling is the same.
	for _, same := range []string{"https://Chat.Example.org", here + "/", here + ":443"} {
		p.cred = mac.me.showsFor(mac.me.devices["mac"], same) + "." + mac.id
		w.works(&p)
	}
}

// The same request again starts nothing new, and lets nobody else in.
func TestAChatIsStartedOnce(t *testing.T) {
	w := setWorld(t)
	robin := w.start()
	old := w.newSeat(cryptokit.ID(), cryptokit.Random(32))
	old.me, old.cred = nil, cryptokit.Token()
	create := func(p *who) string {
		_, code, _ := w.do("POST", "/v1/chats", p.shown(), proto.CreateChat{Chat: p.chat, Seat: p.id, CredentialHash: p.hash(), Card: p.seal(proto.ForCard, "", "x")}, nil)
		return code
	}
	for _, p := range []*who{old, old, robin} {
		if code := create(p); code != "" {
			t.Errorf("its starter gets %q", code)
		}
	}
	for _, chat := range []*who{robin, old} {
		other := w.newSeat(chat.chat, chat.key)
		posing := *chat // knows the seat's key, and has another set
		posing.me, posing.cred = other.me, other.me.shows("mac")+"."+chat.id
		before := *chat // or no set
		before.me, before.cred = nil, cryptokit.Token()
		for _, p := range []*who{other, &posing, &before} {
			if code := create(p); code != proto.ErrConflict {
				t.Errorf("someone else starting it gets %q", code)
			}
		}
		w.works(chat)
	}
}

// A copy of the database doesn't say whose a seat is, or which device made a
// link, and what it holds opens nothing.
func TestTheDatabaseDoesNotLinkChats(t *testing.T) {
	w := setWorld(t)
	robin := w.start()
	w.mustJoin(robin, "all")
	var snap bytes.Buffer
	if err := Snapshot(w.dir(), &snap); err != nil {
		t.Fatal(err)
	}
	x, _ := proto.ReadShown(robin.me.shows("mac"))
	for name, secret := range map[string]string{"what the devices show": x.Secret, "the shared secret": string(robin.me.shared), "a signature": strings.Split(robin.cred, ".")[3]} {
		if bytes.Contains(snap.Bytes(), []byte(secret)) {
			t.Errorf("the database holds %s", name)
		}
	}
	// Everything in it that is not a statement, against everything that is.
	db := w.s.Store.(*DB).db
	for _, q := range []string{`SELECT COUNT(*) FROM seats s, sets x WHERE instr(s.owner||s.cred_hash||s.through||s.chat||s.id, x.id)>0`, `SELECT COUNT(*) FROM seats s, devices x WHERE instr(s.owner||s.cred_hash||s.through||s.id, x.id)>0`, `SELECT COUNT(*) FROM links l, devices x WHERE instr(l.device||l.made_by, x.id)>0`} {
		var n int
		if err := db.QueryRow(q).Scan(&n); err != nil || n != 0 {
			t.Errorf("%s: %d %v", q, n, err)
		}
	}
}

// Two devices write the card and marker they share. The second is told.
func TestCardsGoOnTopOfTheLatest(t *testing.T) {
	w := setWorld(t)
	mac := w.start()
	phone := w.with(mac, "phone")
	put := func(p *who, on *int64) (ver int64, code string) {
		card := p.seal(proto.ForCard, "", "x")
		var res proto.PutSeatResponse
		_, code, _ = w.do("PUT", "/v1/chats/"+p.chat+"/seat", p.cred, proto.PutSeat{Card: &card, On: on}, &res)
		return res.Ver, code
	}
	var st proto.StateResponse
	w.do("GET", "/v1/chats/"+mac.chat+"/state", mac.cred, nil, &st)
	ver, code := put(mac, &st.Ver)
	if code != "" || ver != st.Ver+1 {
		t.Fatalf("the first write: %d %q", ver, code)
	}
	if _, code := put(phone, &st.Ver); code != proto.ErrStale {
		t.Errorf("a write on top of an older one answers %q", code)
	}
	if v, code := put(phone, &ver); code != "" || v != ver+1 {
		t.Errorf("a refused write counted: %d %q", v, code)
	}
	if _, code := put(mac, nil); code != "" { // an app from before
		t.Errorf("a write that says nothing about it answers %q", code)
	}
}

// A flood of new sets from one address holds up no removal.
func TestNewSetsAreCounted(t *testing.T) {
	w := setWorld(t)
	mac := w.start()
	laptop := w.with(mac, "laptop")
	code := ""
	for i := 0; i < NewSetsPerHour+1 && code == ""; i++ {
		code = w.tell(newPerson(t, "x"))
	}
	if code != proto.ErrLimited {
		t.Errorf("a flood answers %q", code)
	}
	mac.me.remove("laptop")
	w.mustTell(mac.me)
	w.refusedEverywhere(laptop, proto.ErrDeviceRemoved)
	// Nor does it keep a person out of chats whose set became part of theirs.
	other := newPerson(t, "tablet")
	mac.me.joins(other)
	w.mustTell(mac.me)
	w.mustTell(other)
	w.works(mac.on(other.devices["tablet"]))
}

// Whatever limit a set has reached, a device can be taken off its list.
func TestARemovalAlwaysFits(t *testing.T) {
	full := func(p *person, change func([]proto.Device)) (list []proto.Device) {
		list = append(list, p.last.Devices...)
		for len(list) < proto.SetDevices {
			list = append(list, newDevice().Device)
		}
		change(list)
		return
	}
	for name, change := range map[string]func([]proto.Device){
		"bytes": func(list []proto.Device) {
			for i := range list {
				list[i].Name, list[i].Docs = make([]byte, proto.DeviceName), make([]byte, proto.DeviceDocs)
			}
		},
		"devices": func(list []proto.Device) {
			for i := range list[2:] {
				list[i+2] = newDevice().Device
			}
		},
	} {
		t.Run(name, func(t *testing.T) {
			w := setWorld(t)
			mac := w.start()
			laptop, me := w.with(mac, "laptop"), mac.me
			code, kept := "", me
			for i := 0; i < 200 && code == ""; i++ {
				if i%20 == 19 { // tell it now and then, so that one request is not too large
					w.mustTell(me)
				}
				kept = me.copy()
				me.say(full(me, change)...)
				code = w.bring(me.set, proto.PutStatements{Statements: me.said[len(me.said)-1:]})
			}
			if code != proto.ErrTooLarge {
				t.Fatalf("a set without end answers %q", code)
			}
			kept.remove("laptop")
			if code := w.bring(me.set, proto.PutStatements{Statements: kept.said[len(kept.said)-1:]}); code != "" {
				t.Fatalf("a removal answers %q", code)
			}
			w.refusedEverywhere(laptop, proto.ErrDeviceRemoved)
			w.works(mac)
		})
	}
}

// Nobody waits long behind a stranger who brings a set without end.
func TestAHistoryComesInParts(t *testing.T) {
	w := setWorld(t)
	p := newPerson(t, "mac")
	for len(p.said) <= StatementsPerRequest {
		p.say(p.last.Devices...)
	}
	if code := w.tell(p); code != proto.ErrTooLarge {
		t.Fatalf("too many statements at once answer %q", code)
	}
	for _, part := range [][]proto.SignedStatement{p.said[:StatementsPerRequest], p.said[StatementsPerRequest:]} {
		if code := w.bring(p.set, proto.PutStatements{Statements: part}); code != "" {
			t.Fatalf("a part answers %q", code)
		}
	}
	var res proto.PutStatementsResponse
	if w.do("POST", "/v1/sets/"+p.set+"/statements", "", proto.PutStatements{}, &res); res.N != int64(len(p.said)) {
		t.Errorf("the server followed it up to %d", res.N)
	}
}

// A database from before sets opens, and its seats go on as they were.
func TestAnOlderServerGainsSets(t *testing.T) {
	w := newWorld(t)
	robin := w.start()
	sam := w.mustJoin(robin, "all")
	dir := w.dir()
	db := w.s.Store.(*DB).db
	for _, q := range []string{`DROP TABLE sets`, `DROP TABLE statements`, `DROP TABLE devices`, `DELETE FROM meta WHERE key='word'`, `ALTER TABLE seats DROP COLUMN owner`, `ALTER TABLE seats DROP COLUMN ver`, `ALTER TABLE seats DROP COLUMN through`, `ALTER TABLE links DROP COLUMN device`} {
		if _, err := db.Exec(q); err != nil {
			t.Fatal(err)
		}
	}
	db.Close()
	if r := Check(filepath.Join(dir, "server.db")); !r.OK {
		t.Errorf("an older snapshot fails its check: %s", r.Problem)
	}
	again, err := Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { again.Close() })
	w.s.Store, w.s.Blobs = again, again.Blobs()
	w.works(robin)
	w.works(sam)
	if _, err := os.Stat(filepath.Join(dir, "server.db")); err != nil {
		t.Fatal(err)
	}
}

// The answers of the two versions before differ from this one in nothing a
// seat with a credential sees.
func TestSeatsWithCredentialsSeeNothingNew(t *testing.T) {
	w := newWorld(t)
	robin := w.start()
	w.mustJoin(robin, "all")
	var got map[string]any
	w.do("GET", "/v1/chats/"+robin.chat+"/state", robin.cred, nil, &got)
	for _, list := range []string{"seats", "links"} {
		for _, x := range got[list].([]any) {
			for _, field := range []string{"through", "device", "owner"} {
				if _, there := x.(map[string]any)[field]; there {
					t.Errorf("%s have %s", list, field)
				}
			}
		}
	}
	if !reflect.DeepEqual(got["seat"], robin.id) {
		t.Error("the state is someone else's")
	}
}
