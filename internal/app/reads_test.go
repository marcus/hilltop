package app

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/relay"
	"github.com/marcus/hilltop/internal/storage"
)

func pairV2(t *testing.T) (fixture, string) {
	t.Helper()
	f := newFixture(t)
	v, b, err := f.a.InviteVersion(f.ctx, "http://127.0.0.1:8787", time.Minute, 2)
	if err != nil {
		t.Fatal(err)
	}
	if _, err = f.b.Accept(f.ctx, b); err != nil {
		t.Fatal(err)
	}
	if _, err = f.a.Sync(f.ctx, v.ID); err != nil {
		t.Fatal(err)
	}
	aw, err := f.a.Words(v.ID)
	if err != nil {
		t.Fatal(err)
	}
	bw, err := f.b.Words(v.ID)
	if err != nil || !bytes.Equal(aw, bw) {
		t.Fatal("comparison mismatch")
	}
	if _, err = f.a.Confirm(f.ctx, v.ID, bw); err != nil {
		t.Fatal(err)
	}
	if _, err = f.b.Confirm(f.ctx, v.ID, aw); err != nil {
		t.Fatal(err)
	}
	if _, err = f.a.Sync(f.ctx, v.ID); err != nil {
		t.Fatal(err)
	}
	return f, v.ID
}
func syncOK(t *testing.T, s *Service, id string) {
	t.Helper()
	if _, err := s.Sync(t.Context(), id); err != nil {
		t.Fatal(err)
	}
}
func TestExplicitReadsEveryActorBothSidesOfflineAndIdempotent(t *testing.T) {
	f, id := pairV2(t)
	views, _ := f.a.Status(id)
	if !views[0].SupportsReads {
		t.Fatal("v2 missing capability")
	}
	for _, s := range []*Service{f.a, f.b} {
		for _, role := range []string{"user", "agent"} {
			if _, err := s.Send(id, role, "private synthetic content", ""); err != nil {
				t.Fatal(err)
			}
		}
	}
	syncOK(t, f.a, id)
	syncOK(t, f.b, id)
	syncOK(t, f.a, id)
	syncOK(t, f.b, id)
	var ids []string
	for _, s := range []*Service{f.a, f.b} {
		h, err := s.History(id)
		if err != nil || len(h) != 4 {
			t.Fatal("message roundtrip failed")
		}
		for _, m := range h {
			if !m.Arrived || len(m.Reads) != 0 {
				t.Fatal("fetch or send invented a read")
			}
		}
	}
	h, _ := f.a.History(id)
	for _, m := range h {
		ids = append(ids, m.ID)
	}
	f.r.offline = true
	for _, s := range []*Service{f.a, f.b} {
		for _, role := range []string{"user", "agent"} {
			n, err := s.Read(id, role, ids)
			if err != nil || n != 4 {
				t.Fatal("offline read failed", err)
			}
			if n, err = s.Read(id, role, append(ids, ids[0])); err != nil || n != 0 {
				t.Fatal("read not idempotent")
			}
		}
	}
	// Reopen before exchange; reject a mixed valid/foreign batch atomically.
	f.a = &Service{Store: f.a.Store, Relay: f.r}
	f.b = &Service{Store: f.b.Store, Relay: f.r}
	f.r.offline = false
	syncOK(t, f.a, id)
	f.r.fail = "ack"
	if _, err := f.b.Sync(f.ctx, id); err == nil {
		t.Fatal("expected interrupted acknowledgment")
	}
	f.r.fail = ""
	syncOK(t, f.b, id)
	syncOK(t, f.a, id)
	syncOK(t, f.b, id)
	participants := map[string]bool{}
	for _, s := range []*Service{f.a, f.b} {
		h, err := s.Receipts(id)
		if err != nil || len(h) != 4 {
			t.Fatal(err)
		}
		for _, m := range h {
			if len(m.Reads) != 4 {
				t.Fatalf("expected four independent reads, got %d", len(m.Reads))
			}
			local, remote := 0, 0
			seen := map[string]bool{}
			for _, r := range m.Reads {
				if seen[r.Participant] || !validRole(r.Role) || !validTime(r.Time) {
					t.Fatal("invalid actor")
				}
				seen[r.Participant] = true
				participants[r.Participant] = true
				if r.Local {
					local++
				} else {
					remote++
				}
			}
			if local != 2 || remote != 2 {
				t.Fatal("read perspective incorrect")
			}
		}
	}
	if len(participants) != 4 {
		t.Fatal("participants not stable across endpoints")
	}
	// Repeated idle syncs and explicit reads do not rewrite either snapshot.
	for _, s := range []*Service{f.a, f.b} {
		path := filepath.Join(s.Store.(storage.File).Dir, "state.json")
		before, _ := os.Stat(path)
		syncOK(t, s, id)
		syncOK(t, s, id)
		after, _ := os.Stat(path)
		if !os.SameFile(before, after) || !before.ModTime().Equal(after.ModTime()) {
			t.Fatal("idle sync rewrote state")
		}
	}
	var state relay.State
	if err := f.r.service.Store.Read(&state); err != nil {
		t.Fatal(err)
	}
	room := state.Rooms[id]
	if len(room.Queue[0]) != 0 || len(room.Queue[1]) != 0 {
		t.Fatal("read receipt reply loop")
	}
	b, _ := json.Marshal(state)
	for _, private := range []string{"private synthetic content", invitationToken(t, f.a, id)} {
		if bytes.Contains(b, []byte(private)) {
			t.Fatal("relay contains private material")
		}
	}
}
func invitationToken(t *testing.T, s *Service, id string) string {
	t.Helper()
	var token string
	if err := s.read(func(st *State) error { token = st.Conversations[id].Invitation.Token; return nil }); err != nil {
		t.Fatal(err)
	}
	return token
}
func TestReadValidationAndLegacy(t *testing.T) {
	f, id := pairV2(t)
	m, err := f.a.Send(id, "agent", "synthetic", "")
	if err != nil {
		t.Fatal(err)
	}
	for _, ids := range [][]string{{m.ID, "unknown"}, make([]string, 129)} {
		if _, err = f.a.Read(id, "user", ids); err == nil {
			t.Fatal("invalid batch accepted")
		}
	}
	if _, err = f.a.Read(id, "other", []string{m.ID}); err == nil {
		t.Fatal("invalid role accepted")
	}
	h, _ := f.a.History(id)
	if len(h[0].Reads) != 0 {
		t.Fatal("invalid batch partially committed")
	}
	legacy := newFixture(t)
	old := legacy.pair(t)
	if _, err = legacy.a.Read(old, "user", nil); err == nil {
		t.Fatal("legacy reads accepted")
	}
	views, _ := legacy.a.Status(old)
	if views[0].SupportsReads {
		t.Fatal("legacy advertised reads")
	}
}
func TestInvitationEntropyRequiredForV2Handshake(t *testing.T) {
	f, id := pairV2(t)
	var c Conversation
	if err := f.a.read(func(st *State) error { c = *st.Conversations[id]; return nil }); err != nil {
		t.Fatal(err)
	}
	key, err := c.key()
	if err != nil {
		t.Fatal(err)
	}
	ciphertext, err := cryptokit.Seal(key, []byte("synthetic"), "proof")
	if err != nil {
		t.Fatal(err)
	}
	// Knowing the admission hash and even the endpoint's DH private key cannot
	// substitute for the private invitation entropy in the v2 session key.
	c.Invitation.Token = cryptokit.Hash(c.Invitation.Token)
	forged, _ := c.key()
	if _, err = cryptokit.Open(forged, ciphertext, "proof"); err == nil {
		t.Fatal("mailbox admission hash opened private session")
	}
}
func TestMailboxBeforeInitAndNoGrantTransfer(t *testing.T) {
	s := &Service{Store: storage.File{Dir: filepath.Join(t.TempDir(), "client")}}
	v, err := s.Mailbox()
	if err != nil || v.Configured || v.Relay != "" {
		t.Fatal("fresh mailbox not empty")
	}
	g, hashes, err := NewSenderGrant()
	if err != nil || len(hashes) != 1 {
		t.Fatal(err)
	}
	b, _ := json.Marshal(g)
	if v, err = s.ImportMailbox(b); err != nil || !v.Configured {
		t.Fatal("grant needs profile", err)
	}
	if err = s.Init(Identity{"Synthetic owner", "Synthetic agent"}); err != nil {
		t.Fatal(err)
	}
	g.Relay = "https://unapproved.invalid"
	b, _ = json.Marshal(g)
	if _, err = s.ImportMailbox(b); err == nil {
		t.Fatal("arbitrary grant endpoint accepted")
	}
}

type grantCheckingRelay struct {
	service *relay.Service
	token   string
	creates int
}

func (r *grantCheckingRelay) Call(_ context.Context, base string, req relay.Request) (relay.Response, error) {
	if base != relay.ApprovedOrigin {
		return relay.Response{}, errors.New("unexpected synthetic origin")
	}
	if req.Op == "create" {
		if req.Grant != r.token {
			return relay.Response{}, errors.New("missing sender grant")
		}
		r.creates++
	} else if req.Grant != "" {
		return relay.Response{}, errors.New("grant forwarded outside creation")
	}
	return r.service.Call(req)
}
func TestHostedGrantOnlyAtCreationAndNeverInGuestInvitation(t *testing.T) {
	g, hashes, err := NewSenderGrant()
	if err != nil {
		t.Fatal(err)
	}
	r := &grantCheckingRelay{service: &relay.Service{Store: &demoStore{}, Hosted: true, SenderHashes: hashes}, token: g.Token}
	a, b := &Service{Store: &demoStore{}, Relay: r}, &Service{Store: &demoStore{}, Relay: r}
	data, _ := json.Marshal(g)
	for _, s := range []*Service{a, b} {
		if _, err = s.ImportMailbox(data); err != nil {
			t.Fatal(err)
		}
	}
	if err = a.Init(Identity{"Synthetic A", "Agent A"}); err != nil {
		t.Fatal(err)
	}
	if err = b.Init(Identity{"Synthetic B", "Agent B"}); err != nil {
		t.Fatal(err)
	}
	v, inv, err := a.Invite(t.Context(), "", time.Minute)
	if err != nil {
		t.Fatal(err)
	}
	if bytes.Contains(inv, []byte(g.Token)) {
		t.Fatal("grant in guest invitation")
	}
	if _, err = b.Accept(t.Context(), inv); err != nil {
		t.Fatal(err)
	}
	syncOK(t, a, v.ID)
	aw, _ := a.Words(v.ID)
	bw, _ := b.Words(v.ID)
	if _, err = a.Confirm(t.Context(), v.ID, bw); err != nil {
		t.Fatal(err)
	}
	if _, err = b.Confirm(t.Context(), v.ID, aw); err != nil {
		t.Fatal(err)
	}
	syncOK(t, a, v.ID)
	if r.creates != 1 {
		t.Fatal("unexpected creation")
	}
	if _, err = b.Send(v.ID, "user", "synthetic", ""); err != nil {
		t.Fatal(err)
	}
	syncOK(t, b, v.ID)
	syncOK(t, a, v.ID)
}
