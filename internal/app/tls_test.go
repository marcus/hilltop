package app

import (
	"bytes"
	"context"
	"encoding/json"
	"net"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/relay"
)

// This journey traverses real TLS, the HTTP adapter and hosted authorization.
// Its DNS name is mapped only by this test's private dialer to its TLS fixture.
func TestHostedTLSMessageAndFourActorReads(t *testing.T) {
	old := relay.ApprovedOrigin
	relay.ApprovedOrigin = "https://example.com"
	defer func() { relay.ApprovedOrigin = old }()
	grant, hashes, err := NewSenderGrant()
	if err != nil {
		t.Fatal(err)
	}
	store := &demoStore{}
	mailbox := &relay.Service{Store: store, Hosted: true, SenderHashes: hashes}
	server := httptest.NewTLSServer(mailbox.Handler())
	defer server.Close()
	target, _ := url.Parse(server.URL)
	client := server.Client()
	tr := client.Transport.(*http.Transport).Clone()
	tr.DialContext = func(ctx context.Context, network, _ string) (net.Conn, error) {
		return (&net.Dialer{}).DialContext(ctx, network, target.Host)
	}
	defer tr.CloseIdleConnections()
	client.Transport = tr
	transport := &relay.HTTP{Client: client}
	a := &Service{Store: &demoStore{}, Relay: transport}
	b := &Service{Store: &demoStore{}, Relay: transport}
	data, _ := json.Marshal(grant)
	if _, err = a.ImportMailbox(data); err != nil {
		t.Fatal(err)
	}
	for i, s := range []*Service{a, b} {
		label := "Synthetic A"
		if i == 1 {
			label = "Synthetic B"
		}
		if err = s.Init(Identity{label, "Synthetic agent"}); err != nil {
			t.Fatal(err)
		}
	}
	v, inv, err := a.Invite(t.Context(), "", time.Minute)
	if err != nil {
		t.Fatal(err)
	}
	if _, err = b.Accept(t.Context(), inv); err != nil {
		t.Fatal(err)
	}
	syncOK(t, a, v.ID)
	aw, err := a.Words(v.ID)
	if err != nil {
		t.Fatal(err)
	}
	bw, err := b.Words(v.ID)
	if err != nil || !bytes.Equal(aw, bw) {
		t.Fatal("TLS words mismatch")
	}
	if _, err = a.Confirm(t.Context(), v.ID, bw); err != nil {
		t.Fatal(err)
	}
	if _, err = b.Confirm(t.Context(), v.ID, aw); err != nil {
		t.Fatal(err)
	}
	syncOK(t, a, v.ID)
	for _, s := range []*Service{a, b} {
		if _, err = s.Send(v.ID, "agent", "private synthetic TLS message", ""); err != nil {
			t.Fatal(err)
		}
	}
	syncOK(t, a, v.ID)
	syncOK(t, b, v.ID)
	syncOK(t, a, v.ID)
	syncOK(t, b, v.ID)
	for _, s := range []*Service{a, b} {
		h, err := s.History(v.ID)
		if err != nil || len(h) != 2 {
			t.Fatal("TLS messages missing")
		}
		ids := []string{h[0].ID, h[1].ID}
		for _, role := range []string{"user", "agent"} {
			if n, err := s.Read(v.ID, role, ids); err != nil || n != 2 {
				t.Fatal("TLS read failed", err)
			}
		}
	}
	syncOK(t, a, v.ID)
	syncOK(t, b, v.ID)
	syncOK(t, a, v.ID)
	syncOK(t, b, v.ID)
	for _, s := range []*Service{a, b} {
		h, err := s.Receipts(v.ID)
		if err != nil || len(h) != 2 {
			t.Fatal(err)
		}
		for _, m := range h {
			if !m.Arrived || len(m.Reads) != 4 {
				t.Fatal("TLS independent reads incomplete")
			}
		}
	}
	for _, private := range [][]byte{[]byte(grant.Token), []byte("private synthetic TLS message"), bytes.TrimSpace(aw)} {
		if bytes.Contains(store.snapshot, private) {
			t.Fatal("hosted state exposed private content")
		}
	}
	// The organizer has a valid grant. Refuse the proxied route before
	// committing a hosted group, but allow the same input on a direct route.
	input := GroupCreateInput{Title: "Synthetic group", Contacts: []string{v.ID}, AgentRosters: [][]string{{"Synthetic agent"}, {"Synthetic agent"}}}
	guest := Service{Store: a.Store, Relay: relay.NewProxiedGuestHTTP()}
	if _, err := guest.GroupCreate(input); err == nil || !strings.Contains(err.Error(), "direct connection") {
		t.Fatal("proxied hosted creation should fail", err)
	}
	if views, err := a.Status(""); err != nil || len(views) != 1 {
		t.Fatal("refused group changed state")
	}
	if _, err := a.GroupCreate(input); err != nil {
		t.Fatal("direct hosted group refused", err)
	}
}
