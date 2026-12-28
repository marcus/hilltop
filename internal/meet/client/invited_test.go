package client

import (
	"database/sql"
	"errors"
	"net/http"
	"strings"
	"sync/atomic"
	"testing"

	"github.com/marcus/hilltop/internal/meet/proto"
)

// through passes a client's requests on, unless instead answers for one.
func through(c *Client, instead func(*http.Request, func() (*http.Response, error)) (*http.Response, error)) (undo func()) {
	was := c.HTTP.Transport
	c.HTTP.Transport = roundTripFunc(func(r *http.Request) (*http.Response, error) {
		return instead(r, func() (*http.Response, error) {
			if was != nil {
				return was.RoundTrip(r)
			}
			return http.DefaultTransport.RoundTrip(r)
		})
	})
	return func() { c.HTTP.Transport = was }
}

func names(c *Client, chat string) string {
	c.Sync(ctx, "")
	var out []string
	for _, m := range must(c.Members(chat)) {
		if m.State == "in" {
			out = append(out, m.Name)
		}
	}
	return strings.Join(out, ", ")
}

// The server seats Sam and the answer is lost, so Sam accepts again.
func TestAcceptAgainAfterALostAnswer(t *testing.T) {
	p := newPlace(t)
	robin, mac, phone, chat := p.twoAccounts()
	p.sent(robin, chat, "sam")
	id := must(phone.Invitations(ctx))[0].ID
	undo := through(phone, func(r *http.Request, on func() (*http.Response, error)) (*http.Response, error) {
		res, err := on()
		if err == nil && strings.HasSuffix(r.URL.Path, "/join") {
			res.Body.Close()
			return nil, errors.New("cut off")
		}
		return res, err
	})
	if _, err := phone.Accept(ctx, id, "", ""); code(err) != "offline" || strings.Contains(err.Error(), "link") {
		t.Fatalf("the answer that got lost: %v", err)
	}
	undo()
	expect(t, "still waiting on the phone", asks(phone), "Robin (robin) to Tiny Kart")
	if v := must(phone.Accept(ctx, id, "", "")); v.ID != chat || v.State != Active {
		t.Errorf("accepting again: %+v", v)
	}
	expect(t, "after that", asks(phone), "")
	expect(t, "Robin sees", names(robin, chat), "Robin, Sam")
	expect(t, "Sam's Mac sees", names(mac, chat), "Robin, Sam")
}

// A phone that hasn't heard yet has an invitation that is over.
func TestAnOldInvitationBringsNobodyInTwice(t *testing.T) {
	for _, how := range []string{"asked again with the history", "asked by Lee too", "ignored", "in by a link", "removed again"} {
		t.Run(how, func(t *testing.T) {
			p := newPlace(t)
			robin, mac, phone, chat := p.twoAccounts()
			p.sent(robin, chat, "sam")
			old := must(phone.Invitations(ctx))[0].ID
			want := "Robin, Sam"
			switch how {
			case "asked again with the history":
				must(robin.InviteUser(ctx, chat, "sam", "all"))
				must(mac.Accept(ctx, must(mac.Invitations(ctx))[0].ID, "", ""))
			case "asked by Lee too":
				lee := p.person("Lee")
				p.account(lee, "lee")
				must(lee.Join(ctx, p.invite(robin, chat, "now"), "", "", ""))
				p.sent(lee, chat, "sam")
				must(mac.Accept(ctx, must(mac.Invitations(ctx))[0].ID, "", ""))
				want = "Robin, Lee, Sam"
			case "ignored":
				if err := mac.Ignore(ctx, old); err != nil {
					t.Fatal(err)
				}
				want = "Robin"
			case "in by a link":
				must(mac.Join(ctx, p.invite(robin, chat, "now"), "", "", ""))
			case "removed again":
				must(mac.Join(ctx, p.invite(robin, chat, "now"), "", "", ""))
				robin.Sync(ctx, chat)
				must(robin.Remove(ctx, chat, "Sam"))
				want = "Robin"
			}
			if v, err := phone.Accept(ctx, old, "", ""); code(err) != "no_invitation" {
				t.Errorf("the old one: %+v %v", v, err)
			}
			expect(t, "in the chat", names(robin, chat), want)
			if how == "ignored" { // which nobody is told
				if ls := must(robin.Links(chat)); len(ls) != 1 || ls[0].State != "open" {
					t.Errorf("Robin's links: %+v", ls)
				}
			}
		})
	}
}

func TestIgnoringOneThatHasEndedCounts(t *testing.T) {
	p := newPlace(t)
	robin, mac, phone, chat := p.twoAccounts()
	p.sent(robin, chat, "sam")
	id := must(phone.Invitations(ctx))[0].ID
	must(robin.Revoke(ctx, chat, must(robin.Links(chat))[0].ID))
	if err := phone.Ignore(ctx, id); err != nil {
		t.Fatal(err)
	}
	p.sent(robin, chat, "sam")
	expect(t, "asked again", asks(phone), "")
	// One that was answered with yes on another device isn't ignored.
	other := must(robin.Start(ctx, "Sprites", "", "", "")).ID
	p.sent(robin, other, "sam")
	id = must(phone.Invitations(ctx))[0].ID
	must(mac.Accept(ctx, id, "", ""))
	if err := phone.Ignore(ctx, id); err != nil {
		t.Fatal(err)
	}
	must(mac.Leave(ctx, other))
	p.sent(robin, other, "sam")
	expect(t, "after leaving", asks(phone), "Robin (robin) to Sprites")
}

// Sam turned invitations off and the backup is from before that.
func TestStillClosedAfterARestore(t *testing.T) {
	p := newPlace(t)
	robin, mac, phone, chat := p.twoAccounts()
	p.sent(robin, chat, "sam") // which the restore ends
	snap := p.snapshot()
	must(mac.OpenToInvitations(ctx, false))
	must(phone.Invitations(ctx))
	p.restore(snap)
	if v := must(p.db.Invitations(mac.loadAccount().DeviceToken, 0)); !v.Open {
		t.Fatal("the backup has it open")
	}
	must(phone.Invitations(ctx))
	if _, err := robin.InviteUser(ctx, chat, "sam", ""); code(err) != "no_user" {
		t.Errorf("inviting: %v", err)
	}
	must(mac.Invitations(ctx))
	if isOpen(mac.Account()) || isOpen(phone.Account()) {
		t.Error("it's open")
	}
	// Opening it again on one device is a choice, and no restore.
	must(mac.OpenToInvitations(ctx, true))
	must(phone.Invitations(ctx))
	if !isOpen(phone.Account()) || !isOpen(mac.Account()) {
		t.Error("it was closed again")
	}
}

// Wren joined on a computer of its own and made an account there.
func TestInvitationsAreBetweenPeople(t *testing.T) {
	p := newPlace(t)
	robin, _, _, chat := p.twoAccounts()
	wren := p.person("")
	must(wren.Join(ctx, p.invite(robin, chat, "now"), "", "Wren", ""))
	p.account(wren, "wren")
	if isOpen(wren.Account()) {
		t.Error("Wren's account is open")
	}
	if _, err := robin.InviteUser(ctx, must(robin.Start(ctx, "Sprites", "", "", "")).ID, "wren", ""); code(err) != "no_user" {
		t.Errorf("inviting Wren: %v", err)
	}
	_, inviting := wren.InviteUser(ctx, chat, "sam", "")
	_, listing := wren.Invitations(ctx)
	_, accepting := wren.Accept(ctx, "abcdef", "", "")
	_, opening := wren.OpenToInvitations(ctx, true)
	for what, err := range map[string]error{"inviting": inviting, "listing": listing, "accepting": accepting, "ignoring": wren.Ignore(ctx, "abcdef"), "opening": opening} {
		if code(err) != "people_only" {
			t.Errorf("%s as Wren: %v", what, err)
		}
	}
	// On Robin's computer it is Robin who does.
	must(robin.Bring(ctx, chat, "Finch", ""))
	p.sent(robin, chat, "sam")
}

func TestAListenerAsksAgainForInvitations(t *testing.T) {
	p := newPlace(t)
	robin, mac, _, chat := p.twoAccounts()
	onMac := p.hears(mac)
	var failed atomic.Bool
	real := p.srv.Config.Handler
	p.srv.Config.Handler = http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method == "GET" && r.URL.Path == "/v1/invitations" && !failed.Swap(true) {
			w.WriteHeader(502)
			return
		}
		real.ServeHTTP(w, r)
	})
	p.sent(robin, chat, "sam")
	onMac.are(t, "Robin>Tiny Kart")
	if !failed.Load() {
		t.Error("nothing failed")
	}
}

// Two answers can arrive in either order.
func TestAnOldAnswerAboutInvitationsIsDropped(t *testing.T) {
	p := newPlace(t)
	robin, _, phone, chat := p.twoAccounts()
	p.sent(robin, chat, "sam")
	acc := phone.loadAccount()
	var old proto.InvitationsResponse
	if err := phone.call(ctx, "GET", acc.HomeServer, "/v1/invitations", acc.DeviceToken, nil, &old); err != nil {
		t.Fatal(err)
	}
	must(phone.Invitations(ctx))
	if err := phone.Ignore(ctx, old.Invitations[0].ID); err != nil {
		t.Fatal(err)
	}
	if err := phone.keepInvitations(acc, old); err != nil {
		t.Fatal(err)
	}
	if n := len(phone.waitingInvitations()); n != 0 {
		t.Errorf("%d came back before the newer answer", n)
	}
	must(phone.Invitations(ctx))
	phone.keepInvitations(acc, old)
	if n := len(phone.waitingInvitations()); n != 0 {
		t.Errorf("%d came back after it", n)
	}
	var raw string
	phone.Store.View(func(tx *sql.Tx) error {
		return tx.QueryRow(`SELECT value FROM config WHERE key=?`, invitationsConfig).Scan(&raw)
	})
	expect(t, "kept", raw, "[]")
}
