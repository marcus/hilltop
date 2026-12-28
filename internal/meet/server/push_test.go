package server

import (
	"bytes"
	"context"
	"encoding/hex"
	"encoding/json"
	"net"
	"net/http"
	"path/filepath"
	"reflect"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/meet/proto"
)

// pushWorld is a server that can push, with a stand-in for Apple.
type pushWorld struct {
	*accountWorld
	apple *apple
}

func newPushWorld(t *testing.T) *pushWorld {
	w := &pushWorld{newAccountWorld(t), newApple(t)}
	w.srv.EnablePush(w.apple.apns)
	w.srv.Push.Coalesce = 20 * time.Millisecond
	t.Cleanup(func() { w.srv.Push.Stop(5 * time.Second) })
	return w
}

// member is one device's way into a chat.
type pushMember struct {
	chat, seat, bearer string
	private, key       []byte
}

func (w *pushWorld) register(m pushMember) (token, tag string) {
	w.t.Helper()
	token, tag = cryptokit.Token(), cryptokit.ID()
	w.set(m, proto.PutChatPush{Token: token, Environment: "production", Tag: tag})
	return
}

func (w *pushWorld) set(m pushMember, r proto.PutChatPush) {
	w.t.Helper()
	var res proto.PushResponse
	if st, code := w.req("PUT", "/v1/chats/"+m.chat+"/push", m.bearer, "", r, &res); st != 200 || !res.Push {
		w.t.Fatalf("set push: %d %s %+v", st, code, res)
	}
}

func (w *pushWorld) say(m pushMember, text string) string {
	w.t.Helper()
	id := cryptokit.ID()
	body, err := proto.Seal(m.key, 1, m.private, proto.ForEntry, m.chat, m.seat, id, []byte(text))
	if err != nil {
		w.t.Fatal(err)
	}
	_, code := w.req("POST", "/v1/chats/"+m.chat+"/log", m.bearer, "", proto.PostRequest{ID: id, Body: body}, nil)
	return code
}

func (w *pushWorld) guest(host pushMember, bearer string) pushMember {
	w.t.Helper()
	secret := cryptokit.Random(32)
	link, proof, noteKey, _ := proto.LinkParts(secret)
	note, _ := proto.SealNote(noteKey, link, host.key)
	if st, code := w.req("POST", "/v1/chats/"+host.chat+"/links", host.bearer, "", proto.CreateLink{ID: link, ProofHash: cryptokit.Hash(proof), Note: note, History: "now"}, nil); st != 200 {
		w.t.Fatalf("link: %d %s", st, code)
	}
	private, pub, _ := cryptokit.SigningKey()
	g := pushMember{host.chat, hex.EncodeToString(pub), cryptokit.Token(), private, host.key}
	card, _ := proto.Seal(g.key, 1, private, proto.ForCard, g.chat, g.seat, "", []byte(`{"person":"Guest"}`))
	if st, code := w.req("POST", "/v1/links/"+link+"/join", bearer, "", proto.JoinRequest{Proof: proof, Seat: g.seat, CredentialHash: cryptokit.Hash(g.bearer), Card: card}, nil); st != 200 {
		w.t.Fatalf("join: %d %s", st, code)
	}
	if bearer != "" {
		g.bearer = bearer + "." + g.seat
	}
	return g
}

// device signs another device in to robin's account.
func (w *pushWorld) device(username, password string, salt []byte) proto.AccountAuthResponse {
	w.t.Helper()
	proof, _ := stretch(w.t, password, salt, fastTestKDF)
	var auth proto.AccountAuthResponse
	if st, code := w.req("POST", "/v1/accounts/login", "", "", proto.LoginRequest{Username: username, Proof: proof, DeviceKind: "iphone"}, &auth); st != 200 {
		w.t.Fatalf("login: %d %s", st, code)
	}
	return auth
}

// settle waits until everything queued has gone out, and returns how many
// pushes each address got since the last time.
func (w *pushWorld) settle() map[string]int {
	w.t.Helper()
	for deadline := time.Now().Add(5 * time.Second); ; time.Sleep(2 * time.Millisecond) {
		w.srv.Push.mu.Lock()
		active := w.srv.Push.active
		w.srv.Push.mu.Unlock()
		if active == 0 {
			break
		}
		if time.Now().After(deadline) {
			w.t.Fatal("pushes did not go out")
		}
	}
	got := w.apple.tokens()
	w.apple.mu.Lock()
	w.apple.got = nil
	w.apple.mu.Unlock()
	return got
}

func (w *pushWorld) expect(what string, tokens ...string) {
	w.t.Helper()
	want := map[string]int{}
	for _, t := range tokens {
		want[t] = 1
	}
	if got := w.settle(); !reflect.DeepEqual(got, want) {
		w.t.Fatalf("%s: pushes %v, want %v", what, got, want)
	}
}

func (w *pushWorld) rows(q string, args ...any) (n int) {
	w.t.Helper()
	if err := w.db.db.QueryRow(`SELECT COUNT(*) FROM `+q, args...).Scan(&n); err != nil {
		w.t.Fatal(err)
	}
	return
}

// house is Robin, with a Mac, a phone and a tablet on one account and one
// seat, and Sam, who has no account.
type house struct {
	*pushWorld
	mac, phone, tablet pushMember
	auth               map[string]proto.AccountAuthResponse
	sam                pushMember
	password           string
	salt               []byte
}

func newHouse(t *testing.T) *house {
	w := newPushWorld(t)
	h := &house{pushWorld: w, password: "sample password", auth: map[string]proto.AccountAuthResponse{}}
	var mac proto.AccountAuthResponse
	mac, _, h.salt = makeAccount(t, w.accountWorld, "robin", h.password, nil)
	chat, seat, _, private, key := makeChat(t, w.accountWorld, mac.DeviceToken)
	at := func(name string, a proto.AccountAuthResponse) pushMember {
		h.auth[name] = a
		return pushMember{chat, seat, a.DeviceToken + "." + seat, private, key}
	}
	h.mac = at("mac", mac)
	h.phone = at("phone", w.device("robin", h.password, h.salt))
	h.tablet = at("tablet", w.device("robin", h.password, h.salt))
	h.sam = w.guest(h.mac, "")
	return h
}

func TestPushReachesEveryDeviceButTheSender(t *testing.T) {
	w := newHouse(t)
	phone, phoneTag := w.register(w.phone)
	tablet, _ := w.register(w.tablet)
	sam, _ := w.register(w.sam)

	const secret = "the corner is too tight"
	if code := w.say(w.sam, secret); code != "" {
		t.Fatal(code)
	}
	for len(w.apple.pushes()) < 2 {
		<-w.apple.more
	}
	for _, p := range w.apple.pushes() {
		all := p.body
		for k, v := range p.header {
			all += k + strings.Join(v, " ")
		}
		for _, no := range []string{w.sam.chat, w.sam.seat, w.mac.seat, "Robin", "Guest", secret, w.auth["mac"].AccountID, w.auth["phone"].DeviceID} {
			if strings.Contains(all, no) {
				t.Errorf("Apple can see %q", no)
			}
		}
		if p.token == phone && p.tag() != phoneTag {
			t.Errorf("the phone's push has tag %q", p.tag())
		}
	}
	w.expect("someone else's message", phone, tablet)

	// The Mac has Robin's seat, and so has the agent on it. Both reach the phone.
	w.say(w.mac, "an agent's answer")
	w.expect("from the Mac", phone, tablet, sam)
	w.say(w.phone, "from the phone")
	w.expect("from the phone", tablet, sam)

	// Turning one off leaves the other.
	if st, code := w.req("DELETE", "/v1/chats/"+w.phone.chat+"/push", w.phone.bearer, "", nil, nil); st != 200 {
		t.Fatal(st, code)
	}
	w.say(w.sam, "again")
	w.expect("after the phone turned it off", tablet)

	// Someone joining is told to those who were here.
	w.guest(w.mac, "")
	w.expect("a join", tablet, sam)
}

func TestPushAddressesNeedTheSeat(t *testing.T) {
	w := newHouse(t)
	good := proto.PutChatPush{Token: cryptokit.Token(), Environment: "sandbox", Tag: cryptokit.ID()}
	other, _, _ := makeAccount(t, w.accountWorld, "mallory", "another password", nil)
	path := "/v1/chats/" + w.mac.chat + "/push"
	for name, bearer := range map[string]string{
		"nobody": "", "a stranger": cryptokit.Token(), "another account": other.DeviceToken + "." + w.mac.seat, "a device without its seat": w.auth["phone"].DeviceToken,
	} {
		for _, method := range []string{"PUT", "DELETE"} {
			if st, code := w.req(method, path, bearer, "", good, nil); st != 404 || code != proto.ErrNotFound {
				t.Errorf("%s by %s: %d %s", method, name, st, code)
			}
		}
	}
	for name, bad := range map[string]proto.PutChatPush{
		"short address":   {Token: "abcd", Environment: "sandbox", Tag: good.Tag},
		"odd address":     {Token: good.Token + "a", Environment: "sandbox", Tag: good.Tag},
		"not hex":         {Token: strings.Repeat("zz", 32), Environment: "sandbox", Tag: good.Tag},
		"long address":    {Token: strings.Repeat("ab", 257), Environment: "sandbox", Tag: good.Tag},
		"environment":     {Token: good.Token, Environment: "staging", Tag: good.Tag},
		"tag":             {Token: good.Token, Environment: "sandbox", Tag: strings.ToUpper(good.Tag[:31]) + "A"},
		"negative snooze": {Token: good.Token, Environment: "sandbox", Tag: good.Tag, SnoozeUntil: -1},
	} {
		if st, code := w.req("PUT", path, w.phone.bearer, "", bad, nil); st != 400 || code != proto.ErrBadRequest {
			t.Errorf("%s: %d %s", name, st, code)
		}
	}
	if n := w.rows("chat_push"); n != 0 {
		t.Fatalf("%d addresses were kept", n)
	}
	good.Environment = "development"
	w.set(w.phone, good)
	if n := w.rows("chat_push WHERE environment='sandbox' AND device_id=?", w.auth["phone"].DeviceID); n != 1 {
		t.Fatal("development is not the sandbox")
	}
	for _, r := range []struct{ method, path string }{{"PUT", "/v1/devices/current/push"}, {"DELETE", "/v1/devices/current/push"}, {"PUT", "/v1/devices/current/read-mark"}, {"GET", "/v1/accounts/read-marks"}} {
		if st, code := w.req(r.method, r.path, w.sam.bearer, "", map[string]any{"token": good.Token, "environment": "sandbox", "marker": []byte("x"), "epoch": w.srv.epoch}, nil); st != 404 {
			t.Errorf("%s %s without an account: %d %s", r.method, r.path, st, code)
		}
	}
}

func TestPushWithoutAnAccountAndAfterOne(t *testing.T) {
	w := newPushWorld(t)
	chat, seat, cred, private, key := makeChat(t, w.accountWorld, "")
	robin := pushMember{chat, seat, cred, private, key}
	sam := w.guest(robin, "")
	robinPhone, _ := w.register(robin)
	samPhone, _ := w.register(sam)
	w.say(sam, "hello")
	w.expect("sender excluded by seat", robinPhone)
	w.say(robin, "hello")
	w.expect("and the other way", samPhone)

	// Claiming the seat drops the address from before: each device sets its own.
	auth, _, _ := makeAccount(t, w.accountWorld, "robin", "sample password", nil)
	sig, _ := proto.SignClaim(private, chat, seat, auth.AccountID)
	if st, code := w.req("PUT", "/v1/chats/"+chat+"/seats/"+seat+"/claim", auth.DeviceToken, "", proto.ClaimSeatRequest{Sig: sig}, nil); st != 200 {
		t.Fatal(st, code)
	}
	w.say(sam, "still there?")
	w.expect("after claiming")
	robin.bearer = auth.DeviceToken + "." + seat
	again, _ := w.register(robin)
	w.say(sam, "now?")
	w.expect("set again", again)

	// So does a new credential, which is how a removed device loses a seat on
	// someone else's server.
	next := cryptokit.Token()
	rot, _ := proto.SignRotateCred(sam.private, chat, sam.seat, cryptokit.Hash(next))
	if st, code := w.req("PUT", "/v1/chats/"+chat+"/seat-credential", sam.bearer, "", proto.RotateCredentialRequest{CredentialHash: cryptokit.Hash(next), Sig: rot}, nil); st != 200 {
		t.Fatal(st, code)
	}
	w.say(robin, "and you?")
	w.expect("after a new credential")
}

func TestPushSnooze(t *testing.T) {
	w := newHouse(t)
	token, tag := cryptokit.Token(), cryptokit.ID()
	until := w.now.Add(time.Hour)
	w.set(w.phone, proto.PutChatPush{Token: token, Environment: "production", Tag: tag, SnoozeUntil: until.UnixMilli()})
	w.say(w.sam, "shh")
	w.expect("snoozed")
	w.now = until
	w.say(w.sam, "awake")
	w.expect("after the snooze", token)
}

func TestPushEndsWithTheDeviceTheSeatAndTheAccount(t *testing.T) {
	w := newHouse(t)
	devicePush := func(name string) string {
		token := cryptokit.Token()
		if st, code := w.req("PUT", "/v1/devices/current/push", w.auth[name].DeviceToken, "", proto.PutDevicePush{Token: token, Environment: "production"}, nil); st != 200 {
			t.Fatal(st, code)
		}
		if st, code := w.req("PUT", "/v1/devices/current/read-mark", w.auth[name].DeviceToken, "", proto.PutReadMark{Marker: []byte("sealed"), Epoch: w.srv.epoch}, nil); st != 200 {
			t.Fatal(st, code)
		}
		return token
	}
	all := func(id string) int {
		return w.rows("chat_push WHERE device_id=?", id) + w.rows("device_push WHERE device_id=?", id) + w.rows("read_marks WHERE device_id=?", id)
	}
	mac, _ := w.register(w.mac)
	w.register(w.phone)
	tablet, _ := w.register(w.tablet)
	w.register(w.sam)
	for _, name := range []string{"phone", "tablet", "mac"} {
		devicePush(name)
	}
	w.settle()

	// A push that is already waiting does not reach a device removed meanwhile.
	w.srv.Push.Coalesce = 200 * time.Millisecond
	w.say(w.sam, "just before")
	proof, _ := stretch(t, w.password, w.salt, fastTestKDF)
	if st, code := w.req("DELETE", "/v1/devices/"+w.auth["phone"].DeviceID, w.auth["mac"].DeviceToken, "", proto.RemoveDeviceRequest{Proof: proof}, nil); st != 200 {
		t.Fatal(st, code)
	}
	w.expect("a phone removed while its push waited", mac, tablet)
	w.srv.Push.Coalesce = time.Millisecond
	if n := all(w.auth["phone"].DeviceID); n != 0 {
		t.Fatalf("%d rows left of a removed device", n)
	}
	if st, code := w.req("PUT", "/v1/chats/"+w.phone.chat+"/push", w.phone.bearer, "", proto.PutChatPush{Token: cryptokit.Token(), Environment: "production", Tag: cryptokit.ID()}, nil); code != proto.ErrDeviceRemoved {
		t.Fatalf("a removed phone set its address: %d %s", st, code)
	}
	w.req("DELETE", "/v1/devices/current", w.auth["tablet"].DeviceToken, "", nil, nil)
	if n := all(w.auth["tablet"].DeviceID); n != 0 {
		t.Fatalf("%d rows left after signing out", n)
	}
	w.say(w.sam, "who is left")
	w.expect("the rest still hear", mac)

	// Leaving and being removed.
	lee := w.guest(w.mac, "")
	w.register(lee)
	w.settle()
	sig, _ := proto.SignEnd(lee.private, lee.chat, lee.seat, lee.seat)
	w.req("POST", "/v1/chats/"+lee.chat+"/seats/"+lee.seat+"/end", lee.bearer, "", proto.EndRequest{Sig: sig}, nil)
	sig, _ = proto.SignEnd(w.mac.private, w.mac.chat, w.mac.seat, w.sam.seat)
	if st, code := w.req("POST", "/v1/chats/"+w.mac.chat+"/seats/"+w.sam.seat+"/end", w.mac.bearer, "", proto.EndRequest{Sig: sig}, nil); st != 200 {
		t.Fatal(st, code)
	}
	w.say(w.mac, "alone now")
	w.expect("seats that ended")
	if n := w.rows("chat_push"); n != 1 {
		t.Fatalf("%d addresses left, want the Mac's", n)
	}

	if st, code := w.req("DELETE", "/v1/accounts/current", w.auth["mac"].DeviceToken, "", proto.DeleteAccountRequest{Proof: proof}, nil); st != 200 {
		t.Fatal(st, code)
	}
	if n := w.rows("chat_push") + w.rows("device_push") + w.rows("read_marks"); n != 0 {
		t.Fatalf("%d rows left of a deleted account", n)
	}
}

func TestCloseMessagesMakeOnePush(t *testing.T) {
	w := newHouse(t)
	w.srv.Push.Coalesce = 300 * time.Millisecond
	phone, _ := w.register(w.phone)
	for _, text := range []string{"one", "two", "three"} {
		w.say(w.sam, text)
	}
	w.expect("three at once", phone)
	w.srv.Push.Coalesce = time.Millisecond
	w.say(w.sam, "later")
	w.expect("a later one", phone)
}

// A reaction moves the chat on and tells no phone.
func TestASilentPostSendsNoPush(t *testing.T) {
	w := newHouse(t)
	phone, _ := w.register(w.phone)
	post := func(silent bool) proto.PostRequest {
		id := cryptokit.ID()
		body, _ := proto.Seal(w.sam.key, 1, w.sam.private, proto.ForEntry, w.sam.chat, w.sam.seat, id, []byte("sealed"))
		return proto.PostRequest{ID: id, Body: body, Silent: silent}
	}
	send := func(r any) (pos int64) {
		t.Helper()
		var res proto.PostResponse
		if st, code := w.req("POST", "/v1/chats/"+w.sam.chat+"/log", w.sam.bearer, "", r, &res); st != 200 {
			t.Fatal(st, code)
		}
		return res.Pos
	}
	first := send(post(false))
	w.expect("a post", phone)
	quiet := post(true)
	if pos := send(quiet); pos != first+1 {
		t.Fatalf("a silent post is at %d, after %d", pos, first)
	}
	send(quiet) // the answer was lost, so it comes again
	w.expect("a silent post")
	var log proto.LogResponse
	if st, code := w.req("GET", "/v1/chats/"+w.phone.chat+"/log?after="+strconv.FormatInt(first, 10), w.phone.bearer, "", nil, &log); st != 200 || log.Head != first+1 || len(log.Entries) != 1 || log.Entries[0].ID != quiet.ID {
		t.Fatalf("the phone reads %+v, %d %s", log, st, code)
	}
	// One close to a message does not hold back the message's push.
	send(post(false))
	send(post(true))
	w.expect("a post and a silent one", phone)

	// What a server from before this makes of it: a post like any other.
	var older struct {
		ID    string       `json:"id"`
		Body  proto.Sealed `json:"body"`
		Files []string     `json:"files,omitempty"`
	}
	b, _ := json.Marshal(quiet)
	if err := json.Unmarshal(b, &older); err != nil || older.ID != quiet.ID || !proto.Signed(older.Body, proto.ForEntry, w.sam.chat, w.sam.seat, older.ID) {
		t.Fatalf("an older server reads %+v, %v", older, err)
	}
	if b, _ := json.Marshal(post(false)); strings.Contains(string(b), "silent") {
		t.Fatalf("a message says %s", b)
	}
}

func TestDeletingAPostSendsABackgroundPush(t *testing.T) {
	w := newHouse(t)
	phone, phoneTag := w.register(w.phone)
	sam, _ := w.register(w.sam)
	post := func(silent bool, deletes []string) proto.PostRequest {
		id := cryptokit.ID()
		body, _ := proto.Seal(w.sam.key, 1, w.sam.private, proto.ForEntry, w.sam.chat, w.sam.seat, id, []byte("sealed"))
		return proto.PostRequest{ID: id, Body: body, Silent: silent, Deletes: deletes}
	}
	send := func(r proto.PostRequest) {
		t.Helper()
		if st, code := w.req("POST", "/v1/chats/"+w.sam.chat+"/log", w.sam.bearer, "", r, nil); st != 200 {
			t.Fatal(st, code)
		}
	}
	msg := post(false, nil)
	send(msg)
	w.expect("the message", phone)

	del := post(true, []string{msg.ID})
	send(del)
	for len(w.apple.pushes()) < 1 {
		<-w.apple.more
	}
	got := w.apple.pushes()
	if len(got) != 1 || got[0].token != phone || got[0].header.Get("apns-push-type") != "background" ||
		got[0].header.Get("apns-priority") != "5" || got[0].body != `{"aps":{"content-available":1},"sync":"chat","t":"`+phoneTag+`"}` {
		t.Fatalf("delete push: %+v", got)
	}
	w.expect("the delete", phone)

	// Repeating the same delete sends no second push, and never reaches the sender.
	send(del)
	w.expect("a repeated delete")
	_ = sam

	// A message and a delete close together keep both the alert and the background push.
	w.srv.Push.Coalesce = 100 * time.Millisecond
	msg2 := post(false, nil)
	send(msg2)
	send(post(true, []string{msg2.ID}))
	for len(w.apple.pushes()) < 2 {
		<-w.apple.more
	}
	types := map[string]int{}
	for _, p := range w.apple.pushes() {
		types[p.header.Get("apns-push-type")]++
	}
	if types["alert"] != 1 || types["background"] != 1 {
		t.Fatalf("both alert and background should go out: %v", types)
	}
	w.settle()
}

func TestABrokenPushServiceNeverDelaysAMessage(t *testing.T) {
	w := newHouse(t)
	logged := keepLog(t)
	w.srv.Push.Coalesce = time.Millisecond
	phone, _ := w.register(w.phone)
	hold := make(chan struct{})
	w.apple.reset(func(int, applePush) (int, string) { <-hold; return 500, "InternalServerError" })
	w.say(w.sam, "first")
	<-w.apple.more // Apple has it and does not answer
	done := make(chan string, 1)
	go func() {
		for range 20 {
			if code := w.say(w.sam, "more"); code != "" {
				done <- code
				return
			}
		}
		done <- ""
	}()
	select {
	case code := <-done:
		if code != "" {
			t.Fatal(code)
		}
	case <-time.After(5 * time.Second):
		t.Fatal("messages waited for Apple")
	}
	close(hold)
	w.settle()
	if s := logged(); !strings.Contains(s, "push failed (production): 500") || strings.Contains(s, phone) {
		t.Fatalf("log: %q", s)
	}
}

func TestDeadAddressesAreForgotten(t *testing.T) {
	w := newHouse(t)
	phone, _ := w.register(w.phone)
	tablet, _ := w.register(w.tablet)
	w.req("PUT", "/v1/devices/current/push", w.auth["phone"].DeviceToken, "", proto.PutDevicePush{Token: phone, Environment: "production"}, nil)
	w.apple.reset(func(_ int, p applePush) (int, string) {
		if p.token == phone {
			return 410, "Unregistered"
		}
		return 200, ""
	})
	w.say(w.sam, "anyone?")
	w.expect("told once", phone, tablet)
	if n := w.rows("chat_push WHERE token=?", phone) + w.rows("device_push WHERE token=?", phone); n != 0 {
		t.Fatalf("%d rows kept a dead address", n)
	}
	w.say(w.sam, "anyone else?")
	w.expect("the live one only", tablet)
}

func TestReadMarks(t *testing.T) {
	w := newHouse(t)
	addr := map[string]string{}
	for _, name := range []string{"mac", "phone", "tablet"} {
		addr[name] = cryptokit.Token()
		if st, code := w.req("PUT", "/v1/devices/current/push", w.auth[name].DeviceToken, "", proto.PutDevicePush{Token: addr[name], Environment: "sandbox"}, nil); st != 200 {
			t.Fatal(st, code)
		}
	}
	put := func(name, epoch string, marker []byte) string {
		_, code := w.req("PUT", "/v1/devices/current/read-mark", w.auth[name].DeviceToken, "", proto.PutReadMark{Marker: marker, Epoch: epoch}, nil)
		return code
	}
	if code := put("mac", w.srv.epoch, []byte("mac mark")); code != "" {
		t.Fatal(code)
	}
	for len(w.apple.pushes()) < 2 {
		<-w.apple.more
	}
	for _, p := range w.apple.pushes() {
		if p.header.Get("apns-push-type") != "background" || p.body != `{"aps":{"content-available":1},"sync":"read"}` {
			t.Errorf("push %v %s", p.header, p.body)
		}
	}
	w.expect("the other devices", addr["phone"], addr["tablet"])

	if code := put("mac", cryptokit.ID(), []byte("old")); code != proto.ErrRestored {
		t.Errorf("another epoch: %s", code)
	}
	if code := put("mac", w.srv.epoch, make([]byte, ReadMarkBytes+1)); code != proto.ErrTooLarge {
		t.Errorf("too large: %s", code)
	}
	if code := put("mac", w.srv.epoch, nil); code != proto.ErrBadRequest {
		t.Errorf("empty: %s", code)
	}
	w.expect("refused ones")

	marks := func(name string) (out []string) {
		var res proto.ReadMarksResponse
		if st, code := w.req("GET", "/v1/accounts/read-marks", w.auth[name].DeviceToken, "", nil, &res); st != 200 || res.Epoch != w.srv.epoch {
			t.Fatal(st, code, res.Epoch)
		}
		for _, m := range res.Marks {
			out = append(out, string(m.Marker))
		}
		return
	}
	put("phone", w.srv.epoch, []byte("phone mark"))
	if got := marks("tablet"); !reflect.DeepEqual(got, []string{"mac mark", "phone mark"}) && !reflect.DeepEqual(got, []string{"phone mark", "mac mark"}) {
		t.Errorf("the tablet sees %q", got)
	}
	if got := marks("mac"); !reflect.DeepEqual(got, []string{"phone mark"}) {
		t.Errorf("the Mac sees %q", got)
	}
	// One from before a restore is not given out.
	w.db.db.Exec(`UPDATE read_marks SET epoch='before' WHERE device_id=?`, w.auth["phone"].DeviceID)
	if got := marks("mac"); len(got) != 0 {
		t.Errorf("a mark from another epoch: %q", got)
	}

	// A restore drops them and keeps the addresses.
	w.register(w.phone)
	w.settle()
	var snap bytes.Buffer
	if err := Snapshot(w.dir, &snap); err != nil {
		t.Fatal(err)
	}
	dir := filepath.Join(t.TempDir(), "restored")
	if _, err := Restore(dir, &snap); err != nil {
		t.Fatal(err)
	}
	db, err := Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	var left, kept int
	db.db.QueryRow(`SELECT (SELECT COUNT(*) FROM read_marks), (SELECT COUNT(*) FROM chat_push)`).Scan(&left, &kept)
	if left != 0 || kept != 1 {
		t.Errorf("after a restore: %d marks, %d addresses", left, kept)
	}
}

func TestPushHealthAndStopping(t *testing.T) {
	w := newAccountWorld(t)
	var h proto.Health
	w.req("GET", "/v1/health", "", "", nil, &h)
	if len(h.Push) != 0 {
		t.Fatal("a server without keys says it can push")
	}
	// Such a server works as ever, and says no.
	chat, seat, cred, private, key := makeChat(t, w, "")
	p := &pushWorld{accountWorld: w}
	robin := pushMember{chat, seat, cred, private, key}
	var res proto.PushResponse
	if st, code := w.req("PUT", "/v1/chats/"+chat+"/push", cred, "", proto.PutChatPush{Token: cryptokit.Token(), Environment: "production", Tag: cryptokit.ID()}, &res); st != 200 || res.Push {
		t.Fatal(st, code, res)
	}
	if code := p.say(p.guest(robin, ""), "hello"); code != "" {
		t.Fatal(code)
	}

	// Stopping sends what waits, then nothing more, and does not wait for long.
	p.apple = newApple(t)
	w.srv.EnablePush(p.apple.apns)
	w.srv.Push.Coalesce = time.Hour
	w.req("GET", "/v1/health", "", "", nil, &h)
	if !reflect.DeepEqual(h.Push, []string{"production", "sandbox"}) {
		t.Fatalf("health says %v", h.Push)
	}
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithCancel(context.Background())
	served := make(chan error, 1)
	go func() { served <- w.srv.Serve(ctx, l) }()
	if code := p.say(p.guest(robin, ""), "before the server stops"); code != "" {
		t.Fatal(code)
	}
	cancel()
	if err := <-served; err != nil && err != http.ErrServerClosed {
		t.Fatal(err)
	}
	if n := len(p.apple.pushes()); n != 1 {
		t.Fatalf("%d pushes went out on stopping", n)
	}

	w.srv.EnablePush(p.apple.apns)
	w.srv.Push.Coalesce = time.Hour
	hold := make(chan struct{})
	defer close(hold)
	p.apple.reset(func(int, applePush) (int, string) { <-hold; return 200, "" })
	p.say(p.guest(robin, ""), "stuck")
	start := time.Now()
	w.srv.Push.Stop(50 * time.Millisecond)
	if took := time.Since(start); took > 3*time.Second {
		t.Fatalf("stopping took %s", took)
	}
}
