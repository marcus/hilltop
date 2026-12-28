package client

import (
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/rsa"
	"crypto/x509"
	"database/sql"
	"encoding/json"
	"encoding/pem"
	"fmt"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/meet/proto"
	"github.com/marcus/hilltop/internal/meet/server"
)

// pushPlace is a server that can push to production. Its pushes wait longer
// than any test runs, so nothing is ever sent to Apple.
func pushPlace(t *testing.T) *place {
	p := newPlace(t)
	p.enablePush()
	return p
}

func (p *place) enablePush() {
	p.t.Helper()
	private := must(ecdsa.GenerateKey(elliptic.P256(), rand.Reader))
	path := filepath.Join(p.t.TempDir(), "AuthKey_TESTKEY.p8")
	text := pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: must(x509.MarshalPKCS8PrivateKey(private))})
	if err := os.WriteFile(path, text, 0600); err != nil {
		p.t.Fatal(err)
	}
	for k, v := range map[string]string{server.EnvAPNsProductionKey: path, server.EnvAPNsProductionKeyID: "", server.EnvAPNsSandboxKey: "",
		server.EnvAPNsSandboxKeyID: "", server.EnvAppleTeamID: "TESTTEAM", server.EnvAPNsTopic: ""} {
		p.t.Setenv(k, v)
	}
	p.s.EnablePush(must(server.APNsFromEnv()))
	p.s.Push.Coalesce = time.Hour
}

func (p *place) rows(q string, args ...any) (out []string) {
	p.t.Helper()
	db := must(sql.Open("sqlite", "file:"+filepath.Join(p.dir, "server.db")+"?mode=ro"))
	defer db.Close()
	rows := must(db.Query(q, args...))
	defer rows.Close()
	for rows.Next() {
		var s string
		if err := rows.Scan(&s); err != nil {
			p.t.Fatal(err)
		}
		out = append(out, s)
	}
	return
}

// pushed is what the server holds for one chat, as token, tag known or not,
// and snooze.
func (p *place) pushed(chat string) string {
	return strings.Join(p.rows(`SELECT substr(token,1,2)||' '||length(tag)||' '||snooze_until FROM chat_push WHERE chat=? ORDER BY 1`, chat), ", ")
}

func tagOf(t *testing.T, c *Client, chat string) (tag string) {
	t.Helper()
	if err := c.Store.View(func(tx *sql.Tx) error { return tx.QueryRow(`SELECT push_tag FROM chats WHERE id=?`, chat).Scan(&tag) }); err != nil || tag == "" {
		t.Fatalf("no tag for %s: %v", chat, err)
	}
	return
}

// asked notes each request a client makes.
type asked struct {
	mu   sync.Mutex
	list []string
}

func watchRequests(c *Client) *asked {
	a := &asked{}
	c.HTTP.Transport = roundTripFunc(func(r *http.Request) (*http.Response, error) {
		a.mu.Lock()
		a.list = append(a.list, r.Method+" "+r.URL.Path)
		a.mu.Unlock()
		return http.DefaultTransport.RoundTrip(r)
	})
	return a
}

func (a *asked) take(containing string) (out []string) {
	a.mu.Lock()
	defer a.mu.Unlock()
	for _, s := range a.list {
		if strings.Contains(s, containing) {
			out = append(out, s)
		}
	}
	a.list = nil
	return
}

var (
	phoneToken = strings.Repeat("aa", 32)
	otherToken = strings.Repeat("bb", 32)
)

func (p *place) account(c *Client, name string) {
	p.t.Helper()
	must(c.CreateAccount(ctx, CreateAccountOptions{Username: name, Password: "pw", Server: p.url, DeviceName: "Mac", KDF: &fastKDF}))
}

func (p *place) signIn(name string) *Client {
	p.t.Helper()
	c := p.person("")
	must(c.SignIn(ctx, SignInOptions{Username: name, Password: "pw", Server: p.url, DeviceName: "Phone"}))
	return c
}

func TestPushFollowsWhatNotifiesYou(t *testing.T) {
	p := pushPlace(t)
	robin, _, chat := p.two()
	reqs := watchRequests(robin)
	if _, err := robin.RegisterPush(ctx, "not hex", "production"); code(err) != "bad_token" {
		t.Fatalf("a bad token: %v", err)
	}
	if _, err := robin.RegisterPush(ctx, phoneToken, "staging"); code(err) != "bad_environment" {
		t.Fatalf("a bad environment: %v", err)
	}
	v := must(robin.RegisterPush(ctx, phoneToken, "production"))
	if v.Chats != 1 || !v.Registered || v.Waiting != 0 || p.pushed(chat) != "aa 32 0" {
		t.Fatalf("registered: %+v, %q", v, p.pushed(chat))
	}
	tag := tagOf(t, robin, chat)

	// Nothing changed, so nothing is asked.
	reqs.take("")
	must(robin.RegisterPush(ctx, phoneToken, "production"))
	robin.Sync(ctx, "")
	if got := reqs.take("/push"); len(got) != 0 {
		t.Fatalf("asked again: %v", got)
	}
	// Asked to, it tells the server again.
	if v := must(robin.SyncPush(ctx)); v.Chats != 1 || len(reqs.take("PUT /v1/chats/"+chat+"/push")) != 1 {
		t.Fatalf("sync: %+v", v)
	}

	// A chat started later is registered by starting it.
	second := must(robin.Start(ctx, "Second", "", "", "")).ID
	if p.pushed(second) != "aa 32 0" || tagOf(t, robin, second) == tag {
		t.Fatalf("second chat: %q", p.pushed(second))
	}

	until := time.Now().Add(time.Hour).UnixMilli()
	must(robin.Wake(chat, "", "", until))
	robin.PushChanged(ctx, chat)
	if want := fmt.Sprint("aa 32 ", until); p.pushed(chat) != want {
		t.Fatalf("snoozed: %q, want %q", p.pushed(chat), want)
	}
	must(robin.Wake(chat, "", "nothing", -1))
	robin.PushChanged(ctx, chat)
	if p.pushed(chat) != fmt.Sprint("aa 32 ", forever) || p.pushed(second) != "aa 32 0" {
		t.Fatalf("nothing: %q, %q", p.pushed(chat), p.pushed(second))
	}
	if v := must(robin.SyncPush(ctx)); v.Chats != 1 || v.Off != 1 {
		t.Fatalf("with one off: %+v", v)
	}

	// Offline, a choice waits and goes with the next sync.
	p.down.Store(true)
	must(robin.Wake(chat, "", "everything", 0))
	robin.PushChanged(ctx, chat)
	p.down.Store(false)
	robin.Sync(ctx, "")
	if p.pushed(chat) != "aa 32 0" || tagOf(t, robin, chat) != tag {
		t.Fatalf("after being offline: %q", p.pushed(chat))
	}

	// An agent's choice is not the person's.
	must(robin.Bring(ctx, chat, "Scout", ""))
	must(robin.Wake(chat, "Scout", "nothing", 0))
	robin.PushChanged(ctx, "")
	if p.pushed(chat) == "" {
		t.Fatal("an agent's choice took the person's pushes away")
	}

	if v := must(robin.UnregisterPush(ctx)); v.Registered || v.Waiting != 0 || len(p.rows(`SELECT token FROM chat_push`)) != 0 {
		t.Fatalf("unregistered: %+v", v)
	}
}

// What an offline phone could not take back is taken back later.
func TestUnregisterPushOffline(t *testing.T) {
	p := pushPlace(t)
	robin, _, chat := p.two()
	must(robin.RegisterPush(ctx, phoneToken, "production"))
	p.down.Store(true)
	if v := must(robin.UnregisterPush(ctx)); v.Waiting != 1 {
		t.Fatalf("offline: %+v", v)
	}
	p.down.Store(false)
	robin.Sync(ctx, "")
	if p.pushed(chat) != "" {
		t.Fatalf("still registered: %q", p.pushed(chat))
	}
}

// A server without keys is never told where a phone is.
func TestPushAddressStaysHomeWithoutKeys(t *testing.T) {
	p := newPlace(t)
	robin, _, chat := p.two()
	p.account(robin, "robin")
	reqs := watchRequests(robin)
	if v := must(robin.RegisterPush(ctx, phoneToken, "production")); v.Unavailable != 1 || v.Chats != 0 {
		t.Fatalf("no keys: %+v", v)
	}
	if got := reqs.take("/push"); len(got) != 0 {
		t.Fatalf("told a server that cannot push: %v", got)
	}
	// Once it has keys, a listener registers by itself.
	p.enablePush()
	p.watch(robin)
	eventually(t, "registering with the new keys", func() bool { return p.pushed(chat) == "aa 32 0" })
	// The server has no key for an Xcode build.
	other := p.person("Kim")
	must(other.Start(ctx, "Kim's", "", "", ""))
	if v := must(other.RegisterPush(ctx, otherToken, "sandbox")); v.Unavailable != 1 {
		t.Fatalf("wrong environment: %+v", v)
	}
}

func TestPushThroughSigningInAndOut(t *testing.T) {
	p := pushPlace(t)
	robin, _, chat := p.two()
	must(robin.RegisterPush(ctx, phoneToken, "production"))
	p.account(robin, "robin")
	if p.pushed(chat) != "aa 32 0" || len(p.rows(`SELECT token FROM chat_push WHERE device_id=''`)) != 0 {
		t.Fatalf("after making an account: %q", p.pushed(chat))
	}
	if got := p.rows(`SELECT token FROM device_push`); len(got) != 1 {
		t.Fatalf("device address: %v", got)
	}

	// A second device signs in with its own address for the same chats.
	phone := p.person("")
	must(phone.RegisterPush(ctx, otherToken, "production"))
	must(phone.SignIn(ctx, SignInOptions{Username: "robin", Password: "pw", Server: p.url, DeviceName: "Phone"}))
	if p.pushed(chat) != "aa 32 0, bb 32 0" || len(p.rows(`SELECT token FROM device_push`)) != 2 {
		t.Fatalf("two devices: %q", p.pushed(chat))
	}
	must(phone.SignOut(ctx))
	if p.pushed(chat) != "aa 32 0" || len(p.rows(`SELECT token FROM device_push`)) != 1 {
		t.Fatalf("after signing out: %q", p.pushed(chat))
	}
	must(phone.SignIn(ctx, SignInOptions{Username: "robin", Password: "pw", Server: p.url, DeviceName: "Phone"}))
	if p.pushed(chat) != "aa 32 0, bb 32 0" {
		t.Fatalf("signed in again: %q", p.pushed(chat))
	}
}

// Signing out takes the address back from servers that know no account too.
func TestSigningOutStopsPushesElsewhere(t *testing.T) {
	home, away := pushPlace(t), pushPlace(t)
	robin := home.person("Robin")
	home.account(robin, "robin")
	chat := must(robin.Start(ctx, "Away", "", "", away.url)).ID
	must(robin.RegisterPush(ctx, phoneToken, "production"))
	if away.pushed(chat) != "aa 32 0" {
		t.Fatalf("away: %q", away.pushed(chat))
	}
	must(robin.SignOut(ctx))
	if away.pushed(chat) != "" {
		t.Fatal("the other server still pushes to a signed out phone")
	}
}

func TestPushWake(t *testing.T) {
	p := pushPlace(t)
	robin, sam, chat := p.two()
	second := must(robin.Start(ctx, "Second", "", "", "")).ID
	p.account(robin, "robin")
	must(robin.RegisterPush(ctx, phoneToken, "production"))
	tag := tagOf(t, robin, chat)
	reqs := watchRequests(robin)

	if _, err := robin.PushWake(ctx, "nope"); code(err) != "bad_tag" {
		t.Fatalf("a bad tag: %v", err)
	}
	if v := must(robin.PushWake(ctx, strings.Repeat("0", 32))); v.Found || v.ShouldNotify {
		t.Fatalf("an unknown tag: %+v", v)
	}

	must(sam.Send(ctx, chat, "", "the hairpin is fixed", ""))
	reqs.take("")
	began := time.Now()
	v := must(robin.PushWake(ctx, tag))
	if !v.Found || v.Chat != chat || v.Title != "Tiny Kart" || !v.ShouldNotify || v.AlreadyRead || v.UnreadTotal != 1 || v.Wake == nil || texts(v.Wake.Messages) != "the hairpin is fixed" {
		t.Fatalf("a message: %+v", v)
	}
	if took := time.Since(began); took > time.Second {
		t.Fatalf("it waited %v for more", took)
	}
	if got := reqs.take(second); len(got) != 0 {
		t.Fatalf("fetched another chat: %v", got)
	}
	// Each message notifies once, also for a listener.
	if v := must(robin.PushWake(ctx, tag)); v.ShouldNotify || v.AlreadyRead || v.UnreadTotal != 1 {
		t.Fatalf("the same push again: %+v", v)
	}

	// What the person did not ask about arrives without a sound.
	must(robin.Wake(chat, "", "mentions", 0))
	must(sam.Send(ctx, chat, "", "lunch?", ""))
	if v := must(robin.PushWake(ctx, tag)); v.ShouldNotify || v.AlreadyRead || v.UnreadTotal != 2 {
		t.Fatalf("not a mention: %+v", v)
	}
	must(sam.Send(ctx, chat, "", "@Robin lunch?", ""))
	if v := must(robin.PushWake(ctx, tag)); !v.ShouldNotify || !strings.Contains(texts(v.Wake.Messages), "@Robin lunch?") {
		t.Fatalf("a mention: %+v", v)
	}

	// Read before the push was looked at.
	must(robin.Wake(chat, "", "everything", 0))
	must(sam.Send(ctx, chat, "", "never mind", ""))
	must(robin.CatchUp(ctx, chat, "", false, 0))
	if v := must(robin.PushWake(ctx, tag)); v.ShouldNotify || !v.AlreadyRead || v.UnreadTotal != 0 {
		t.Fatalf("already read: %+v", v)
	}

	// Out of reach there is something, but nobody knows what.
	must(sam.Send(ctx, chat, "", "are you there", ""))
	p.down.Store(true)
	if v := must(robin.PushWake(ctx, tag)); !v.Offline || !v.ShouldNotify || v.Wake != nil || v.Title != "Tiny Kart" {
		t.Fatalf("offline: %+v", v)
	}
	p.down.Store(false)
	if v := must(robin.PushWake(ctx, tag)); !v.ShouldNotify || texts(v.Wake.Messages) != "are you there" {
		t.Fatalf("back online: %+v", v)
	}
}

// A phone in a pocket hears of a chat someone started with its person, though it
// has told the server nothing about that chat, and muted the group's first one.
func TestAPushForANewChat(t *testing.T) {
	p := pushPlace(t)
	general, all := p.meet("Robin", "Sam", "Lee")
	robin, sam, lee := all[0], all[1], all[2]
	must(robin.StartIn(ctx, general, Starting{Title: "Sound"}))
	must(sam.RegisterPush(ctx, phoneToken, "production"))
	must(sam.Wake(general, "", "nothing", 0))
	sam.Sync(ctx, "")
	tag := tagOf(t, sam, general)

	with := must(robin.StartIn(ctx, general, Starting{With: []string{"Sam"}})).ID
	must(robin.Send(ctx, with, "", "Lunch?", ""))
	must(robin.Send(ctx, general, "", "Lunch, all of you?", ""))
	v := must(sam.PushWake(ctx, tag))
	if v.Chat != with || v.Title != "Robin" || v.Group != "Tiny Kart" || !v.ShouldNotify || v.Wake == nil || texts(v.Wake.Messages) != "Lunch?" {
		t.Fatalf("a new chat: %+v", v)
	}
	// From here on that chat has a tag of its own.
	if p.pushed(with) != "aa 32 0" || tagOf(t, sam, with) == tag {
		t.Fatalf("not registered: %q", p.pushed(with))
	}
	if v := must(sam.PushWake(ctx, tag)); v.Chat != general || v.ShouldNotify {
		t.Fatalf("the same push again: %+v", v)
	}
	// Lee is not in it, so nothing says so to them.
	must(lee.RegisterPush(ctx, otherToken, "production"))
	must(robin.Send(ctx, with, "", "At one", ""))
	if v := must(lee.PushWake(ctx, tagOf(t, lee, general))); v.Chat != general || v.Wake != nil && texts(v.Wake.Messages) != "Lunch, all of you?" {
		t.Fatalf("Lee: %+v", v)
	}
}

// The server forgets where to push to when someone leaves a chat, so a phone
// that is back in it says so again.
func TestPushesFromAChatSomeoneCameBackTo(t *testing.T) {
	p := pushPlace(t)
	general, all := p.meet("Robin", "Sam")
	robin, sam := all[0], all[1]
	must(sam.RegisterPush(ctx, phoneToken, "production"))
	open := must(robin.StartIn(ctx, general, Starting{Title: "Sound"})).ID
	unlisted := must(robin.StartIn(ctx, general, Starting{Title: "Surprise", Unlisted: true, With: []string{"Sam"}})).ID
	sam.Sync(ctx, "")
	enter := func() { must(sam.Enter(ctx, open, "")) }
	enter()
	back := map[string]func(){open: enter, unlisted: func() { must(robin.Add(ctx, unlisted, []string{"Sam"}, false)) }}
	for chat, comeBack := range back {
		sam.Sync(ctx, "")
		if p.pushed(chat) == "" {
			t.Fatal("not registered to begin with")
		}
		must(sam.Leave(ctx, chat))
		if got := p.pushed(chat); got != "" {
			t.Fatalf("still registered after leaving: %q", got)
		}
		robin.Sync(ctx, "")
		comeBack()
		sam.Sync(ctx, "")
		if p.pushed(chat) == "" {
			t.Error("not registered after coming back")
			continue
		}
		must(robin.Send(ctx, chat, "", "@Sam, there you are", ""))
		if v := must(sam.PushWake(ctx, tagOf(t, sam, chat))); v.Chat != chat || !v.ShouldNotify {
			t.Errorf("a push after coming back: %+v", v)
		}
	}
}

func TestPushWakeOnARemovedDevice(t *testing.T) {
	p := pushPlace(t)
	robin, _, chat := p.two()
	p.account(robin, "robin")
	phone := p.signIn("robin")
	must(phone.RegisterPush(ctx, otherToken, "production"))
	tag := tagOf(t, phone, chat)
	must(robin.RemoveDevice(ctx, RemoveDeviceOptions{DeviceID: phone.Account().DeviceID, Password: "pw"}))
	if p.pushed(chat) != "" {
		t.Fatalf("a removed device still has an address: %q", p.pushed(chat))
	}
	if v := must(phone.PushWake(ctx, tag)); !v.DeviceRemoved || v.ShouldNotify || v.Wake != nil {
		t.Fatalf("removed: %+v", v)
	}
	if n := len(must(phone.Store.Chats())); n != 0 {
		t.Fatalf("%d chats are still on the removed device", n)
	}
}

func TestReadOnOneDeviceGoneOnTheOthers(t *testing.T) {
	p := pushPlace(t)
	robin, sam, chat := p.two()
	p.account(robin, "robin")
	phone := p.signIn("robin")
	must(robin.Bring(ctx, chat, "Scout", ""))
	must(sam.Send(ctx, chat, "", "one", ""))
	must(sam.Send(ctx, chat, "", "two", ""))
	robin.Sync(ctx, "")
	phone.Sync(ctx, "")

	// An agent's reading is its own.
	must(robin.CatchUp(ctx, chat, "Scout", false, 0))
	if v := must(robin.PublishReadMark(ctx)); v.Published {
		t.Fatal("published an agent's reading")
	}
	must(robin.CatchUp(ctx, chat, "", false, 0))
	if v := must(robin.PublishReadMark(ctx)); !v.Published || v.UnreadTotal != 0 {
		t.Fatalf("publish: %+v", v)
	}
	if v := must(robin.PublishReadMark(ctx)); v.Published {
		t.Fatal("published the same thing twice")
	}
	if got := p.rows(`SELECT hex(marker) FROM read_marks`); len(got) != 1 || strings.Contains(got[0], fmt.Sprintf("%X", chat)) {
		t.Fatal("the server can see which chats were read")
	}

	agentAt := func() string {
		var at string
		phone.Store.View(func(tx *sql.Tx) error { at = fmt.Sprint(ownMarks(tx, chat)["Scout"]); return nil })
		return at
	}
	before := agentAt()
	for range 2 { // the second time too, for a push that got lost
		v := must(phone.SyncReadMarks(ctx))
		if len(v.ChatsRead) != 1 || v.ChatsRead[0].Chat != chat || v.ChatsRead[0].Unread != 0 || v.ChatsRead[0].ReadTo == 0 || v.UnreadTotal != 0 {
			t.Fatalf("read marks: %+v", v)
		}
	}
	if agentAt() != before {
		t.Fatal("an agent's marker moved")
	}
	// Being told is not reading, so two devices never answer each other.
	if v := must(phone.PublishReadMark(ctx)); v.Published {
		t.Fatal("passed on what it was told")
	}

	// Positions from another life of the server mean nothing here.
	must(sam.Send(ctx, chat, "", "three", ""))
	phone.Sync(ctx, "")
	robin.Sync(ctx, "")
	must(robin.CatchUp(ctx, chat, "", false, 0))
	must(robin.PublishReadMark(ctx))
	phone.Store.Update(func(tx *sql.Tx) error { _, err := tx.Exec(`UPDATE chats SET epoch='elsewhere'`); return err })
	if v := must(phone.SyncReadMarks(ctx)); len(v.ChatsRead) != 0 || v.UnreadTotal != 1 {
		t.Fatalf("another epoch: %+v", v)
	}
	if _, err := sam.SyncReadMarks(ctx); err == nil {
		t.Fatal("read marks without an account")
	}
}

// A listener tells the other devices by itself, once, and reading in several
// chats makes one write.
func TestListeningPublishesWhatWasRead(t *testing.T) {
	p := pushPlace(t)
	robin, sam, chat := p.two()
	p.account(robin, "robin")
	phone := p.signIn("robin")
	second := must(robin.Start(ctx, "Second", "", "", "")).ID
	must(sam.Join(ctx, p.invite(robin, second, "all"), "", "", ""))
	reqs := watchRequests(robin)
	p.watch(robin)
	must(sam.Send(ctx, chat, "", "one", ""))
	must(sam.Send(ctx, second, "", "two", ""))
	app := p.process(p.dirs[robin], "")
	app.Sync(ctx, "")
	app.Local = true
	must(app.CatchUp(ctx, chat, "", false, 0))
	must(app.CatchUp(ctx, second, "", false, 0))
	eventually(t, "the mark arriving", func() bool { return len(p.rows(`SELECT device_id FROM read_marks`)) == 1 })
	phone.Sync(ctx, "")
	if v := must(phone.SyncReadMarks(ctx)); len(v.ChatsRead) != 2 || v.UnreadTotal != 0 {
		t.Fatalf("read marks: %+v", v)
	}
	if got := reqs.take("/read-mark"); len(got) != 1 {
		t.Fatalf("writes: %v", got)
	}
}

func TestReadMarkStaysWithinTheLimit(t *testing.T) {
	p := pushPlace(t)
	robin := p.person("Robin")
	p.account(robin, "robin")
	chat := must(robin.Start(ctx, "Busy", "", "", "")).ID
	robin.Store.Update(func(tx *sql.Tx) error {
		tx.Exec(`UPDATE chats SET epoch='e'`)
		var cols []string
		rows, err := tx.Query(`SELECT name FROM pragma_table_info('chats') WHERE name<>'id'`)
		if err != nil {
			return err
		}
		for rows.Next() {
			var s string
			rows.Scan(&s)
			cols = append(cols, s)
		}
		rows.Close()
		list := strings.Join(cols, ",")
		for i := range 40 {
			id := fmt.Sprintf("%032x", i+1)
			if _, err := tx.Exec(`INSERT INTO chats(id,`+list+`) SELECT ?,`+list+` FROM chats WHERE id=?`, id, chat); err != nil {
				return err
			}
			for j := range 150 {
				tx.Exec(`INSERT INTO thread_markers(chat, member, thread, pos) VALUES(?,'',?,?)`, id, fmt.Sprintf("%032x", j), j+1)
			}
		}
		_, err = tx.Exec(`INSERT INTO config VALUES(?,'1')`, readGenConfig)
		return err
	})
	if plain := must(robin.ownReadMark()); len(plain) > readMarkPlain || len(plain) < readMarkPlain/2 {
		t.Fatalf("%d bytes", len(plain))
	}
	acc := robin.loadAccount()
	if sealed := must(proto.SealReadMark(acc.VaultKey, acc.AccountID, acc.DeviceID, must(robin.ownReadMark()))); len(sealed) > server.ReadMarkBytes {
		t.Fatalf("sealed: %d bytes", len(sealed))
	}
	if v := must(robin.PublishReadMark(ctx)); !v.Published {
		t.Fatal("the server would not take it")
	}
}

// A phone answers from its notification: the words go once, whatever happens
// to the app, and what they answer is read.
func TestAnsweringFromANotification(t *testing.T) {
	p := pushPlace(t)
	robin, sam, chat := p.two()
	must(robin.RegisterPush(ctx, phoneToken, "production"))
	tag := tagOf(t, robin, chat)
	first := must(sam.Send(ctx, chat, "", "the hairpin is fixed", ""))
	aside := must(sam.Send(ctx, chat, "", "and the bridge", first.ID))
	last := must(sam.Send(ctx, chat, "", "play a round?", ""))
	if v := must(robin.PushWake(ctx, tag)); v.UnreadTotal != 3 {
		t.Fatalf("before: %+v", v)
	}

	// Offline it waits, and is there once however often it is asked for. The
	// extension may be using the profile at the same moment.
	p.down.Store(true)
	answer := Extra{ID: strings.Repeat("ab", 16), Seen: last.ID}
	extension := p.process(p.dirs[robin], "")
	var both sync.WaitGroup
	for _, c := range []*Client{robin, extension} {
		both.Go(func() {
			if m, err := c.SendWith(ctx, chat, "", "in five minutes", answer); err != nil || !m.Pending || m.ID != answer.ID {
				t.Errorf("waiting: %+v %v", m, err)
			}
		})
	}
	both.Go(func() { must(extension.PushWake(ctx, tag)) })
	both.Wait()
	// The chat is read. The reply in a thread still isn't.
	if v := must(robin.Chat(chat)); v.Unread != 1 || v.Pending != 1 {
		t.Fatalf("after answering in the chat: %d unread, %d waiting", v.Unread, v.Pending)
	}
	p.down.Store(false)
	// The next push for the chat takes it along.
	must(extension.PushWake(ctx, tag))
	if m := must(robin.SendWith(ctx, chat, "", "in five minutes", answer)); m.Pending || m.Pos == 0 {
		t.Fatalf("gone: %+v", m)
	}

	must(robin.SendWith(ctx, chat, "", "looks good", Extra{Reply: first.ID, Seen: aside.ID}))
	if v := must(robin.Chat(chat)); v.Unread != 0 {
		t.Fatalf("after answering in the thread: %d unread", v.Unread)
	}
	// An ID that is not here is no reason to refuse the words.
	must(robin.SendWith(ctx, chat, "", "bye", Extra{Seen: strings.Repeat("0", 32)}))
	sam.Sync(ctx, chat)
	if got := texts(must(sam.Messages(chat, 0, 0, ""))); got != "the hairpin is fixed | play a round? | in five minutes | bye" {
		t.Fatalf("Sam sees %s", got)
	}
}

func TestDeletedMessageBackgroundPush(t *testing.T) {
	p := pushPlace(t)
	robin, sam, chat := p.two()
	must(robin.RegisterPush(ctx, phoneToken, "production"))
	tag := tagOf(t, robin, chat)

	first := must(sam.Send(ctx, chat, "", "the hairpin is wrong", ""))
	second := must(sam.Send(ctx, chat, "", "the chicane is fine", ""))
	if v := must(robin.PushWake(ctx, tag)); !v.ShouldNotify || v.UnreadTotal != 2 {
		t.Fatalf("initial wake: %+v", v)
	}

	// Deleting the first message clears its words and lowers the badge, without
	// claiming a newer message that has not alerted yet.
	must(sam.Delete(ctx, chat, "", first.ID))
	third := must(sam.Send(ctx, chat, "", "turn four looks good", ""))
	v := must(robin.PushBackground(ctx, tag))
	if !v.Found || v.Chat != chat || v.ShouldNotify || v.Wake != nil || v.AlreadyRead || v.UnreadTotal != 2 || len(v.Deleted) != 1 || v.Deleted[0] != first.ID {
		t.Fatalf("background wake: %+v", v)
	}
	if strings.Contains(remembers(robin, chat), "hairpin") {
		t.Fatal("Robin kept the deleted words")
	}
	// The alert push for the third message still notifies, and never brings back the first.
	if w := must(robin.PushWake(ctx, tag)); !w.ShouldNotify || w.Wake == nil || texts(w.Wake.Messages) != "turn four looks good" {
		t.Fatalf("alert wake after background: %+v", w)
	}

	// Deleting the rest leaves nothing unread and never notifies again.
	must(sam.Delete(ctx, chat, "", second.ID))
	must(sam.Delete(ctx, chat, "", third.ID))
	v = must(robin.PushBackground(ctx, tag))
	if !v.Found || v.ShouldNotify || v.Wake != nil || !v.AlreadyRead || v.UnreadTotal != 0 || len(v.Deleted) != 3 {
		t.Fatalf("all deleted: %+v", v)
	}
	for _, words := range []string{"hairpin", "chicane", "turn four"} {
		if strings.Contains(remembers(robin, chat), words) {
			t.Fatalf("Robin kept %q", words)
		}
	}
	if w := must(robin.PushWake(ctx, tag)); w.ShouldNotify || w.Wake != nil || !w.AlreadyRead || w.UnreadTotal != 0 {
		t.Fatalf("later wake after all deleted: %+v", w)
	}

	// Offline, a background push stays silent and says it was offline.
	p.down.Store(true)
	if v := must(robin.PushBackground(ctx, tag)); !v.Offline || v.ShouldNotify || v.Wake != nil {
		t.Fatalf("offline background wake: %+v", v)
	}
}

func (p *place) enableFCM() {
	p.t.Helper()
	private := must(rsa.GenerateKey(rand.Reader, 2048))
	text := pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: must(x509.MarshalPKCS8PrivateKey(private))})
	sa, _ := json.Marshal(map[string]string{
		"type":           "service_account",
		"project_id":     "tiny-kart",
		"private_key_id": "test-key",
		"private_key":    string(text),
		"client_email":   "hilltop@tiny-kart.iam.gserviceaccount.com",
	})
	path := filepath.Join(p.t.TempDir(), "fcm.json")
	if err := os.WriteFile(path, sa, 0600); err != nil {
		p.t.Fatal(err)
	}
	p.t.Setenv(server.EnvFCMKey, path)
	p.s.EnableFCM(must(server.FCMFromEnv()))
	p.s.Push.Coalesce = time.Hour
}

func TestAndroidPushRegistrationAndCompatibility(t *testing.T) {
	// An Apple-only server (like one from before Android push) is never given
	// an Android address.
	p := pushPlace(t)
	robin, _, chat := p.two()
	androidToken := "dK3xAbC123:APA91bE-fG_hI0123456789MixedCase"
	if _, err := robin.RegisterPush(ctx, "bad token with spaces", "android"); code(err) != "bad_token" {
		t.Fatalf("bad android token: %v", err)
	}
	reqs := watchRequests(robin)
	if v := must(robin.RegisterPush(ctx, androidToken, "android")); !v.Registered || v.Environment != "android" || v.Unavailable != 1 || v.Chats != 0 {
		t.Fatalf("apple-only server: %+v", v)
	}
	if got := reqs.take("/push"); len(got) != 0 {
		t.Fatalf("sent android token to server without android push: %v", got)
	}

	// Once the server enables FCM, the Android token is registered with its exact case.
	p.enableFCM()
	robin.forgetPushesTo(p.url)
	if v := must(robin.SyncPush(ctx)); v.Chats != 1 || v.Unavailable != 0 {
		t.Fatalf("with fcm enabled: %+v", v)
	}
	got := p.rows(`SELECT token||' '||environment FROM chat_push WHERE chat=?`, chat)
	if len(got) != 1 || got[0] != androidToken+" android" {
		t.Fatalf("stored android push: %v", got)
	}
}
