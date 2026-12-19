package server

// What someone with a username relies on. As in sets_test.go, the devices do
// whatever they like, and everyone is invented.

import (
	"bufio"
	"bytes"
	"crypto/ed25519"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/meet/proto"
)

// password is what the app makes of one. How is proto's business.
type password struct {
	proof string
	key   []byte
}

func newPassword() password { return password{cryptokit.Token(), cryptokit.Random(32)} }

// account is a person with a username.
type account struct {
	*person
	name string
	pass password
	docs []proto.DocsKey
	kept *proto.UserKept
	had  string
}

func (a *account) copy() *account { b := *a; b.person = a.person.copy(); return &b }

// changes writes a statement and what goes with it, and is the same person from
// there on.
func (a *account) changes(devices []proto.Device, pass password) proto.ChangeUser {
	a.t.Helper()
	by, shown := a.key, a.anyOf(append(append([]proto.Device{}, a.last.Devices...), devices...))
	a.say(devices...)
	a.pass = pass
	if len(a.docs) == 0 {
		a.docs = []proto.DocsKey{{K: 1, Key: cryptokit.Random(32)}}
	}
	n := int64(len(a.said))
	note := proto.UserNote{Set: a.set, N: n, Key: ed25519.PrivateKey(a.key).Seed(), Sets: []proto.UserSet{{Set: a.set, Shared: a.shared}}, Docs: a.docs}
	notes, err := note.Seal(pass.key)
	if err != nil {
		a.t.Fatal(err)
	}
	r, err := proto.SignUserChange(by, a.said[n-1], proto.UserChange{Username: a.name, Proof: pass.proof, Notes: notes})
	if err != nil {
		a.t.Fatal(err)
	}
	r.Shows = []string{shown}
	return r
}

// anyOf shows one of some devices, preferably one that stays.
func (a *account) anyOf(devices []proto.Device) string {
	for _, d := range slices.Backward(devices) {
		for name, mine := range a.devices {
			if mine.ID == d.ID {
				return a.shows(name)
			}
		}
	}
	a.t.Fatal("this person has none of the devices")
	return ""
}

func (a *account) with(name string) []proto.Device {
	a.devices[name] = newDevice()
	return append(append([]proto.Device{}, a.last.Devices...), a.devices[name].Device)
}

func (a *account) without(name string) (rest []proto.Device) {
	for _, d := range a.last.Devices {
		if d.ID != a.devices[name].ID {
			rest = append(rest, d)
		}
	}
	return
}

func (w *world) change(r proto.ChangeUser) (proto.ChangeUserResponse, string) {
	w.t.Helper()
	var res proto.ChangeUserResponse
	_, code, _ := w.do("POST", "/v1/users/change", "", r, &res)
	return res, code
}

func (w *world) mustChange(a *account, r proto.ChangeUser) {
	w.t.Helper()
	res, code := w.change(r)
	if code != "" || res.N != int64(len(a.said)) || res.Had == "" || res.Kept == nil || res.Kept.N != res.N {
		w.t.Fatalf("the change answers %q %+v", code, res)
	}
	a.kept, a.had = res.Kept, res.Had
}

// choose gives a person their first username.
func (w *world) choose(p *person, name string) *account {
	w.t.Helper()
	a := &account{person: p, name: name}
	w.mustChange(a, a.changes(p.last.Devices, newPassword()))
	return a
}

// signsIn opens the note with a password and returns a person who knows only
// what was in it.
func (w *world) signsIn(name string, pass password) (*account, string) {
	w.t.Helper()
	var res proto.OpenUserResponse
	if _, code, _ := w.do("POST", "/v1/users/open", "", proto.OpenUser{Username: name, Proof: pass.proof}, &res); code != "" {
		return nil, code
	}
	var h proto.SetHead
	var last proto.Statement
	var err error
	for _, s := range res.Statements {
		if last, h, err = h.Follow(res.Set, s); err != nil {
			w.t.Fatalf("the statements that came don't follow: %v", err)
		}
	}
	note, err := proto.OpenUserNote(pass.key, h, res.Note)
	if err != nil {
		w.t.Fatalf("the note doesn't open: %v", err)
	}
	key, _ := cryptokit.SigningKeyFrom(note.Key)
	return &account{person: &person{t: w.t, set: res.Set, shared: note.Sets[0].Shared, key: key, last: last, said: res.Statements, devices: map[string]device{}}, name: name, pass: pass, docs: note.Docs, kept: res.Kept, had: res.Had}, ""
}

func (a *account) document(d device, text string) proto.Sealed {
	k := a.docs[len(a.docs)-1]
	s, _ := proto.Seal(k.Key, k.K, d.private, proto.ForDocument, a.set, d.ID, "", []byte(text))
	return s
}

func (w *world) writes(a *account, name, text string) (int64, string) {
	var res proto.PutDocumentResponse
	_, code, _ := w.do("PUT", "/v1/sets/"+a.set+"/document", a.shows(name), proto.PutDocument{Body: a.document(a.devices[name], text)}, &res)
	return res.Ver, code
}

// reads returns what each document says, by device.
func (w *world) reads(a *account, name string) (map[string]string, string) {
	w.t.Helper()
	var res proto.DocumentsResponse
	if _, code, _ := w.do("GET", "/v1/sets/"+a.set+"/documents", a.shows(name), nil, &res); code != "" {
		return nil, code
	}
	out := map[string]string{}
	for _, d := range res.Documents {
		text, err := proto.Open(a.docs[d.Body.K-1].Key, d.Body, proto.ForDocument, a.set, d.Device, "")
		if err != nil {
			w.t.Errorf("a document doesn't open: %v", err)
		}
		out[d.Device] = string(text)
	}
	return out, ""
}

func (w *world) follow(set string, p *who) <-chan proto.StreamEvent {
	w.t.Helper()
	req := proto.StreamRequest{Set: set}
	if p != nil {
		req.Chats = []proto.StreamChat{{Chat: p.chat, Credential: p.cred}}
	}
	b, _ := json.Marshal(req)
	res, err := http.Post(w.url+"/v1/stream", "application/json", bytes.NewReader(b))
	if err != nil {
		w.t.Fatal(err)
	}
	w.t.Cleanup(func() { res.Body.Close() })
	ch := make(chan proto.StreamEvent, 64)
	go func() {
		defer close(ch)
		for sc := bufio.NewScanner(res.Body); sc.Scan(); {
			var ev proto.StreamEvent
			if len(sc.Bytes()) > 0 && json.Unmarshal(sc.Bytes(), &ev) == nil {
				ch <- ev
			}
		}
	}()
	return ch
}

// Someone chooses a username on one device and signs in on another, which then
// has the same seats and the same documents.
func TestSigningInOnAnotherDevice(t *testing.T) {
	w := setWorld(t)
	seat := w.start()
	mac := w.choose(seat.me, "robin")
	if _, code := w.writes(mac, "mac", "the chats"); code != "" {
		t.Fatal(code)
	}
	phone, code := w.signsIn("robin", mac.pass)
	if code != "" {
		t.Fatal(code)
	}
	w.mustChange(phone, phone.changes(phone.with("phone"), phone.pass))
	if got, code := w.reads(phone, "phone"); code != "" || got[mac.devices["mac"].ID] != "the chats" {
		t.Errorf("the phone reads %v %s", got, code)
	}
	there := *seat
	there.cred = phone.shows("phone") + "." + seat.id
	w.works(&there)
	w.works(seat)
	// The other device hears of it, and has what to keep for the server.
	var res proto.StatementsResponse
	w.do("GET", "/v1/sets/"+mac.set+"/statements?after=2", mac.shows("mac"), nil, &res)
	if len(res.Statements) != 1 || res.Kept == nil || res.Kept.N != 3 || !bytes.Equal(res.Kept.Box, phone.kept.Box) || res.Had != phone.had {
		t.Errorf("the mac is told %+v", res)
	}
	if code := w.tell(phone.person); code != "" {
		t.Error("the statements are different ones")
	}
}

// Nobody who isn't let in can tell whether a username exists.
func TestAWrongPasswordLooksLikeNoUsername(t *testing.T) {
	w := setWorld(t)
	robin := w.choose(w.start().me, "robin")
	ask := func(name string, proof string) string {
		res, err := http.Post(w.url+"/v1/users/open", "application/json", strings.NewReader(fmt.Sprintf(`{"username":%q,"proof":%q}`, name, proof)))
		if err != nil {
			t.Fatal(err)
		}
		defer res.Body.Close()
		var b bytes.Buffer
		b.ReadFrom(res.Body)
		res.Header.Del("Date")
		return fmt.Sprint(res.StatusCode, res.Header, b.String())
	}
	if a, b := ask("robin", cryptokit.Token()), ask("nobody-here", cryptokit.Token()); a != b || !strings.Contains(a, proto.ErrNoMatch) {
		t.Errorf("they differ:\n%s\n%s", a, b)
	}
	if a := ask("Robin", robin.pass.proof); !strings.HasPrefix(a, "200") {
		t.Errorf("capitals make another name: %s", a)
	}
	if a := ask("robin", "x"); !strings.HasPrefix(a, "400") {
		t.Error(a)
	}
}

// A device that is signed in can do what its person can in the chats. The list,
// the password and the note take the password.
func TestADeviceWithoutThePasswordChangesNothing(t *testing.T) {
	w := setWorld(t)
	p := w.start().me
	first := p.key // signed the statement that came with the username
	robin := w.choose(p, "robin")
	old := robin.key
	before := robin.copy()
	w.mustChange(robin, robin.changes(robin.with("laptop"), robin.pass))
	other := w.choose(w.start().me, "other")
	laptop := robin.devices["laptop"]
	rogue := newDevice()

	// What it can write down, with every key it could have.
	next, _ := robin.next([]proto.Device{laptop.Device, rogue.Device})
	signWith := func(private []byte, s proto.Statement) proto.SignedStatement {
		b, _ := json.Marshal(s)
		sig, _ := cryptokit.Sign(private, append([]byte("hilltop/m1/statement\n"), b...))
		return proto.SignedStatement{B: b, S: sig}
	}
	mine := newPassword()
	junk := proto.UserChange{Username: "robin", Proof: mine.proof, Notes: []proto.SealedUserNote{{Way: proto.ByPassword, Note: []byte("mine now")}}}
	signChange := func(private []byte, s proto.SignedStatement, c proto.UserChange) proto.ChangeUser {
		c.Statement = cryptokit.Hash(string(s.B))
		b, _ := json.Marshal(c)
		sig, _ := cryptokit.Sign(private, append([]byte("hilltop/m1/change\n"), b...))
		return proto.ChangeUser{Statement: s, Change: b, Sig: sig, Shows: []string{robin.shows("laptop")}}
	}
	newest := robin.said[len(robin.said)-1]
	byDevice, byOld, byFirst := next, next, next
	byDevice.By, byOld.By, byFirst.By = laptop.ID, hex.EncodeToString(ed25519.PrivateKey(old).Public().(ed25519.PublicKey)), hex.EncodeToString(ed25519.PrivateKey(first).Public().(ed25519.PublicKey))
	theirs := signWith(robin.key, next)                                   // Robin signed it, and the laptop got hold of it first
	another := before.copy().changes([]proto.Device{laptop.Device}, mine) // what could have been the third statement
	mixed := before.copy().changes(before.last.Devices, mine)
	mixed.Statement = newest
	unsigned := signChange(old, newest, junk)
	unsigned.Sig = nil
	remove := signChange(old, newest, proto.UserChange{Username: "robin", Remove: true})
	for what, r := range map[string]proto.ChangeUser{
		"its own key":                                 signChange(laptop.private, signWith(laptop.private, byDevice), junk),
		"its own key, under the right name":           signChange(laptop.private, signWith(laptop.private, next), junk),
		"a key that has signed already":               signChange(old, signWith(old, byOld), junk),
		"the very first key":                          signChange(first, signWith(first, byFirst), junk),
		"another note for the newest statement":       signChange(old, newest, junk), // it knew the password before
		"the same without a signature":                unsigned,
		"its own note beside Robin's next statement":  signChange(laptop.private, theirs, junk),
		"another statement with the same number":      another,
		"a change for another statement":              mixed,
		"the end of the username, for an old one":     remove,
		"an older statement and its change, altered":  signChange(first, robin.said[1], junk),
		"someone else's key, for this set's username": func() proto.ChangeUser { o := other.copy(); o.name = "robin"; return o.changes(o.last.Devices, mine) }(),
	} {
		if _, code := w.change(r); code == "" {
			t.Errorf("%s: it works", what)
		}
	}
	for what, r := range map[string]proto.PutStatements{
		"a statement by its own key": {Statements: []proto.SignedStatement{signWith(laptop.private, next)}},
		"someone else's note":        {Kept: &proto.UserKept{Username: "robin", N: 3, Box: other.kept.Box}},
		"an older note":              {Kept: before.kept},
		"its number changed":         {Kept: &proto.UserKept{Username: "robin", N: 3, Box: before.kept.Box}},
	} {
		w.bring(robin.set, r)
		if got, code := w.signsIn("robin", robin.pass); code != "" || len(got.said) != 3 || len(got.last.Devices) != 2 {
			t.Errorf("after %s: %q", what, code)
		}
	}
	if _, code := w.signsIn("robin", mine); code != proto.ErrNoMatch {
		t.Error("it chose a password")
	}
	if got, code := w.signsIn("other", other.pass); code != "" || got.set != other.set {
		t.Errorf("the other one's username: %s", code)
	}
	// Whoever has the password still can.
	w.mustChange(robin, robin.changes(robin.without("laptop"), newPassword()))
}

// Removing a device: its documents, streams, links and seats end with the
// request, along with the old password.
func TestARemovedDeviceIsOutOfEverything(t *testing.T) {
	w := setWorld(t)
	seat := w.start()
	robin := w.choose(seat.me, "robin")
	old := robin.pass
	w.mustChange(robin, robin.changes(robin.with("laptop"), old))
	laptop := seat.on(robin.devices["laptop"])
	shown := robin.shows("laptop")
	for _, name := range []string{"mac", "laptop"} {
		if _, code := w.writes(robin, name, name); code != "" {
			t.Fatal(code)
		}
	}
	link := w.invite(laptop, "all")
	open, alone := w.follow(shown, laptop), w.follow(shown, nil)
	if ev := next(t, open); ev.Set == nil || ev.Set.N != 3 || ev.Set.Docs != 2 || ev.Set.Gone != "" {
		t.Fatalf("the stream begins with %+v", ev.Set)
	}
	next(t, alone)

	r := robin.changes(robin.without("laptop"), newPassword())
	// Without what a device of the set shows, the link would stay open.
	for what, shows := range map[string][]string{"nothing": nil, "someone else's device": {w.start().me.shows("mac")}, "a device that was never on the list": {robin.showsFor(newDevice(), here)}} {
		bare := r
		bare.Shows = shows
		if _, code := w.change(bare); code != proto.ErrBadRequest {
			t.Errorf("a removal with %s answers %q", what, code)
		}
	}
	w.works(laptop)
	r.Shows = []string{robin.shows("mac")}
	w.mustChange(robin, r)
	if !ended(open) || !ended(alone) {
		t.Error("a stream of the removed device is open")
	}
	w.refusedEverywhere(laptop, proto.ErrDeviceRemoved)
	for _, x := range []struct {
		method, path string
		in           any
	}{
		{"GET", "/documents", nil},
		{"PUT", "/document", proto.PutDocument{Body: robin.document(robin.devices["laptop"], "back")}},
	} {
		if _, code, _ := w.do(x.method, "/v1/sets/"+robin.set+x.path, shown, x.in, nil); code != proto.ErrDeviceRemoved {
			t.Errorf("%s %s answers %q", x.method, x.path, code)
		}
	}
	again := w.follow(shown, nil)
	if ev := next(t, again); ev.Set == nil || ev.Set.Gone != proto.ErrDeviceRemoved || !ended(again) {
		t.Errorf("a new stream begins with %+v", ev.Set)
	}
	if code, _ := w.join(link, w.newSeat(seat.chat, seat.key)); code != proto.ErrLinkRevoked {
		t.Errorf("its link answers %q", code)
	}
	if _, code := w.signsIn("robin", old); code != proto.ErrNoMatch {
		t.Errorf("the old password answers %q", code)
	}
	if got, code := w.reads(robin, "mac"); code != "" || len(got) != 1 || got[robin.devices["mac"].ID] != "mac" {
		t.Errorf("the mac reads %v %s", got, code)
	}
	// It can read how it was removed, and gets nothing new to keep.
	var res proto.StatementsResponse
	w.do("GET", "/v1/sets/"+robin.set+"/statements", shown, nil, &res)
	if len(res.Statements) != 4 || res.Kept != nil || res.Had != "" {
		t.Errorf("the removed device is told %d %v %q", len(res.Statements), res.Kept, res.Had)
	}
	w.works(seat)
}

// Either all of a change happens or none of it, and sending it again is safe.
func TestAChangeIsWhole(t *testing.T) {
	w := setWorld(t)
	sam := w.choose(w.start().me, "sam")
	p := w.start().me
	at := func(set string) (n int) {
		w.s.Store.(*DB).db.QueryRow(`SELECT n FROM sets WHERE id=?`, set).Scan(&n)
		return
	}
	robin := &account{person: p.copy(), name: "sam"}
	if _, code := w.change(robin.changes(p.last.Devices, newPassword())); code != proto.ErrTaken || at(p.set) != 1 {
		t.Fatalf("someone else's username answers %q, and the list is at %d", code, at(p.set))
	}
	if _, code := w.signsIn("sam", sam.pass); code != "" {
		t.Error("Sam can't sign in")
	}
	robin = &account{person: p.copy(), name: "robin"}
	r := robin.changes(p.last.Devices, newPassword())
	// The same request from several processes, and once more after the answer was lost.
	var wg sync.WaitGroup
	for range 8 {
		wg.Go(func() {
			if res, code := w.change(r); code != "" || res.N != 2 || res.Kept == nil {
				t.Errorf("one of the same answers %q %+v", code, res)
			}
		})
	}
	wg.Wait()
	w.mustChange(robin, r)

	// Two devices change the list at once. One does, and the others start again
	// from there.
	var won atomic.Int64
	var winner atomic.Pointer[account]
	for i := range 6 {
		wg.Go(func() {
			a := robin.copy()
			change := a.changes(a.with(fmt.Sprint("device ", i)), newPassword())
			switch _, code := w.change(change); code {
			case "":
				won.Add(1)
				winner.Store(a)
			case proto.ErrStale:
			default:
				t.Errorf("the slower one answers %q", code)
			}
		})
	}
	wg.Wait()
	if won.Load() != 1 || at(p.set) != 3 {
		t.Fatalf("%d were first, and the list is at %d", won.Load(), at(p.set))
	}
	if _, code := w.signsIn("robin", winner.Load().pass); code != "" {
		t.Errorf("the first one's password answers %q", code)
	}
	// A repeat that comes late changes nothing.
	if _, code := w.change(r); code != proto.ErrStale || at(p.set) != 3 {
		t.Errorf("a late repeat answers %q", code)
	}
	// Another name for the same person, while the old one becomes free.
	a := winner.Load()
	a.name = "robin.b"
	w.mustChange(a, a.changes(a.last.Devices, a.pass))
	if _, code := w.signsIn("robin", a.pass); code != proto.ErrNoMatch {
		t.Errorf("the old name answers %q", code)
	}
	if _, code := w.signsIn("robin.b", a.pass); code != "" {
		t.Errorf("the new name answers %q", code)
	}
	w.choose(w.start().me, "robin")
	// A set nobody here knows has to come with its list first.
	stranger := &account{person: newPerson(t, "mac"), name: "pat"}
	if _, code := w.change(stranger.changes(stranger.last.Devices, newPassword())); code != proto.ErrStatements {
		t.Errorf("an unknown set answers %q", code)
	}
}

// openFrom tries a password from somewhere on the internet.
func (w *world) openFrom(address, shown, name, proof string) string {
	b, _ := json.Marshal(proto.OpenUser{Username: name, Proof: proof})
	req, _ := http.NewRequest("POST", w.url+"/v1/users/open", bytes.NewReader(b))
	req.Header.Set("X-Forwarded-For", address)
	if shown != "" {
		req.Header.Set("Authorization", "Bearer "+shown)
	}
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		w.t.Error(err)
		return "unreachable"
	}
	defer res.Body.Close()
	var pe proto.Error
	json.NewDecoder(res.Body).Decode(&pe)
	return pe.Code
}

func TestGuessingAPasswordIsSlow(t *testing.T) {
	w := setWorld(t)
	w.s.TrustProxy = true
	robin := w.choose(w.start().me, "robin")
	w.mustChange(robin, robin.changes(robin.with("laptop"), robin.pass))
	sam := w.choose(w.start().me, "sam")
	from := 0
	network := func() string { from++; return fmt.Sprintf("10.%d.%d.%d", from>>16, from>>8&255, from&255) }

	// Many networks, one person, all at once. Someone who doesn't exist looks the same.
	for _, name := range []string{"robin", "nobody-here"} {
		var tried atomic.Int64
		var wg sync.WaitGroup
		for range 2 * GuessesPerUsername {
			address := network()
			wg.Go(func() {
				switch code := w.openFrom(address, "", name, cryptokit.Token()); code {
				case proto.ErrNoMatch:
					tried.Add(1)
				case proto.ErrLimited:
				default:
					t.Errorf("a guess at %s answers %q", name, code)
				}
			})
		}
		wg.Wait()
		if tried.Load() != GuessesPerUsername {
			t.Errorf("%s: %d guesses were looked at", name, tried.Load())
		}
	}
	if code := w.openFrom(network(), "", "robin", robin.pass.proof); code != proto.ErrLimited {
		t.Errorf("a guess that is right answers %q", code)
	}
	// It stops nobody who is signed in from removing a device.
	if code := w.openFrom("10.0.0.1", robin.shows("mac"), "robin", robin.pass.proof); code != "" {
		t.Errorf("the mac is stopped by strangers: %q", code)
	}
	// Nor does it touch anyone else, and only what is wrong counts.
	here := network()
	for range 2 * GuessesPerUsername {
		if code := w.openFrom(here, "", "sam", sam.pass.proof); code != "" {
			t.Fatalf("Sam is stopped: %q", code)
		}
	}
	// Whoever has the laptop in their hands gets a count of its own.
	for i := range GuessesPerDevice + 5 {
		code := w.openFrom(network(), robin.shows("laptop"), "robin", cryptokit.Token())
		if want := map[bool]string{true: proto.ErrNoMatch, false: proto.ErrLimited}[i < GuessesPerDevice]; code != want {
			t.Fatalf("guess %d on the laptop answers %q", i, code)
		}
	}
	if code := w.openFrom(network(), robin.shows("mac"), "robin", robin.pass.proof); code != "" {
		t.Errorf("the laptop stops the mac: %q", code)
	}
	// Showing a device of one's own says nothing about someone else's username.
	for i := range GuessesPerUsername + 1 {
		code := w.openFrom(network(), robin.shows("mac"), "sam", cryptokit.Token())
		if i == GuessesPerUsername && code != proto.ErrLimited {
			t.Errorf("a device of Robin's goes on guessing at Sam: %q", code)
		}
	}
	if code := w.openFrom(network(), "", "sam", cryptokit.Token()); code != proto.ErrLimited {
		t.Errorf("guesses with a device of Robin's don't count at Sam: %q", code)
	}
	if code := w.openFrom(network(), robin.shows("mac"), "robin", robin.pass.proof); code != "" {
		t.Errorf("they count as the mac's own: %q", code)
	}
	// One network, many people.
	here = network()
	for i := range GuessesPerNetwork + 1 {
		code := w.openFrom(here, "", fmt.Sprintf("person-%d", i), cryptokit.Token())
		if want := map[bool]string{true: proto.ErrNoMatch, false: proto.ErrLimited}[i < GuessesPerNetwork]; code != want {
			t.Fatalf("guess %d from one network answers %q", i, code)
		}
	}
	w.mu.Lock()
	w.now = w.now.Add(time.Hour + time.Second)
	w.mu.Unlock()
	if code := w.openFrom(here, "", "robin", robin.pass.proof); code != "" {
		t.Errorf("an hour later it answers %q", code)
	}
}

// restoreWithSecret goes back to a snapshot on another machine, where the
// operator has put the secret back too.
func (w *world) restoreWithSecret(restore func(), secret []byte) {
	w.t.Helper()
	restore()
	dir := w.dir()
	w.s.Store.Close()
	if w.s.Store.Usernames() {
		w.t.Error("a snapshot brings the secret along")
	}
	if err := RestoreSecret(dir, strings.NewReader(hex.EncodeToString(secret))); err != nil {
		w.t.Fatal(err)
	}
	w.reopen(dir)
}

func (w *world) reopen(dir string) {
	w.t.Helper()
	db, err := Open(dir)
	if err != nil {
		w.t.Fatal(err)
	}
	w.t.Cleanup(func() { db.Close() })
	if w.s, err = New(db); err != nil {
		w.t.Fatal(err)
	}
	h := httptest.NewServer(w.s.Handler())
	w.t.Cleanup(h.Close)
	w.url = h.URL
}

// A restored server has an older list and an older password. The first device
// that stayed brings back both, with what the server itself had sealed.
func TestARestoredServerGetsTheUsernameBack(t *testing.T) {
	w := setWorld(t)
	secret, err := Secret(w.dir())
	if err != nil {
		t.Fatal(err)
	}
	seat := w.start()
	robin := w.choose(seat.me, "robin")
	old := robin.pass
	w.mustChange(robin, robin.changes(robin.with("laptop"), old))
	before := robin.copy()
	late := w.start() // has no username yet
	if _, code := w.writes(robin, "laptop", "written before"); code != "" {
		t.Fatal(code)
	}
	restore := w.snapshot(w.dir())
	written, _ := w.writes(robin, "mac", "the mac's")
	w.mustChange(robin, robin.changes(robin.without("laptop"), newPassword()))
	pat := w.choose(late.me, "pat")
	w.restoreWithSecret(restore, secret)

	laptop := seat.on(robin.devices["laptop"])
	w.works(laptop) // until then it is in again
	if _, code := w.signsIn("robin", old); code != "" {
		t.Fatalf("the restored server has another password: %s", code)
	}
	back := func(a *account, shows string, kept *proto.UserKept) string {
		return w.bring(a.set, proto.PutStatements{Statements: a.said, Shows: []string{shows}, Had: a.had, Kept: kept})
	}
	// Statements alone shut the laptop out, and end the old password with it.
	if code := back(robin, robin.shows("mac"), nil); code != "" {
		t.Fatal(code)
	}
	w.refusedEverywhere(laptop, proto.ErrDeviceRemoved)
	if _, code := w.signsIn("robin", old); code != proto.ErrNoMatch {
		t.Errorf("the old password answers %q", code)
	}
	if _, code := w.change(before.changes(before.last.Devices, old)); code != proto.ErrStale {
		t.Errorf("a change with the old key answers %q", code)
	}
	// Notes that aren't the right one are nothing.
	broken := *robin.kept
	broken.Box = append([]byte{}, broken.Box...)
	broken.Box[20] ^= 1
	renamed := *robin.kept
	renamed.Username = "robyn"
	for what, kept := range map[string]*proto.UserKept{"an older one": before.kept, "someone else's": pat.kept, "a broken one": &broken, "one with another name": &renamed} {
		if code := back(robin, robin.shows("mac"), kept); code != "" {
			t.Errorf("%s: %s", what, code)
		}
		for _, pass := range []password{old, robin.pass, pat.pass} {
			if _, code := w.signsIn("robin", pass); code != proto.ErrNoMatch {
				t.Errorf("after %s: %q", what, code)
			}
		}
	}
	for range 2 {
		if code := back(robin, robin.shows("mac"), robin.kept); code != "" {
			t.Fatal(code)
		}
	}
	if got, code := w.signsIn("robin", robin.pass); code != "" || len(got.last.Devices) != 1 {
		t.Fatalf("the new password answers %q", code)
	}
	if _, code := w.signsIn("robin", old); code != proto.ErrNoMatch {
		t.Errorf("the old password answers %q", code)
	}
	// A username from after the snapshot comes back as well.
	if code := back(pat, pat.shows("mac"), pat.kept); code != "" {
		t.Fatal(code)
	}
	if _, code := w.signsIn("pat", pat.pass); code != "" {
		t.Errorf("Pat's password answers %q", code)
	}
	// Whatever is written now counts as later than anything from before.
	for _, a := range []*account{robin, pat} {
		if ver, code := w.writes(a, "mac", "after"); code != "" || ver <= written+1000000 {
			t.Errorf("%s: a document is number %d, after %d before the restore %s", a.name, ver, written, code)
		}
	}
	if got, _ := w.reads(robin, "mac"); len(got) != 1 {
		t.Errorf("the removed device's document is there: %v", got)
	}
	w.mustChange(robin, robin.changes(robin.with("phone"), robin.pass))
}

// Someone gave a username up, someone else chose it, and then the server was
// restored to before that. Each has what they had.
func TestAGivenUpUsernameStaysGivenUpAfterARestore(t *testing.T) {
	w := setWorld(t)
	secret, _ := Secret(w.dir())
	first, late := w.choose(w.start().me, "robin"), w.start().me
	written, _ := w.writes(first, "mac", "the first one's")
	restore := w.snapshot(w.dir())
	end := first.ends("mac")
	res, code := w.change(end)
	if code != "" {
		t.Fatal(code)
	}
	second := w.choose(late, "robin")
	w.restoreWithSecret(restore, secret)
	bring := func(a *account, kept *proto.UserKept) {
		t.Helper()
		if code := w.bring(a.set, proto.PutStatements{Statements: a.said, Shows: []string{a.shows("mac")}, Kept: kept}); code != "" {
			t.Fatal(code)
		}
	}
	// The second one is first to return, and tries again later.
	bring(second, second.kept)
	bring(first, res.Kept)
	if _, code := w.reads(first, "mac"); code != proto.ErrNotFound {
		t.Errorf("the first one's documents answer %q", code)
	}
	if _, code := w.change(end); code != "" {
		t.Errorf("giving it up once more answers %q", code)
	}
	bring(second, second.kept)
	if got, code := w.signsIn("robin", second.pass); code != "" || got.set != second.set {
		t.Errorf("the second one's password answers %q", code)
	}
	if _, code := w.signsIn("robin", first.pass); code != proto.ErrNoMatch {
		t.Errorf("the first one's password answers %q", code)
	}
	// Another username of the first one's starts empty, and counts on from before.
	first.name = "robin-again"
	w.mustChange(first, first.changes(first.last.Devices, newPassword()))
	if got, _ := w.reads(first, "mac"); len(got) != 0 {
		t.Errorf("it has %v", got)
	}
	if ver, code := w.writes(first, "mac", "new"); code != "" || ver <= written {
		t.Errorf("its first document is number %d after %d %s", ver, written, code)
	}
}

// Two restores let one person write two different third statements. Whichever
// comes first stays, and only the note that went with it opens it.
func TestANoteFromAnotherHistory(t *testing.T) {
	w := setWorld(t)
	secret, _ := Secret(w.dir())
	one := w.choose(w.start().me, "robin")
	other := one.copy()
	restore, again := w.snapshot(w.dir()), w.snapshot(w.dir())
	w.mustChange(one, one.changes(one.with("tablet"), one.pass))
	w.restoreWithSecret(restore, secret)
	w.mustChange(other, other.changes(other.with("phone"), other.pass))
	w.restoreWithSecret(again, secret)
	if code := w.bring(other.set, proto.PutStatements{Statements: other.said, Kept: one.kept}); code != "" {
		t.Fatal(code)
	}
	if _, code := w.signsIn("robin", one.pass); code != proto.ErrNoMatch {
		t.Errorf("with the other history's note it answers %q", code)
	}
	w.bring(other.set, proto.PutStatements{Kept: other.kept})
	if got, code := w.signsIn("robin", other.pass); code != "" || got.last.Key != other.last.Key {
		t.Errorf("with its own it answers %q", code)
	}
}

// Someone took the username before its owner's devices came back. The list
// still comes back, and nobody gets into anybody else's.
func TestAUsernameTakenAfterARestore(t *testing.T) {
	w := setWorld(t)
	secret, _ := Secret(w.dir())
	seat := w.start()
	restore := w.snapshot(w.dir())
	robin := w.choose(seat.me, "robin")
	w.restoreWithSecret(restore, secret)
	other := w.choose(w.start().me, "robin")
	if code := w.bring(robin.set, proto.PutStatements{Statements: robin.said, Kept: robin.kept}); code != "" {
		t.Error(code)
	}
	if got, code := w.signsIn("robin", other.pass); code != "" || got.set != other.set {
		t.Errorf("%q", code)
	}
	if _, code := w.signsIn("robin", robin.pass); code != proto.ErrNoMatch {
		t.Errorf("%q", code)
	}
	w.works(seat)
	// The key still works on the device that has it, with another name.
	robin.name = "robin-2"
	w.mustChange(robin, robin.changes(robin.last.Devices, robin.pass))
}

// A stolen backup holds nothing that says whether a guess is right.
func TestTheDatabaseDoesNotHelpGuessing(t *testing.T) {
	w := setWorld(t)
	seat := w.start()
	a := &account{person: seat.me, name: "robin", docs: []proto.DocsKey{{K: 1, Key: cryptokit.Random(32)}}}
	mac := a.last.Devices[0]
	if err := mac.SealFor(a.set, a.docs[0], proto.DeviceInfo{Name: "Robin’s MacBook", Kind: "mac"}); err != nil {
		t.Fatal(err)
	}
	r := a.changes([]proto.Device{mac}, newPassword())
	w.mustChange(a, r)
	w.writes(a, "mac", "Tiny Kart is a chat")
	var c proto.UserChange
	json.Unmarshal(r.Change, &c)
	var snap bytes.Buffer
	if err := Snapshot(w.dir(), &snap); err != nil {
		t.Fatal(err)
	}
	secret, _ := Secret(w.dir())
	proof, _ := hex.DecodeString(a.pass.proof)
	for what, b := range map[string][]byte{
		"the proof": []byte(a.pass.proof), "the proof as bytes": proof, "its hash": []byte(cryptokit.Hash(a.pass.proof)),
		"the note": c.Notes[0].Note, "the note as text": []byte(base64.StdEncoding.EncodeToString(c.Notes[0].Note)), "the change's name": []byte(cryptokit.Hash(string(r.Change))),
		"the server's secret": secret, "the secret as text": []byte(hex.EncodeToString(secret)), "a device's name": []byte("MacBook"), "a document": []byte("Tiny Kart"),
	} {
		if bytes.Contains(snap.Bytes(), b) {
			t.Errorf("the database holds %s", what)
		}
	}
	if !bytes.Contains(snap.Bytes(), []byte("robin")) {
		t.Error("this would find nothing")
	}
}

// Without its secret the server runs, and chats go on. Only usernames wait.
func TestALostSecret(t *testing.T) {
	w := setWorld(t)
	seat := w.start()
	robin := w.choose(seat.me, "robin")
	w.mustChange(robin, robin.changes(robin.with("laptop"), robin.pass))
	dir := w.dir()
	path := filepath.Join(dir, secretFile)
	if st, err := os.Stat(path); err != nil || st.Mode().Perm() != 0600 {
		t.Fatalf("the secret is %v %v", st, err)
	}
	secret, _ := Secret(dir)
	w.s.Store.Close()
	if err := os.Rename(path, path+".away"); err != nil {
		t.Fatal(err)
	}
	health := func() (h proto.Health) { w.do("GET", "/v1/health", "", nil, &h); return }
	lost := func(why string) {
		t.Helper()
		w.reopen(dir)
		if h := health(); h.Users != 0 || h.Sets != 1 {
			t.Errorf("%s: %+v", why, h)
		}
		w.works(seat)
		if status, code, _ := w.do("POST", "/v1/users/open", "", proto.OpenUser{Username: "robin", Proof: robin.pass.proof}, nil); status != 503 || code != proto.ErrNoUsernames {
			t.Errorf("%s: signing in answers %d %q", why, status, code)
		}
		a := robin.copy()
		if _, code := w.change(a.changes(a.without("laptop"), a.pass)); code != proto.ErrNoUsernames {
			t.Errorf("%s: a change answers %q", why, code)
		}
		w.s.Store.Close()
	}
	lost("it is gone")
	if _, err := os.Stat(path); err == nil {
		t.Error("the server made another secret")
	}
	wrong := cryptokit.Token()
	if err := os.WriteFile(path, []byte(wrong), 0600); err != nil {
		t.Fatal(err)
	}
	lost("it is another one")
	if err := RestoreSecret(dir, strings.NewReader(wrong)); err == nil {
		t.Error("the wrong one that is there is said to be right")
	}
	if err := RestoreSecret(dir, strings.NewReader(hex.EncodeToString(secret))); err == nil {
		t.Error("one that is there was replaced")
	}
	os.Remove(path)
	if err := RestoreSecret(dir, strings.NewReader(cryptokit.Token())); err == nil {
		t.Error("another server's secret was taken")
	}
	if err := RestoreSecret(dir, strings.NewReader("nothing")); err == nil {
		t.Error("that is no secret")
	}
	for range 2 {
		if err := RestoreSecret(dir, strings.NewReader(hex.EncodeToString(secret)+"\n")); err != nil {
			t.Fatal(err)
		}
	}
	w.reopen(dir)
	if h := health(); h.Users != 1 {
		t.Errorf("%+v", h)
	}
	if _, code := w.signsIn("robin", robin.pass); code != "" {
		t.Errorf("with the secret back it answers %q", code)
	}
	if err := RestoreSecret(dir, strings.NewReader(cryptokit.Token())); err == nil {
		t.Error("another one is fine once this one is back")
	}
	if r := Check(filepath.Join(dir, "server.db")); !r.OK || r.Secret != secretMark(secret) {
		t.Errorf("%+v", r)
	}
}

func TestDocuments(t *testing.T) {
	w := setWorld(t)
	robin := w.choose(w.start().me, "robin")
	w.mustChange(robin, robin.changes(robin.with("laptop"), robin.pass))
	put := func(shown string, r proto.PutDocument) (int64, string) {
		var res proto.PutDocumentResponse
		_, code, _ := w.do("PUT", "/v1/sets/"+robin.set+"/document", shown, r, &res)
		return res.Ver, code
	}
	mac, laptop := robin.devices["mac"], robin.devices["laptop"]
	one, code := put(robin.shows("mac"), proto.PutDocument{Body: robin.document(mac, "one")})
	if code != "" || one != 1 {
		t.Fatal(one, code)
	}
	if two, _ := put(robin.shows("laptop"), proto.PutDocument{Body: robin.document(laptop, "two")}); two != 2 {
		t.Errorf("the second document is number %d", two)
	}
	none := int64(0)
	if _, code := put(robin.shows("mac"), proto.PutDocument{Body: robin.document(mac, "late"), On: &none}); code != proto.ErrStale {
		t.Errorf("a document based on an older one answers %q", code)
	}
	if three, code := put(robin.shows("mac"), proto.PutDocument{Body: robin.document(mac, "three"), On: &one}); three != 3 || code != "" {
		t.Error(three, code)
	}
	// Each device writes its own and no other, and nobody else writes or reads any.
	for what, r := range map[string]proto.PutDocument{"signed by the mac": {Body: robin.document(mac, "x")}, "a card": {Body: func() proto.Sealed {
		s, _ := proto.Seal(robin.docs[0].Key, 1, laptop.private, proto.ForCard, robin.set, laptop.ID, "", nil)
		return s
	}()}, "nothing": {}} {
		if _, code := put(robin.shows("laptop"), r); code != proto.ErrBadRequest {
			t.Errorf("%s, from the laptop: %q", what, code)
		}
	}
	big := robin.document(mac, strings.Repeat("x", DocumentBytes))
	if _, code := put(robin.shows("mac"), proto.PutDocument{Body: big}); code != proto.ErrTooLarge {
		t.Errorf("a huge one answers %q", code)
	}
	stranger, alone := w.start().me, robin.copy()
	fake := newDevice()
	for what, shown := range map[string]string{"a stranger": stranger.shows("mac"), "nobody": "", "a device that isn't on the list": alone.showsFor(fake, here)} {
		if _, code, _ := w.do("GET", "/v1/sets/"+robin.set+"/documents", shown, nil, nil); code == "" {
			t.Errorf("%s reads them", what)
		}
		if _, code := put(shown, proto.PutDocument{Body: robin.document(fake, "x")}); code == "" {
			t.Errorf("%s writes one", what)
		}
	}
	if _, code, _ := w.do("GET", "/v1/sets/"+stranger.set+"/documents", stranger.shows("mac"), nil, nil); code != proto.ErrNotFound {
		t.Errorf("a set without a username answers %q", code)
	}
	var res proto.DocumentsResponse
	w.do("GET", "/v1/sets/"+robin.set+"/documents?after=2", robin.shows("laptop"), nil, &res)
	if res.Count != 3 || len(res.Documents) != 1 || res.Documents[0].Ver != 3 || res.Documents[0].Device != mac.ID || res.More {
		t.Errorf("after the second: %+v", res)
	}
	// Many large ones come in several answers.
	half := strings.Repeat("x", DocumentBytes-100)
	names := []string{"mac", "laptop"}
	for i := range 4 {
		names = append(names, fmt.Sprint("device ", i))
		w.mustChange(robin, robin.changes(robin.with(names[i+2]), robin.pass))
	}
	for _, name := range names {
		if _, code := w.writes(robin, name, half); code != "" {
			t.Fatal(code)
		}
	}
	got, after := 0, int64(0)
	for range 10 {
		res = proto.DocumentsResponse{}
		w.do("GET", fmt.Sprintf("/v1/sets/%s/documents?after=%d", robin.set, after), robin.shows("mac"), nil, &res)
		got += len(res.Documents)
		after = res.Documents[len(res.Documents)-1].Ver
		if !res.More {
			break
		}
	}
	if got != len(names) || after != res.Count {
		t.Errorf("%d of %d came, up to %d of %d", got, len(names), after, res.Count)
	}
}

// The only device signs out. The chats are there for the next one to sign in.
func TestTheLastOneToSignOutLeavesTheChats(t *testing.T) {
	w := setWorld(t)
	seat := w.start()
	robin := w.choose(seat.me, "robin")
	w.writes(robin, "mac", "the chats")
	w.mustChange(robin, robin.changes(nil, robin.pass))
	w.refusedEverywhere(seat, proto.ErrDeviceRemoved)
	phone, code := w.signsIn("robin", robin.pass)
	if code != "" {
		t.Fatal(code)
	}
	w.mustChange(phone, phone.changes(phone.with("phone"), phone.pass))
	if got, code := w.reads(phone, "phone"); code != "" || got[robin.devices["mac"].ID] != "the chats" {
		t.Errorf("the phone reads %v %s", got, code)
	}
	w.writes(phone, "phone", "its own")
	if got, _ := w.reads(phone, "phone"); len(got) != 1 {
		t.Errorf("there are still %v", got)
	}
}

// The answer to a sign-out can get lost. Asking again gets the same one.
func TestSigningOutCanBeRepeated(t *testing.T) {
	for _, alone := range []bool{true, false} {
		w := setWorld(t)
		robin := w.choose(w.start().me, "robin")
		if !alone {
			w.mustChange(robin, robin.changes(robin.with("phone"), robin.pass))
		}
		r := robin.changes(robin.without("mac"), robin.pass)
		r.Shows = []string{robin.shows("mac")}
		w.mustChange(robin, r)
		first := *robin.kept
		w.mustChange(robin, r)
		if !bytes.Equal(first.Box, robin.kept.Box) {
			t.Error("the second answer is another one")
		}
	}
}

// A stream says when the list or a document changes, and nothing else.
func TestAStreamFollowsTheSet(t *testing.T) {
	w := setWorld(t)
	seat := w.start()
	robin := w.choose(seat.me, "robin")
	both, alone := w.follow(robin.shows("mac"), seat), w.follow(robin.shows("mac"), nil)
	if ev := next(t, both); !ev.Ready || len(ev.Chats) != 1 || ev.Set == nil || *ev.Set != (proto.SetChange{N: 2}) {
		t.Fatalf("it begins with %+v %+v", ev, ev.Set)
	}
	next(t, alone)
	said := func(what string, want proto.SetChange) {
		t.Helper()
		for _, ch := range []<-chan proto.StreamEvent{both, alone} {
			if ev := next(t, ch); ev.Set == nil || *ev.Set != want || len(ev.Chats) != 0 {
				t.Errorf("%s: %+v %+v", what, ev, ev.Set)
			}
		}
	}
	w.mustChange(robin, robin.changes(robin.with("phone"), robin.pass))
	said("a device is added", proto.SetChange{N: 3})
	w.writes(robin, "phone", "x")
	said("a document is written", proto.SetChange{N: 3, Docs: 1})
	w.post(seat, "hi")
	if ev := next(t, both); ev.Set != nil || len(ev.Chats) != 1 {
		t.Errorf("a message: %+v", ev)
	}
	// Other people's sets and one without a username.
	sam := w.start()
	for what, shown := range map[string]string{"no username": sam.me.shows("mac"), "nothing": "x", "a stranger": strings.Replace(sam.me.shows("mac"), sam.me.set, robin.set, 1)} {
		ch := w.follow(shown, nil)
		if ev := next(t, ch); ev.Set == nil || ev.Set.Gone != proto.ErrNotFound || ev.Set.N != 0 {
			t.Errorf("%s: %+v", what, ev.Set)
		}
		if !ended(ch) {
			t.Errorf("%s holds a stream open", what)
		}
	}
	// The username ends. A chat on the same stream goes on.
	w.mustChange(robin, robin.changes(robin.without("phone"), robin.pass))
	said("a device is removed", proto.SetChange{N: 4, Docs: 1})
	r := robin.ends("mac")
	if _, code := w.change(r); code != "" {
		t.Fatal(code)
	}
	said("the username ends", proto.SetChange{Gone: proto.ErrNotFound})
	if !ended(alone) {
		t.Error("a stream with nothing to say is open")
	}
	w.post(seat, "still here")
	if ev := next(t, both); len(ev.Chats) != 1 {
		t.Errorf("a message: %+v", ev)
	}
}

// A stream can be closed while it is still being set up. It stays closed.
func TestAStreamClosedEarlyIsNotHeardAgain(t *testing.T) {
	w := setWorld(t)
	seat := w.start()
	robin := w.choose(seat.me, "robin")
	h := &w.s.hub
	l := &listener{events: make(chan proto.StreamEvent, 1), shows: map[showing]bool{}}
	h.mu.Lock()
	h.drop(l)
	h.add(seat.chat, l, seat.id)
	h.watch(robin.set, l)
	if h.open++; len(h.listeners()) != 0 { // it was never counted as open
		t.Error("it listens")
	}
	h.mu.Unlock()
	w.post(seat, "hi") // which would have been sent to a closed channel
	w.writes(robin, "mac", "x")
}

// ends gives the username back. One device keeps the set, and the key.
func (a *account) ends(name string) proto.ChangeUser {
	a.t.Helper()
	by := a.key
	a.say(a.devices[name].Device)
	r, err := proto.SignUserChange(by, a.said[len(a.said)-1], proto.UserChange{Username: a.name, Remove: true})
	if err != nil {
		a.t.Fatal(err)
	}
	r.Shows = []string{a.shows(name)}
	return r
}

func TestEndingAUsername(t *testing.T) {
	w := setWorld(t)
	seat := w.start()
	robin := w.choose(seat.me, "robin")
	w.mustChange(robin, robin.changes(robin.with("laptop"), robin.pass))
	w.writes(robin, "mac", "x")
	// It takes the key, and leaves one device.
	by := robin.key
	two := robin.copy()
	two.say(two.last.Devices...)
	if _, err := proto.SignUserChange(by, two.said[3], proto.UserChange{Username: "robin", Remove: true}); err == nil {
		t.Error("two devices are left without a password")
	}
	r := robin.ends("mac")
	for range 2 {
		if res, code := w.change(r); code != "" || res.Kept == nil || res.Kept.Username != "" || res.N != 4 {
			t.Errorf("%q %+v", code, res)
		}
	}
	if _, code := w.signsIn("robin", robin.pass); code != proto.ErrNoMatch {
		t.Errorf("the username answers %q", code)
	}
	w.refusedEverywhere(seat.on(robin.devices["laptop"]), proto.ErrDeviceRemoved)
	w.works(seat)
	// What the server once had for it brings nothing back.
	w.bring(robin.set, proto.PutStatements{Kept: robin.kept})
	if _, code := w.signsIn("robin", robin.pass); code != proto.ErrNoMatch {
		t.Errorf("then it answers %q", code)
	}
	// Another username starts with nothing from before.
	robin.name = "robin-again"
	w.mustChange(robin, robin.changes(robin.last.Devices, newPassword()))
	if got, code := w.reads(robin, "mac"); code != "" || len(got) != 0 {
		t.Errorf("documents from the last username are there: %v %s", got, code)
	}
	if _, code := w.change(robin.ends("mac")); code != "" {
		t.Fatal(code)
	}
	// The set can become part of another person's, or the name someone else's.
	sam := w.choose(w.start().me, "robin")
	robin.joins(sam.person)
	w.mustTell(robin.person)
	if got, code := w.reads(sam, "mac"); code != "" || len(got) != 0 {
		t.Errorf("there are documents left: %v %s", got, code)
	}
	w.works(seat.on(sam.devices["mac"]))
	// A set that becomes part of another has no username of its own any more.
	pat := w.choose(w.start().me, "pat")
	pat.joins(sam.person)
	w.mustTell(pat.person)
	if _, code := w.signsIn("pat", pat.pass); code != proto.ErrNoMatch {
		t.Errorf("its username answers %q", code)
	}
	w.choose(w.start().me, "pat")
}

// New usernames are counted, and so is asking which are taken. Changes to one
// that exists are not, so nobody can hold up a removal.
func TestNewUsernamesAreCounted(t *testing.T) {
	w := setWorld(t)
	robin := w.choose(w.start().me, "robin")
	p := w.start().me
	for i := 1; i < NewUsernamesPerHour; i++ {
		a := &account{person: p.copy(), name: "robin"}
		if _, code := w.change(a.changes(a.last.Devices, newPassword())); code != proto.ErrTaken {
			t.Fatalf("try %d answers %q", i, code)
		}
	}
	for _, name := range []string{"robin", "free"} { // and it says nothing about either
		a := &account{person: p.copy(), name: name}
		if _, code := w.change(a.changes(a.last.Devices, newPassword())); code != proto.ErrLimited {
			t.Errorf("%s answers %q", name, code)
		}
	}
	w.mustChange(robin, robin.changes(robin.with("laptop"), robin.pass))
	w.mustChange(robin, robin.changes(robin.without("laptop"), newPassword()))
}

// What devices keep for the server has to open in every later version.
func TestWhatTheServerSealsStaysReadable(t *testing.T) {
	w := setWorld(t)
	db := w.s.Store.(*DB)
	db.secret = bytes.Repeat([]byte("s"), 32)
	statement := strings.Repeat("0e", 32)
	if testing.Verbose() {
		b, _ := db.seal("robin", statement, record{Proof: "p", Change: "c", Notes: []proto.SealedUserNote{{Way: proto.ByPassword, Note: []byte("n")}}})
		t.Log(base64.StdEncoding.EncodeToString(b))
	}
	box, _ := base64.StdEncoding.DecodeString(sealedOnce)
	r, err := db.unseal("robin", statement, box)
	if err != nil || r.Proof != "p" || r.Change != "c" || len(r.Notes) != 1 || string(r.Notes[0].Note) != "n" {
		t.Errorf("%+v %v", r, err)
	}
}

const sealedOnce = `DfT68UP5DSREjLabL4c0G0NJJ2y0BitrJM7T8uz6R/5zFZGkcVM1GqVarJbCdVwx/mSKdkQnKl1LKHUBys+xzHSFp0mUl15yoScvzfoaKpgMYcsbsklb2dnx/JY3YKgjjQ==`
