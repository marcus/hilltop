package app

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"strings"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/relay"
)

type linkRelay struct {
	service *relay.Service
	calls   int
}

func (r *linkRelay) Call(_ context.Context, base string, req relay.Request) (relay.Response, error) {
	r.calls++
	return r.service.Call(req)
}

func linkFixture(t *testing.T) (*Service, *Service, *linkRelay, SenderGrant) {
	t.Helper()
	g, hashes, err := NewSenderGrant()
	if err != nil {
		t.Fatal("generate synthetic grant")
	}
	r := &linkRelay{service: &relay.Service{Store: &demoStore{}, Hosted: true, SenderHashes: hashes}}
	a, b := &Service{Store: &demoStore{}, Relay: r}, &Service{Store: &demoStore{}, Relay: r}
	data, _ := json.Marshal(g)
	if _, err := a.ImportMailbox(data); err != nil {
		t.Fatal("import synthetic grant")
	}
	for i, s := range []*Service{a, b} {
		if err := s.Init(Identity{Owner: []string{"Synthetic host", "Synthetic guest"}[i], Agent: "Example agent"}); err != nil {
			t.Fatal("initialize synthetic profile")
		}
	}
	return a, b, r, g
}

func encodedLink(i Invite) []byte {
	b, _ := json.Marshal(i)
	return []byte(invitationLinkPrefix + base64.RawURLEncoding.EncodeToString(b))
}

func TestInvitationLinkRoundTripAndSingleUse(t *testing.T) {
	a, b, r, grant := linkFixture(t)
	v, link, err := a.InviteLinkWithAgent(t.Context(), "", time.Hour, 0, nil)
	if err != nil || !v.CanCopyLink {
		t.Fatal("create hosted link")
	}
	file, err := a.ExportInvite(v.ID)
	if err != nil {
		t.Fatal("export original file")
	}
	original, err := ParseInvite(file, a.now())
	if err != nil {
		t.Fatal("parse original file")
	}
	decoded, err := ParseInvite(link, a.now())
	if err != nil || !bytes.Equal(decoded.Public, original.Public) || decoded.Token != original.Token || decoded.ID != original.ID || decoded.Expires != v.Expires || decoded.Person != original.Person {
		t.Fatal("link changed invitation")
	}
	if bytes.Contains(link, []byte(grant.Token)) || bytes.Contains(file, []byte(grant.Token)) {
		t.Fatal("grant in invitation")
	}
	calls := r.calls
	for range 2 {
		again, err := a.ExportInviteLink(v.ID)
		if err != nil || !bytes.Equal(link, again) {
			t.Fatal("repeated copy changed link")
		}
		for _, input := range [][]byte{file, link} {
			preview, err := b.Preview(input)
			if err != nil || preview["id"] != v.ID || preview["inviter"] != v.Local || preview["expires"] != v.Expires {
				t.Fatal("preview changed invitation")
			}
		}
	}
	if r.calls != calls {
		t.Fatal("preview or copy contacted mailbox")
	}
	if views, err := b.Status(""); err != nil || len(views) != 0 {
		t.Fatal("preview mutated guest")
	}
	guest, err := b.Accept(t.Context(), append(link, '\n'))
	if err != nil || guest.CanCopyLink {
		t.Fatal("accept hosted link")
	}
	if _, err := b.Accept(t.Context(), file); err != nil {
		t.Fatal("same guest could not retry using old file")
	}
	other := &Service{Store: &demoStore{}, Relay: r}
	if err := other.Init(Identity{"Synthetic other", "Example agent"}); err != nil {
		t.Fatal("initialize other guest")
	}
	if _, err := other.Accept(t.Context(), link); err == nil {
		t.Fatal("second guest spent the same invitation")
	}
	host, err := a.Sync(t.Context(), v.ID)
	if err != nil || host.CanCopyLink || host.Status != "awaiting_confirmation" {
		t.Fatal("host capability after acceptance")
	}
	if _, err := a.ExportInviteLink(v.ID); err == nil {
		t.Fatal("accepted invitation still exportable")
	}
	aw, err := a.Words(v.ID)
	if err != nil {
		t.Fatal("host comparison")
	}
	bw, err := b.Words(v.ID)
	if err != nil || !bytes.Equal(aw, bw) {
		t.Fatal("comparison changed across formats")
	}
	if _, err := a.Send(v.ID, "agent", "synthetic message", ""); err == nil {
		t.Fatal("link bypassed mutual confirmation")
	}
	if _, err := a.Confirm(t.Context(), v.ID, bw); err != nil {
		t.Fatal("host confirmation")
	}
	if _, err := b.Confirm(t.Context(), v.ID, aw); err != nil {
		t.Fatal("guest confirmation")
	}
	if v, err := a.Sync(t.Context(), v.ID); err != nil || v.Status != "connected" || v.CanCopyLink {
		t.Fatal("mutual confirmation")
	}
}

func TestInvitationLinkValidation(t *testing.T) {
	now := time.Now()
	_, public, err := cryptokit.Keypair()
	if err != nil {
		t.Fatal("generate synthetic key")
	}
	i := Invite{Version: 2, ID: cryptokit.ID(), Relay: invitationLinkRelay, Public: public, Person: Identity{"Synthetic host", "Example agent"}, Expires: now.Add(time.Hour).Unix(), Token: cryptokit.Token()}
	valid := encodedLink(i)
	for _, input := range [][]byte{valid, append([]byte(" \n"), append(valid, '\n')...)} {
		if _, err := ParseInvite(input, now); err != nil {
			t.Fatal("canonical link refused")
		}
	}
	bad := [][]byte{
		bytes.Replace(valid, []byte("https:"), []byte("http:"), 1),
		bytes.Replace(valid, []byte("/invite/#"), []byte("/invite?x=1#"), 1),
		bytes.Replace(valid, []byte("/invite/#"), []byte("/invite/#redirect="), 1),
		bytes.Replace(valid, []byte("#v2."), []byte("#v1."), 1),
		bytes.Replace(valid, []byte("hilltop.opentangle.com"), []byte("hilltop.opentangle.com.invalid"), 1),
		bytes.Replace(valid, []byte("hilltop.opentangle.com"), []byte("user@hilltop.opentangle.com"), 1),
		bytes.Replace(valid, []byte("hilltop.opentangle.com"), []byte("hilltop.opentangle.com:443"), 1),
		append(bytes.Clone(valid), '='),
		append(bytes.Clone(valid), '%', '0', 'A'),
		append(bytes.Clone(valid[:len(valid)-2]), '\n', valid[len(valid)-2], valid[len(valid)-1]),
		[]byte(invitationLinkPrefix + strings.Repeat("A", maxInvitationLink)),
		[]byte(invitationLinkPrefix + base64.RawURLEncoding.EncodeToString([]byte("invalid synthetic data"))),
	}
	for _, mutate := range []func(*Invite){
		func(i *Invite) { i.Version = 1 },
		func(i *Invite) { i.Version = 3 },
		func(i *Invite) { i.Relay = "http://127.0.0.1:8787" },
		func(i *Invite) { i.Relay = "https://example.invalid" },
		func(i *Invite) { i.Relay += "/" },
		func(i *Invite) { i.Token = "invalid synthetic token" },
		func(i *Invite) { i.ID = strings.Repeat("x", 32) },
		func(i *Invite) { i.Public = nil },
		func(i *Invite) { i.Person.Owner = "synthetic\nlabel" },
		func(i *Invite) { i.Expires = now.Unix() },
		func(i *Invite) { i.Expires = now.Add(15 * 24 * time.Hour).Unix() },
	} {
		changed := i
		mutate(&changed)
		bad = append(bad, encodedLink(changed))
	}
	for n, input := range bad {
		if _, err := ParseInvite(input, now); err == nil {
			t.Fatalf("invalid link accepted at case %d", n)
		} else if strings.Contains(err.Error(), i.Token) || strings.Contains(err.Error(), string(input)) || strings.Contains(err.Error(), i.Person.Owner) {
			t.Fatal("private input in validation error")
		}
	}
	// The size limit applies to decoded JSON as well as its link representation.
	data, _ := json.Marshal(i)
	for _, size := range []int{maxInvitationJSON, maxInvitationJSON + 1} {
		padded := append(bytes.Clone(data), bytes.Repeat([]byte(" "), size-len(data))...)
		link := []byte(invitationLinkPrefix + base64.RawURLEncoding.EncodeToString(padded))
		_, err := ParseInvite(link, now)
		if (err == nil) != (size == maxInvitationJSON) {
			t.Fatal("decoded invitation size boundary")
		}
	}
}

func TestLinkRefusalsBeforeInvitationSideEffectsAndCustomFiles(t *testing.T) {
	a, _, r, _ := linkFixture(t)
	before := bytes.Clone(a.Store.(*demoStore).snapshot)
	for _, base := range []string{"http://127.0.0.1:8787", "https://example.invalid", invitationLinkRelay + "/", "https://example.invalid/redirect"} {
		if _, _, err := a.InviteLinkWithAgent(t.Context(), base, time.Hour, 2, nil); err == nil {
			t.Fatal("unsupported link creation accepted")
		}
	}
	if _, _, err := a.InviteLinkWithAgent(t.Context(), "", time.Hour, 1, nil); err == nil {
		t.Fatal("v1 hosted link accepted")
	}
	if r.calls != 0 || !bytes.Equal(before, a.Store.(*demoStore).snapshot) {
		t.Fatal("unsupported links had side effects")
	}
	old := relay.ApprovedOrigin
	relay.ApprovedOrigin = "https://example.invalid"
	defer func() { relay.ApprovedOrigin = old }()
	g, hashes, err := NewSenderGrant()
	if err != nil {
		t.Fatal("synthetic custom grant")
	}
	data, _ := json.Marshal(g)
	if _, err := a.ImportMailbox(data); err != nil {
		t.Fatal("synthetic custom mailbox")
	}
	before = bytes.Clone(a.Store.(*demoStore).snapshot)
	if _, _, err := a.InviteLinkWithAgent(t.Context(), "", time.Hour, 0, nil); err == nil || r.calls != 0 || !bytes.Equal(before, a.Store.(*demoStore).snapshot) {
		t.Fatal("custom mailbox link had side effects")
	}
	// Custom builds retain their file format and creation behavior.
	r.service.SenderHashes = hashes
	v, file, err := a.Invite(t.Context(), "", time.Hour)
	if err != nil || v.CanCopyLink {
		t.Fatal("custom mailbox file creation changed")
	}
	if _, err := a.ExportInviteLink(v.ID); err == nil {
		t.Fatal("custom mailbox link export accepted")
	}
	if _, err := ParseInvite(file, a.now()); err != nil {
		t.Fatal("custom mailbox file parsing changed")
	}
}

func TestLinkCapabilityExpiresAndCancelsWithoutSync(t *testing.T) {
	a, b, r, _ := linkFixture(t)
	now := time.Now().Truncate(time.Second)
	a.Now = func() time.Time { return now }
	b.Now = a.Now
	r.service.Now = a.Now
	v, file, err := a.Invite(t.Context(), "", time.Minute)
	if err != nil || !v.CanCopyLink {
		t.Fatal("old hosted invitation did not gain link support")
	}
	link, err := a.ExportInviteLink(v.ID)
	if err != nil {
		t.Fatal("export pending old invitation as link")
	}
	now = now.Add(time.Minute)
	views, err := a.Status(v.ID)
	if err != nil || views[0].CanCopyLink {
		t.Fatal("expired invitation advertises copying")
	}
	if _, err := a.ExportInviteLink(v.ID); err == nil {
		t.Fatal("expired export")
	}
	for _, input := range [][]byte{link, file} {
		if _, err := b.Preview(input); err == nil {
			t.Fatal("expired preview")
		}
		if _, err := b.Accept(t.Context(), input); err == nil {
			t.Fatal("expired acceptance")
		}
	}
	v, _, err = a.Invite(t.Context(), "", time.Hour)
	if err != nil {
		t.Fatal("new pending file")
	}
	link, err = a.ExportInviteLink(v.ID)
	if err != nil {
		t.Fatal("new pending link")
	}
	if v, err := a.Disconnect(v.ID); err != nil || v.CanCopyLink {
		t.Fatal("cancelled invitation advertises copying")
	}
	if _, err := a.ExportInviteLink(v.ID); err == nil {
		t.Fatal("cancelled export")
	}
	if _, err := a.Sync(t.Context(), v.ID); err != nil {
		t.Fatal("deliver cancellation")
	}
	if _, err := b.Accept(t.Context(), link); err == nil {
		t.Fatal("cancelled invitation accepted")
	}
}

func TestInvitationLinkWrongComparisonStillCloses(t *testing.T) {
	a, b, _, _ := linkFixture(t)
	v, link, err := a.InviteLinkWithAgent(t.Context(), "", time.Hour, 2, nil)
	if err != nil {
		t.Fatal("create synthetic link")
	}
	if _, err := b.Accept(t.Context(), link); err != nil {
		t.Fatal("accept synthetic link")
	}
	if _, err := a.Sync(t.Context(), v.ID); err != nil {
		t.Fatal("sync synthetic invitation")
	}
	if _, err := b.Confirm(t.Context(), v.ID, []byte("incorrect synthetic comparison")); err == nil {
		t.Fatal("wrong comparison accepted")
	}
	if _, err := b.Sync(t.Context(), v.ID); err != nil {
		t.Fatal("deliver comparison cancellation")
	}
	if got, err := a.Sync(t.Context(), v.ID); err != nil || got.Status != "disconnected" || got.CanCopyLink {
		t.Fatal("wrong comparison did not disconnect host")
	}
}

func TestLoopbackInvitationFilesKeepTheirProtocols(t *testing.T) {
	f := newFixture(t)
	for _, version := range []int{1, 2} {
		v, file, err := f.a.InviteVersion(f.ctx, "http://127.0.0.1:8787", time.Hour, version)
		if err != nil || v.CanCopyLink {
			t.Fatal("loopback file creation changed")
		}
		data, _ := json.Marshal(v)
		if bytes.Contains(data, []byte("canCopyLink")) {
			t.Fatal("unsupported capability must be omitted")
		}
		if _, err := f.a.ExportInviteLink(v.ID); err == nil {
			t.Fatal("loopback exported link")
		}
		if guest, err := f.b.Accept(f.ctx, file); err != nil || guest.SupportsReads != (version == 2) || guest.CanCopyLink {
			t.Fatal("loopback file acceptance changed")
		}
	}
}
