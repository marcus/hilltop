package client

import (
	"context"
	"database/sql"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"testing"

	"github.com/marcus/hilltop/internal/meet/proto"
	"github.com/marcus/hilltop/internal/meet/server"
)

// events is a listener that keeps what it says of invitations and the account.
type events struct {
	mu   sync.Mutex
	list []string
}

func (p *place) hears(c *Client) *events {
	p.t.Helper()
	e := &events{}
	lctx, cancel := context.WithCancel(ctx)
	done, ready := make(chan struct{}), make(chan struct{})
	go func() {
		defer close(done)
		c.Listen(lctx, ListenOptions{}, func(ev Event) error {
			e.mu.Lock()
			defer e.mu.Unlock()
			switch {
			case ev.Type == "connection" && *ev.Online:
				close(ready)
			case ev.Invitation != nil:
				e.list = append(e.list, ev.Invitation.From+">"+ev.Invitation.Group+ev.Invitation.State)
			case ev.Account != nil:
				e.list = append(e.list, fmt.Sprintf("open=%v ask=%v", ev.Account.OpenToInvitations, ev.Account.AskInvitations))
			}
			return nil
		})
	}()
	<-ready
	p.t.Cleanup(func() { cancel(); <-done })
	return e
}

func (e *events) are(t *testing.T, want ...string) {
	t.Helper()
	eventually(t, fmt.Sprintf("hearing %q", want), func() bool {
		e.mu.Lock()
		defer e.mu.Unlock()
		return slices.Equal(e.list, want)
	})
}

// asks is what waits for an answer, as an app would show it.
func asks(c *Client) string {
	var out []string
	for _, i := range must(c.Invitations(ctx)) {
		out = append(out, i.From+" ("+i.Username+") to "+i.Group)
	}
	return strings.Join(out, ", ")
}

// twoAccounts are Robin, with a chat, and Sam on a Mac and a phone.
func (p *place) twoAccounts() (robin, mac, phone *Client, chat string) {
	p.t.Helper()
	robin, mac = p.person("Robin"), p.person("Sam")
	p.account(robin, "robin")
	p.account(mac, "sam")
	phone = p.signIn("sam")
	return robin, mac, phone, must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
}

func (p *place) sent(c *Client, chat, username string) {
	p.t.Helper()
	if v, err := c.InviteUser(ctx, chat, username, ""); err != nil || *v != (SentInvitation{username, "sent"}) {
		p.t.Fatalf("inviting %s: %+v %v", username, v, err)
	}
}

func TestInviteByUsername(t *testing.T) {
	p := newPlace(t)
	robin, mac, phone, chat := p.twoAccounts()
	must(robin.Send(ctx, chat, "", "Before Sam.", ""))
	if v := mac.Account(); !v.OpenToInvitations || v.AskInvitations {
		t.Fatalf("a new account: %+v", v)
	}
	onMac, onPhone := p.hears(mac), p.hears(phone)
	if v := must(robin.Lookup(ctx, " Sam ")); v.Username != "sam" || !v.Found {
		t.Fatalf("looking for Sam: %+v", v)
	}
	p.sent(robin, chat, "sam")
	p.sent(robin, chat, "sam") // again, which is the same invitation
	onMac.are(t, "Robin>Tiny Kart")
	onPhone.are(t, "Robin>Tiny Kart")
	expect(t, "on the phone", asks(phone), "Robin (robin) to Tiny Kart")
	if ls := must(robin.Links(chat)); len(ls) != 1 || ls[0].ForUsername != "sam" {
		t.Fatalf("Robin's links: %+v", ls)
	}

	// The server has none of what is in it.
	raw := string(p.serverFiles())
	for _, secret := range []string{"Tiny Kart", "Before Sam"} {
		if strings.Contains(raw, secret) {
			t.Errorf("the server can read %q", secret)
		}
	}

	v := must(phone.Accept(ctx, must(phone.Invitations(ctx))[0].ID, "", ""))
	if v.ID != chat || v.Title != "Tiny Kart" || len(v.Members) != 2 {
		t.Fatalf("joined: %+v", v)
	}
	onMac.are(t, "Robin>Tiny Kart", ">gone")
	onPhone.are(t, "Robin>Tiny Kart", ">gone")
	eventually(t, "Sam's Mac being in the chat too", func() bool { ch, err := mac.Store.Chat(chat); return err == nil && ch.State == Active })
	expect(t, "history", reads(phone, chat), "") // from now on, as with a link
	if _, err := robin.InviteUser(ctx, chat, "sam", ""); code(err) != "already_in" {
		t.Errorf("inviting someone who is there: %v", err)
	}
	if _, err := robin.InviteUser(ctx, chat, "robin", ""); code(err) != "already_in" {
		t.Errorf("inviting oneself: %v", err)
	}
}

// Ignoring tells nobody, holds for the whole group, and ends with a link.
func TestIgnoreAnInvitation(t *testing.T) {
	p := newPlace(t)
	robin, mac, phone, chat := p.twoAccounts()
	lee := p.person("Lee")
	p.account(lee, "lee")
	must(lee.Join(ctx, p.invite(robin, chat, "now"), "", "", ""))
	p.sent(robin, chat, "sam")
	onMac := p.hears(mac)
	onMac.are(t, "Robin>Tiny Kart")
	before := fmt.Sprint(must(robin.Links(chat)))
	id := must(phone.Invitations(ctx))[0].ID
	if err := phone.Ignore(ctx, id); err != nil {
		t.Fatal(err)
	}
	onMac.are(t, "Robin>Tiny Kart", ">gone")
	robin.Sync(ctx, "")
	expect(t, "what Robin sees", fmt.Sprint(must(robin.Links(chat))), before)
	p.sent(robin, chat, "sam")
	p.sent(lee, chat, "sam")
	expect(t, "after ignoring", asks(phone), "")
	if _, err := phone.Accept(ctx, id, "", ""); code(err) != "no_invitation" {
		t.Errorf("accepting it after all: %v", err)
	}
	other := must(robin.Start(ctx, "Sprites", "", "", "")).ID
	p.sent(robin, other, "sam")
	expect(t, "another chat", asks(phone), "Robin (robin) to Sprites")
	// A link is the way back in, and then all is as if nothing had been ignored.
	must(phone.Join(ctx, p.invite(robin, chat, "now"), "", "", ""))
	must(phone.Leave(ctx, chat))
	p.sent(lee, chat, "sam")
	expect(t, "after coming and going", asks(phone), "Robin (robin) to Sprites, Lee (lee) to Tiny Kart")
}

// Nobody by that name and not open to invitations can't be told apart.
func TestOneAnswerForNobodyAndClosed(t *testing.T) {
	p := newPlace(t)
	robin, mac, phone, chat := p.twoAccounts()
	onPhone := p.hears(phone)
	if v := must(mac.OpenToInvitations(ctx, false)); v.OpenToInvitations || v.AskInvitations {
		t.Fatalf("closed: %+v", v)
	}
	onPhone.are(t, "open=false ask=false")
	must(mac.Join(ctx, p.invite(robin, chat, "now"), "", "", "")) // and it isn't told of Sam that they are here
	ask := func(path, name string) string {
		req := must(http.NewRequest("POST", p.url+path, strings.NewReader(`{"username":"`+name+`","chat":"`+chat+`","id":"`+strings.Repeat("ab", 16)+`","box":"AAAA"}`)))
		req.Header.Set("Authorization", "Bearer "+robin.chatBearer(must(robin.Store.Chat(chat))))
		res := must(http.DefaultClient.Do(req))
		defer res.Body.Close()
		return fmt.Sprint(res.StatusCode, string(must(io.ReadAll(res.Body))))
	}
	for _, path := range []string{"/v1/usernames/find", "/v1/chats/" + chat + "/invitations"} {
		closed, nobody := ask(path, "sam"), ask(path, "samuel")
		if closed != nobody || !strings.Contains(closed, "no_user") {
			t.Errorf("%s: closed %q, nobody %q", path, closed, nobody)
		}
	}
	if v := must(robin.Lookup(ctx, "sam")); v.Found {
		t.Error("a closed account was found")
	}
	if _, err := robin.InviteUser(ctx, chat, "sam", ""); code(err) != "no_user" || len(must(robin.Links(chat))) != 1 {
		t.Errorf("inviting: %v, links %+v", err, must(robin.Links(chat)))
	}
	must(phone.OpenToInvitations(ctx, true))
	if v := must(robin.Lookup(ctx, "sam")); !v.Found {
		t.Error("an account that opened again wasn't found")
	}
	// Every answer counts alike, and then there is only one.
	for range server.UsernamesPerHour {
		robin.Lookup(ctx, "samuel")
	}
	for _, name := range []string{"sam", "samuel"} {
		if _, err := robin.Lookup(ctx, name); code(err) != proto.ErrLimited {
			t.Errorf("past the limit, %s: %v", name, err)
		}
	}
	if !must(phone.Lookup(ctx, "robin")).Found {
		t.Error("someone else's limit counted for Sam")
	}
}

func TestInvitationNeedsAccountsHere(t *testing.T) {
	p, away := newPlace(t), newPlace(t)
	robin, _, _, chat := p.twoAccounts()
	kit := p.person("Kit")
	theirs := must(kit.Start(ctx, "Sprites", "", "", "")).ID
	if _, err := kit.InviteUser(ctx, theirs, "sam", ""); code(err) != "needs_account" {
		t.Errorf("without an account: %v", err)
	}
	if _, err := kit.Lookup(ctx, "sam"); code(err) != "needs_account" {
		t.Errorf("looking without an account: %v", err)
	}
	far := must(robin.Join(ctx, away.invite(func() *Client { kit.UseServer(away.url); return kit }(), must(kit.Start(ctx, "Far", "", "", "")).ID, "now"), "", "", "")).ID
	if _, err := robin.InviteUser(ctx, far, "sam", ""); code(err) != "needs_account" || !strings.Contains(err.Error(), "another server") {
		t.Errorf("a chat on another server: %v", err)
	}
	p.down.Store(true)
	if _, err := robin.InviteUser(ctx, chat, "sam", ""); code(err) != "offline" {
		t.Errorf("offline: %v", err)
	}
	p.down.Store(false)
}

// An invitation lives as long as its link, however that ends, and nothing
// stays behind of an account that is gone.
func TestInvitationsEnd(t *testing.T) {
	p := newPlace(t)
	robin, mac, phone, chat := p.twoAccounts()
	onMac := p.hears(mac)
	p.sent(robin, chat, "sam")
	onMac.are(t, "Robin>Tiny Kart")
	must(robin.Revoke(ctx, chat, must(robin.Links(chat))[0].ID))
	onMac.are(t, "Robin>Tiny Kart", ">gone")

	// The device it was sent from goes, and its links with it.
	studio := p.signIn("robin")
	p.sent(studio, chat, "sam")
	expect(t, "from the studio", asks(phone), "Robin (robin) to Tiny Kart")
	must(robin.RemoveDevice(ctx, RemoveDeviceOptions{DeviceID: studio.Account().DeviceID, Password: "pw", NewPassword: "pw2", KDF: &fastKDF}))
	expect(t, "without the studio", asks(phone), "")

	// A new password changes nothing for whoever invites or is invited.
	if err := mac.ChangePassword(ctx, "pw", "pw3", &fastKDF); err != nil {
		t.Fatal(err)
	}
	p.sent(robin, chat, "sam")
	v := must(phone.Accept(ctx, must(phone.Invitations(ctx))[0].ID[:8], "", ""))
	expect(t, "joined with", v.ID, chat)
	must(phone.Leave(ctx, chat))

	other := must(robin.Start(ctx, "Sprites", "", "", "")).ID
	p.sent(robin, other, "sam")
	if err := phone.Ignore(ctx, must(phone.Invitations(ctx))[0].ID); err != nil {
		t.Fatal(err)
	}
	p.sent(robin, chat, "sam")
	left := func() string {
		return strings.Join(p.rows(`SELECT (SELECT COUNT(*) FROM invitations)||' '||(SELECT COUNT(*) FROM ignored)`), "")
	}
	expect(t, "kept", left(), "1 1")
	if err := mac.DeleteAccount(ctx, "pw3"); err != nil {
		t.Fatal(err)
	}
	expect(t, "kept of a deleted account", left(), "0 0")
	if _, err := robin.InviteUser(ctx, chat, "sam", ""); code(err) != "no_user" {
		t.Errorf("a deleted account: %v", err)
	}
	// Nor of whoever invited.
	kit := p.person("Kit")
	p.account(kit, "kit")
	p.sent(robin, chat, "kit")
	if err := robin.DeleteAccount(ctx, "pw2"); err != nil {
		t.Fatal(err)
	}
	expect(t, "from a deleted account", left()+asks(kit), "0 0")
}

func TestInvitationsAfterARestore(t *testing.T) {
	p := newPlace(t)
	robin, mac, _, chat := p.twoAccounts()
	p.sent(robin, chat, "sam")
	snap := p.snapshot()
	other := must(robin.Start(ctx, "Sprites", "", "", "")).ID
	p.sent(robin, other, "sam")
	expect(t, "before", asks(mac), "Robin (robin) to Tiny Kart, Robin (robin) to Sprites")
	p.restore(snap)
	onMac := p.hears(mac)
	onMac.are(t, ">gone", ">gone")
	syncAll(robin, mac)
	p.sent(robin, chat, "sam")
	onMac.are(t, ">gone", ">gone", "Robin>Tiny Kart")
}

// In a group, the invitation is to the group, and to the chat it was made in.
func TestInviteByUsernameToAGroup(t *testing.T) {
	p := newPlace(t)
	robin, mac, _, first := p.twoAccounts()
	sound := must(robin.StartIn(ctx, first, Starting{Title: "Sound"})).ID
	p.sent(robin, sound, "sam")
	expect(t, "asked to", asks(mac), "Robin (robin) to Tiny Kart")
	v := must(mac.Accept(ctx, must(mac.Invitations(ctx))[0].ID, "", ""))
	if v.ID != first || v.Group == "" {
		t.Errorf("joined %+v", v)
	}
	if ch, err := mac.Store.Chat(sound); err != nil || ch.State != Active {
		t.Errorf("Sound: %+v %v", ch, err)
	}
	unlisted := must(robin.StartIn(ctx, first, Starting{Title: "Ideas", Unlisted: true, With: []string{"Sam"}})).ID
	if _, err := robin.InviteUser(ctx, unlisted, "kit", ""); code(err) != "unlisted" {
		t.Errorf("to an unlisted chat: %v", err)
	}
}

// Someone who had an account before this is asked once, and an app from before
// that makes one now leaves it like that too.
func TestAccountsFromBefore(t *testing.T) {
	p := newPlace(t)
	robin, mac, phone, chat := p.twoAccounts()
	db := must(sql.Open("sqlite", "file:"+filepath.Join(p.dir, "server.db")+"?_pragma=busy_timeout(5000)"))
	defer db.Close()
	must(db.Exec(`UPDATE accounts SET contact=NULL, contact_chosen=0, invitations_rev=1 WHERE username='sam'`))
	for _, c := range []*Client{mac, phone} {
		c.updateAccount(func(a *AccountState) error {
			a.InvitationsRev, a.OpenToInvitations, a.AskInvitations = 0, false, false
			return nil
		})
	}
	onMac, onPhone := p.hears(mac), p.hears(phone)
	onMac.are(t, "open=false ask=true")
	onPhone.are(t, "open=false ask=true")
	if _, err := robin.InviteUser(ctx, chat, "sam", ""); code(err) != "no_user" {
		t.Errorf("before Sam chose: %v", err)
	}
	must(phone.OpenToInvitations(ctx, true))
	onMac.are(t, "open=false ask=true", "open=true ask=false")
	p.sent(robin, chat, "sam")
	onPhone.are(t, "open=false ask=true", "open=true ask=false", "Robin>Tiny Kart")

	made := must(p.db.CreateAccount(proto.CreateAccountRequest{Username: "lee", Salt: make([]byte, 16), KDF: fastKDF.Encode(),
		Proof: strings.Repeat("ab", 32), WrappedVaultKey: make([]byte, 60)}, robin.now()))
	if v := must(p.db.Invitations(made.DeviceToken, robin.now())); v.Open || v.Chosen {
		t.Errorf("made by an older app: %+v", v)
	}
}

func TestInvitationsOnAnOldServer(t *testing.T) {
	p := newPlace(t)
	robin, mac, _, chat := p.twoAccounts()
	old := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/v1/health" {
			io.WriteString(w, `{"hilltop":"meeting-place","protocol":1,"accounts":1,"groups":1}`)
			return
		}
		if strings.Contains(r.URL.Path, "/invitations") || strings.Contains(r.URL.Path, "/usernames") {
			http.NotFound(w, r)
			return
		}
		(*p.handler.Load()).ServeHTTP(w, r)
	}))
	defer old.Close()
	for _, c := range []*Client{robin, mac} {
		c.Store.Update(func(tx *sql.Tx) error { tx.Exec(`UPDATE chats SET server=?`, old.URL); return nil })
		c.updateAccount(func(a *AccountState) error { a.HomeServer = old.URL; return nil })
		c.takes = map[string]proto.Health{}
	}
	if _, err := robin.InviteUser(ctx, chat, "sam", ""); code(err) != "old_server" {
		t.Errorf("inviting: %v", err)
	}
	if _, err := robin.Lookup(ctx, "sam"); code(err) != "old_server" {
		t.Errorf("looking: %v", err)
	}
	if _, err := mac.OpenToInvitations(ctx, true); code(err) != "old_server" {
		t.Errorf("opening: %v", err)
	}
	if v, err := mac.Invitations(ctx); err != nil || len(v) != 0 {
		t.Errorf("listing: %v %v", v, err)
	}
}

// The push says as little as one for a message, and the phone finds out the rest.
func TestInvitationPush(t *testing.T) {
	p := pushPlace(t)
	robin, _, phone, chat := p.twoAccounts()
	must(phone.RegisterPush(ctx, phoneToken, "production"))
	tag := phone.Store.Config(pushDeviceTagConfig)
	expect(t, "the server's tag for the phone", strings.Join(p.rows(`SELECT tag FROM device_push`), ","), tag)
	p.sent(robin, chat, "sam")
	v := must(phone.PushWake(ctx, tag))
	if !v.Found || !v.ShouldNotify || v.Chat != "" || len(v.Invitations) != 1 || v.Invitations[0].Group != "Tiny Kart" {
		t.Fatalf("the push: %+v", v)
	}
	if v := must(phone.PushWake(ctx, tag)); v.ShouldNotify || len(v.Invitations) != 0 {
		t.Errorf("the same push again: %+v", v)
	}
	p.down.Store(true)
	if v := must(phone.PushWake(ctx, tag)); !v.ShouldNotify || !v.Offline {
		t.Errorf("offline: %+v", v)
	}
	p.down.Store(false)
}
