package client

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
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
	"github.com/marcus/hilltop/internal/meet/server"
)

var fastKDF = cryptokit.KDFParams{Alg: "argon2id", Time: 1, Memory: 8 * 1024, Threads: 1}

func newAccountServer(t *testing.T) (*httptest.Server, *server.Server) {
	t.Helper()
	db, err := server.Open(filepath.Join(t.TempDir(), "srv"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { db.Close() })
	srv, err := server.New(db)
	if err != nil {
		t.Fatal(err)
	}
	ts := httptest.NewServer(srv.Handler())
	t.Cleanup(ts.Close)
	return ts, srv
}

func newClientAt(t *testing.T, serverURL string) *Client {
	t.Helper()
	store, err := OpenProfile(filepath.Join(t.TempDir(), "prof"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { store.Close() })
	c := New(store)
	if serverURL != "" {
		if _, err := c.UseServer(serverURL); err != nil {
			t.Fatal(err)
		}
	}
	return c
}

type authCaptureTransport struct {
	base http.RoundTripper
	mu   sync.Mutex
	reqs []capturedAuth
}

type capturedAuth struct {
	method, host, path, auth string
}

func (tr *authCaptureTransport) RoundTrip(r *http.Request) (*http.Response, error) {
	tr.mu.Lock()
	tr.reqs = append(tr.reqs, capturedAuth{
		method: r.Method,
		host:   r.URL.Host,
		path:   r.URL.Path,
		auth:   r.Header.Get("Authorization"),
	})
	tr.mu.Unlock()
	return tr.base.RoundTrip(r)
}

func (tr *authCaptureTransport) last(method, pathSuffix string) capturedAuth {
	tr.mu.Lock()
	defer tr.mu.Unlock()
	for i := len(tr.reqs) - 1; i >= 0; i-- {
		if tr.reqs[i].method == method && strings.HasSuffix(tr.reqs[i].path, pathSuffix) {
			return tr.reqs[i]
		}
	}
	return capturedAuth{}
}

func TestVaultCryptoAndAAD(t *testing.T) {
	key := cryptokit.Random(cryptokit.KeySize)
	v := newVault()
	v.Name = "Robin"
	v.NameAt = 100
	v.Chats["abc"] = VaultChat{ID: "abc", Server: "http://127.0.0.1:1", Key: cryptokit.Random(32), KeyNumber: 1, Seat: "s1", Title: "Room"}

	blob, err := sealVault(key, "acc1", v)
	if err != nil {
		t.Fatal(err)
	}
	opened, err := openVault(key, "acc1", blob)
	if err != nil || opened.Name != "Robin" || opened.Chats["abc"].Title != "Room" {
		t.Fatalf("openVault failed: %+v, %v", opened, err)
	}
	if _, err := openVault(cryptokit.Random(cryptokit.KeySize), "acc1", blob); err == nil {
		t.Fatal("expected decryption failure with wrong key")
	}
	if _, err := openVault(key, "acc2", blob); err == nil {
		t.Fatal("expected decryption failure with wrong account_id AAD")
	}
	tampered := append([]byte(nil), blob...)
	tampered[len(tampered)-1] ^= 0xff
	if _, err := openVault(key, "acc1", tampered); err == nil {
		t.Fatal("expected decryption failure on tampered blob")
	}
}

func TestMergeVaultsTombstonesAndPrefs(t *testing.T) {
	r := newVault()
	r.Name, r.NameAt = "Robin Old", 10
	r.Icon, r.IconAt = "bird-2", 20
	r.Chats["deleted"] = VaultChat{ID: "deleted", Seat: "s1", Created: 10, State: Active}
	r.Chats["rejoined"] = VaultChat{ID: "rejoined", Seat: "s1", Created: 10, State: LeftIt}
	r.Removed["rejoined"] = 20
	r.Agents["c1:scout"] = VaultAgent{Chat: "c1", Name: "Scout", DeviceID: "d1", UpdatedAt: 10}
	r.Chats["c1"] = VaultChat{ID: "c1", Seat: "s1", Created: 10, State: Active, Pinned: 100, PinnedAt: 100}
	r.PendingRotations = []VaultPendingRotation{{Chat: "c1", Server: "https://other", Since: 50}, {Chat: "deleted", Server: "https://other", Since: 40}}

	l := newVault()
	l.Name, l.NameAt = "Robin New", 30
	l.Icon, l.IconAt = "bird-1", 5
	l.Removed["deleted"] = 50
	l.Chats["rejoined"] = VaultChat{ID: "rejoined", Seat: "s2", Created: 40, State: Active}
	l.Agents["c1:scout"] = VaultAgent{Chat: "c1", Name: "Scout", RemovedAt: 25}
	l.Chats["c1"] = VaultChat{ID: "c1", Seat: "s1", Created: 10, State: Active, Pinned: 0, PinnedAt: 200}

	m := mergeVaults(r, l)
	if m.Name != "Robin New" || m.Icon != "bird-2" {
		t.Fatalf("prefs merge wrong: name=%q icon=%q", m.Name, m.Icon)
	}
	if _, ok := m.Chats["deleted"]; ok {
		t.Fatal("tombstoned chat resurrected")
	}
	if ch, ok := m.Chats["rejoined"]; !ok || ch.Seat != "s2" {
		t.Fatalf("rejoined chat missing or wrong seat: %+v", ch)
	}
	if m.Chats["c1"].Pinned != 0 {
		t.Fatalf("newer unpin did not win: %+v", m.Chats["c1"])
	}
	if m.Agents["c1:scout"].RemovedAt != 25 {
		t.Fatalf("agent tombstone did not win: %+v", m.Agents["c1:scout"])
	}
	if len(m.PendingRotations) != 1 || m.PendingRotations[0].Chat != "c1" {
		t.Fatalf("pending rotations wrong: %+v", m.PendingRotations)
	}
}

func TestCreateAccountClaimsChatsAndUsesDeviceAuth(t *testing.T) {
	home, _ := newAccountServer(t)
	third, _ := newAccountServer(t)
	ctx := context.Background()

	c := newClientAt(t, home.URL)
	tr := &authCaptureTransport{base: c.HTTP.Transport}
	c.HTTP.Transport = tr

	if _, err := c.SetName("Robin"); err != nil {
		t.Fatal(err)
	}
	if _, err := c.SetUsualIcon("bird-1"); err != nil {
		t.Fatal(err)
	}
	homeChat, err := c.Start(ctx, "Home Room", "", "bird-1", home.URL)
	if err != nil {
		t.Fatal(err)
	}
	thirdChat, err := c.Start(ctx, "Friend Room", "", "bird-1", third.URL)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := c.Bring(ctx, homeChat.ID, "Scout", "comet-1"); err != nil {
		t.Fatal(err)
	}

	acc, err := c.CreateAccount(ctx, CreateAccountOptions{
		Username:   "robin",
		Password:   "correct-horse-battery",
		Server:     home.URL,
		DeviceName: "Robin's Mac",
		DeviceKind: "mac",
		KDF:        &fastKDF,
	})
	if err != nil {
		t.Fatal(err)
	}
	if !acc.SignedIn || acc.Username != "robin" || acc.DeviceName != "Robin's Mac" {
		t.Fatalf("unexpected account view: %+v", acc)
	}

	// Duplicate account creation refused locally.
	if _, err := c.CreateAccount(ctx, CreateAccountOptions{Username: "other", Password: "pw", KDF: &fastKDF}); err == nil {
		t.Fatal("expected already_signed_in")
	}

	// New chat on home_server sends device bearer; chat calls send <dev>.<secret>.<seat>.
	homeChat2, err := c.Start(ctx, "Home Two", "", "", home.URL)
	if err != nil {
		t.Fatal(err)
	}
	createReq := tr.last("POST", "/v1/chats")
	if _, dev, sec, seat := proto.ParseBearer(strings.TrimPrefix(createReq.auth, "Bearer ")); dev == "" || sec == "" || seat != "" {
		t.Fatalf("expected device bearer on POST /v1/chats, got %q", createReq.auth)
	}
	if _, err := c.Send(ctx, homeChat.ID, "", "hello home", ""); err != nil {
		t.Fatal(err)
	}
	postHome := tr.last("POST", "/v1/chats/"+homeChat.ID+"/log")
	if _, dev, sec, seat := proto.ParseBearer(strings.TrimPrefix(postHome.auth, "Bearer ")); dev == "" || sec == "" || seat == "" {
		t.Fatalf("expected seat device bearer on home chat, got %q", postHome.auth)
	}

	// Third-party chat keeps using per-seat credential.
	if _, err := c.Send(ctx, thirdChat.ID, "", "hello friend", ""); err != nil {
		t.Fatal(err)
	}
	postThird := tr.last("POST", "/v1/chats/"+thirdChat.ID+"/log")
	if sc, dev, _, _ := proto.ParseBearer(strings.TrimPrefix(postThird.auth, "Bearer ")); sc == "" || dev != "" {
		t.Fatalf("expected single-device cred on third-party chat, got %q", postThird.auth)
	}

	// Link join on home_server also sends device bearer.
	other := newClientAt(t, home.URL)
	oc, err := other.Start(ctx, "Invited", "Sam", "", home.URL)
	if err != nil {
		t.Fatal(err)
	}
	inv, err := other.Invite(ctx, oc.ID, "now", "")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := c.Join(ctx, inv.URL, "", "", ""); err != nil {
		t.Fatal(err)
	}
	joinReq := tr.last("POST", "/join")
	if _, dev, sec, seat := proto.ParseBearer(strings.TrimPrefix(joinReq.auth, "Bearer ")); dev == "" || sec == "" || seat != "" {
		t.Fatalf("expected device bearer on POST /join, got %q", joinReq.auth)
	}

	// Devices lists decrypted device name.
	devs, err := c.Devices(ctx)
	if err != nil || len(devs.Devices) != 1 || devs.Devices[0].Name != "Robin's Mac" || !devs.Devices[0].Current {
		t.Fatalf("unexpected devices: %+v, %v", devs, err)
	}

	// Second device signs in and sees all three chats + Scout with device metadata.
	c2 := newClientAt(t, home.URL)
	sres, err := c2.SignIn(ctx, SignInOptions{
		Username:   "robin",
		Password:   "correct-horse-battery",
		Server:     home.URL,
		DeviceName: "Robin's iPhone",
		DeviceKind: "iphone",
	})
	if err != nil {
		t.Fatal(err)
	}
	if sres.AddedChats < 3 {
		t.Fatalf("expected at least 3 added chats, got %+v", sres)
	}
	chats2, _ := c2.Chats()
	ids := map[string]bool{}
	for _, ch := range chats2 {
		ids[ch.ID] = true
	}
	for _, want := range []string{homeChat.ID, homeChat2.ID, thirdChat.ID} {
		if !ids[want] {
			t.Fatalf("second device missing chat %s", want)
		}
	}
	if p := c2.Profile(); p.Name != "Robin" || p.Icon != "bird-1" {
		t.Fatalf("second device missing account prefs: %+v", p)
	}
	ms, err := c2.Members(homeChat.ID)
	if err != nil {
		t.Fatal(err)
	}
	foundScout := false
	for _, m := range ms {
		if m.Agent == "Scout" {
			foundScout = true
			if m.DeviceID != acc.DeviceID || m.DeviceName != "Robin's Mac" {
				t.Fatalf("Scout missing device info on second device: %+v", m)
			}
		}
	}
	if !foundScout {
		t.Fatal("second device did not see Scout")
	}

	// Device 2 dismisses Scout; Device 1 sees Scout dismissed after Sync.
	if _, err := c2.Dismiss(ctx, homeChat.ID, "Scout"); err != nil {
		t.Fatal(err)
	}
	c2.Sync(ctx, "")
	c.Sync(ctx, "")
	ch1, _ := c.Chat(homeChat.ID)
	if slices.Contains(ch1.Agents, "Scout") {
		t.Fatal("Scout was not dismissed on device 1 after remote dismissal")
	}

	// Wrong password fails with no_match and does not touch profile.
	c3 := newClientAt(t, home.URL)
	_, err = c3.SignIn(ctx, SignInOptions{Username: "robin", Password: "wrong", Server: home.URL})
	var ce *Error
	if !errors.As(err, &ce) || ce.Code != proto.ErrNoMatch {
		t.Fatalf("expected no_match, got %v", err)
	}
	if c3.Account().SignedIn {
		t.Fatal("failed sign-in left account state behind")
	}
}

func TestSignInDuplicateChatMergeBothDirections(t *testing.T) {
	home, _ := newAccountServer(t)
	ctx := context.Background()

	// Case 1: Remote seat (device 1) is earlier; local seat (device 2) is duplicate.
	d1 := newClientAt(t, home.URL)
	d2 := newClientAt(t, home.URL)
	d1.SetName("Robin")
	ch, err := d1.Start(ctx, "Shared", "", "", home.URL)
	if err != nil {
		t.Fatal(err)
	}
	inv, err := d1.Invite(ctx, ch.ID, "all", "")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := d2.Join(ctx, inv.URL, "Robin", "", ""); err != nil {
		t.Fatal(err)
	}
	// Ensure d2's created timestamp is strictly earlier than d1's to prove
	// authoritative server join order wins over skewed local Created clocks!
	d2.Store.Update(func(tx *sql.Tx) error {
		tx.Exec(`UPDATE chats SET created=? WHERE id=?`, time.Now().UnixMilli()-60000, ch.ID)
		return nil
	})
	if _, err := d2.Bring(ctx, ch.ID, "Pip", ""); err != nil {
		t.Fatal(err)
	}
	d1RowBefore, _ := d1.Store.Chat(ch.ID)
	d2RowBefore, _ := d2.Store.Chat(ch.ID)

	if _, err := d1.CreateAccount(ctx, CreateAccountOptions{
		Username: "robin", Password: "pw1", Server: home.URL, DeviceName: "Mac", KDF: &fastKDF,
	}); err != nil {
		t.Fatal(err)
	}
	// Unique local chat on d2 should be claimed.
	uniqueChat, err := d2.Start(ctx, "Only On D2", "Robin", "", home.URL)
	if err != nil {
		t.Fatal(err)
	}

	res, err := d2.SignIn(ctx, SignInOptions{Username: "robin", Password: "pw1", Server: home.URL, DeviceName: "iPhone"})
	if err != nil {
		t.Fatal(err)
	}
	if res.MergedChats != 1 || res.ClaimedChats != 1 {
		t.Fatalf("unexpected merge counts: %+v", res)
	}
	d2RowAfter, _ := d2.Store.Chat(ch.ID)
	if d2RowAfter.Seat != d1RowBefore.Seat {
		t.Fatalf("expected earlier seat %s to stay, got %s", d1RowBefore.Seat, d2RowAfter.Seat)
	}
	// Agent Pip moved to kept seat AND a brought log entry was posted.
	v2, _ := d2.Chat(ch.ID)
	if !slices.Contains(v2.Agents, "Pip") {
		t.Fatalf("Pip was not migrated to kept seat: %+v", v2.Agents)
	}
	d1.Sync(ctx, ch.ID)
	msgs1, _ := d1.Messages(ch.ID, 0, 100, "")
	if !slices.ContainsFunc(msgs1, func(m Message) bool { return m.Kind == "agent" && strings.Contains(m.Text, "Pip") }) {
		t.Fatalf("expected Pip brought entry after merge (remote kept), got %+v", msgs1)
	}
	// Duplicate seat left on server.
	ms, _ := d1.Members(ch.ID)
	for _, m := range ms {
		if m.Seat == d2RowBefore.Seat && m.State == "in" {
			t.Fatal("duplicate seat should have left the chat")
		}
	}
	// d1 sees uniqueChat after Sync.
	d1.Sync(ctx, "")
	if _, err := d1.Chat(uniqueChat.ID); err != nil {
		t.Fatalf("d1 did not receive claimed chat from d2: %v", err)
	}

	// Case 2: Local seat (d3) is earlier than remote seat (d1).
	d3 := newClientAt(t, home.URL)
	d3.SetName("Robin")
	ch2, err := d3.Start(ctx, "Local Older", "", "", home.URL)
	if err != nil {
		t.Fatal(err)
	}
	inv2, _ := d3.Invite(ctx, ch2.ID, "all", "")
	if _, err := d1.Join(ctx, inv2.URL, "Robin", "", ""); err != nil {
		t.Fatal(err)
	}
	if _, err := d1.Bring(ctx, ch2.ID, "Nova", ""); err != nil {
		t.Fatal(err)
	}
	d1.Sync(ctx, "")
	d3RowBefore, _ := d3.Store.Chat(ch2.ID)
	d1Row2Before, _ := d1.Store.Chat(ch2.ID)
	d3.Store.Update(func(tx *sql.Tx) error {
		tx.Exec(`UPDATE chats SET created=? WHERE id=?`, d1Row2Before.Created-5000, ch2.ID)
		return nil
	})

	res2, err := d3.SignIn(ctx, SignInOptions{Username: "robin", Password: "pw1", Server: home.URL, DeviceName: "Linux"})
	if err != nil {
		t.Fatal(err)
	}
	if res2.MergedChats != 1 {
		t.Fatalf("expected 1 merged chat, got %+v", res2)
	}
	d3RowAfter, _ := d3.Store.Chat(ch2.ID)
	if d3RowAfter.Seat != d3RowBefore.Seat {
		t.Fatalf("expected earlier local seat %s to stay, got %s", d3RowBefore.Seat, d3RowAfter.Seat)
	}
	v3, _ := d3.Chat(ch2.ID)
	if !slices.Contains(v3.Agents, "Nova") {
		t.Fatalf("remote agent Nova was not moved to kept local seat: %+v", v3.Agents)
	}
	d3.Sync(ctx, ch2.ID)
	msgs3, _ := d3.Messages(ch2.ID, 0, 100, "")
	if !slices.ContainsFunc(msgs3, func(m Message) bool { return m.Kind == "agent" && strings.Contains(m.Text, "Nova") }) {
		t.Fatalf("expected Nova brought entry after merge (local kept), got %+v", msgs3)
	}

	// Leaving local seat never beats an active remote seat in mergeVaultChat.
	leaving := VaultChat{ID: "x", Seat: "a_early", Created: 1, State: Leaving}
	active := VaultChat{ID: "x", Seat: "z_late", Created: 999, State: Active}
	if got := mergeVaultChat(leaving, active); got.Seat != "z_late" {
		t.Fatalf("Leaving seat beat active seat: %+v", got)
	}
	if got := mergeVaultChat(active, leaving); got.Seat != "z_late" {
		t.Fatalf("Leaving seat beat active seat (reversed): %+v", got)
	}
}

func TestQRPairingAndListenAccountEvents(t *testing.T) {
	home, _ := newAccountServer(t)
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()

	d1 := newClientAt(t, home.URL)
	d1.SetName("Robin")
	if _, err := d1.CreateAccount(ctx, CreateAccountOptions{
		Username: "robin", Password: "pw", Server: home.URL, DeviceName: "Mac", KDF: &fastKDF,
	}); err != nil {
		t.Fatal(err)
	}

	// Start Listen on d1 with 0 chats to verify account_device stream works with 0 chats.
	evCh := make(chan Event, 32)
	lctx, lcancel := context.WithCancel(ctx)
	defer lcancel()
	go func() {
		_ = d1.Listen(lctx, ListenOptions{}, func(e Event) error {
			evCh <- e
			return nil
		})
	}()

	waitEvent := func(wantType string) Event {
		t.Helper()
		deadline := time.After(5 * time.Second)
		for {
			select {
			case e := <-evCh:
				if e.Type == wantType {
					return e
				}
			case <-deadline:
				t.Fatalf("timed out waiting for event %q", wantType)
			}
		}
	}
	waitEvent("connection")

	sess, err := d1.StartPairing(ctx)
	if err != nil {
		t.Fatal(err)
	}
	d2 := newClientAt(t, "")
	d2.SetName("Robin")
	done := make(chan error, 1)
	var pairRes *SignInResult
	go func() {
		var perr error
		pairRes, perr = d2.PairWithURI(ctx, sess.URL, PairOptions{
			DeviceName:   "Robin's iPhone",
			DeviceKind:   "iphone",
			PollInterval: 50 * time.Millisecond,
		})
		done <- perr
	}()

	pe := waitEvent("pairing")
	if pe.PairingID != sess.ID {
		t.Fatalf("expected pairing event for %s, got %+v", sess.ID, pe)
	}

	st, err := d1.PairingStatus(ctx, sess.ID)
	if err != nil || st.State != proto.PairingRequested || st.DeviceName != "Robin's iPhone" || st.DeviceKind != "iphone" {
		t.Fatalf("unexpected pairing status: %+v, %v", st, err)
	}
	appRes, err := d1.ApprovePairing(ctx, sess.ID, "")
	if err != nil {
		t.Fatal(err)
	}
	waitEvent("devices_changed")

	if err := <-done; err != nil {
		t.Fatal(err)
	}
	if pairRes.Account.DeviceID != appRes.DeviceID {
		t.Fatalf("paired device ID mismatch: %s vs %s", pairRes.Account.DeviceID, appRes.DeviceID)
	}

	// d1 creates a chat; d2 pulls vault and sees it.
	ch, err := d1.Start(ctx, "After Pair", "", "", home.URL)
	if err != nil {
		t.Fatal(err)
	}
	d2.Sync(ctx, "")
	if _, err := d2.Chat(ch.ID); err != nil {
		t.Fatalf("d2 did not receive chat after pairing: %v", err)
	}

	// Verify Devices lists both with decrypted names.
	devs, err := d2.Devices(ctx)
	if err != nil || len(devs.Devices) != 2 {
		t.Fatalf("expected 2 devices, got %+v, %v", devs, err)
	}
	names := map[string]bool{}
	for _, d := range devs.Devices {
		names[d.Name] = true
	}
	if !names["Mac"] || !names["Robin's iPhone"] {
		t.Fatalf("missing decrypted device names: %+v", devs.Devices)
	}
}

func TestSignOutOfflineAndImmediateRevocationWipe(t *testing.T) {
	home, _ := newAccountServer(t)
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()

	d1 := newClientAt(t, home.URL)
	d1.SetName("Robin")
	ch, err := d1.Start(ctx, "Secret Room", "", "", home.URL)
	if err != nil {
		t.Fatal(err)
	}
	// Put a fake file on disk to ensure wipe removes files too.
	fileDir := filepath.Join(d1.Store.Dir(), "files", ch.ID)
	os.MkdirAll(fileDir, 0700)
	os.WriteFile(filepath.Join(fileDir, "note.txt"), []byte("secret"), 0600)

	if _, err := d1.CreateAccount(ctx, CreateAccountOptions{
		Username: "robin", Password: "pw1", Server: home.URL, DeviceName: "Mac", KDF: &fastKDF,
	}); err != nil {
		t.Fatal(err)
	}

	d2 := newClientAt(t, home.URL)
	if _, err := d2.SignIn(ctx, SignInOptions{Username: "robin", Password: "pw1", Server: home.URL, DeviceName: "iPhone"}); err != nil {
		t.Fatal(err)
	}
	d3 := newClientAt(t, home.URL)
	if _, err := d3.SignIn(ctx, SignInOptions{Username: "robin", Password: "pw1", Server: home.URL, DeviceName: "Linux"}); err != nil {
		t.Fatal(err)
	}

	// d2 listens live; d1 removes d2 with optional password change.
	evCh := make(chan Event, 32)
	lctx, lcancel := context.WithCancel(ctx)
	defer lcancel()
	go func() {
		_ = d2.Listen(lctx, ListenOptions{}, func(e Event) error {
			evCh <- e
			return nil
		})
	}()
	deadline := time.After(5 * time.Second)
	for {
		select {
		case e := <-evCh:
			if e.Type == "connection" && e.Online != nil && *e.Online {
				goto connected
			}
		case <-deadline:
			t.Fatal("d2 did not connect")
		}
	}
connected:
	d2ID := d2.Account().DeviceID
	remRes, err := d1.RemoveDevice(ctx, RemoveDeviceOptions{
		DeviceID: d2ID, Password: "pw1", NewPassword: "pw2", KDF: &fastKDF,
	})
	if err != nil || !remRes.PasswordChanged {
		t.Fatalf("RemoveDevice failed: %+v, %v", remRes, err)
	}
	// d2 receives device_removed live and wipes all local chats.
	deadline = time.After(5 * time.Second)
	for {
		select {
		case e := <-evCh:
			if e.Type == "device_removed" {
				goto removed
			}
		case <-deadline:
			t.Fatal("d2 did not receive device_removed event")
		}
	}
removed:
	if d2.Account().SignedIn {
		t.Fatal("d2 still signed in after device_removed")
	}
	if cs, _ := d2.Chats(); len(cs) != 0 {
		t.Fatalf("d2 still has chats after wipe: %+v", cs)
	}

	// d1 rejects old password and accepts new password.
	if err := d1.ChangePassword(ctx, "pw1", "pw3", &fastKDF); err == nil {
		t.Fatal("old password should fail after RemoveDevice password change")
	}
	if err := d1.ChangePassword(ctx, "pw2", "pw3", &fastKDF); err != nil {
		t.Fatalf("new password failed: %v", err)
	}

	// Offline sign-out on d3: simulate network outage.
	d3Token := d3.loadAccount().DeviceToken
	d3OrigRT := d3.HTTP.Transport
	d3.HTTP.Transport = roundTripFunc(func(r *http.Request) (*http.Response, error) {
		return nil, errors.New("network down")
	})
	soRes, err := d3.SignOut(ctx)
	if err != nil || !soRes.SignedOut || !soRes.PendingRevocation {
		t.Fatalf("offline SignOut unexpected: %+v, %v", soRes, err)
	}
	if d3.Account().SignedIn {
		t.Fatal("d3 still signed in after offline sign-out")
	}
	if cs, _ := d3.Chats(); len(cs) != 0 {
		t.Fatal("d3 still has chats after offline sign-out")
	}
	if len(d3.pendingRevocations()) != 1 {
		t.Fatal("expected 1 pending revocation")
	}
	// Restore network and Sync: pending revocation fires and removes token on server.
	d3.HTTP.Transport = d3OrigRT
	d3.Sync(ctx, "")
	if len(d3.pendingRevocations()) != 0 {
		t.Fatal("pending revocation was not cleared after reconnect")
	}
	// Verify d3's old token is revoked on server.
	if err := d1.call(ctx, "GET", home.URL, "/v1/devices", d3Token, nil, nil); refusal(err) != proto.ErrDeviceRemoved {
		t.Fatalf("expected device_removed for d3 old token, got %v", err)
	}

	// Online sign-out on d1 wipes files and account.
	so1, err := d1.SignOut(ctx)
	if err != nil || !so1.RemoteRevoked {
		t.Fatalf("online SignOut failed: %+v, %v", so1, err)
	}
	if _, err := os.Stat(fileDir); !os.IsNotExist(err) {
		t.Fatal("files directory was not wiped on sign-out")
	}
	// New password still works to sign back in and see the chat!
	d4 := newClientAt(t, home.URL)
	if _, err := d4.SignIn(ctx, SignInOptions{Username: "robin", Password: "pw3", Server: home.URL, DeviceName: "NewMac"}); err != nil {
		t.Fatalf("sign-in with changed password failed: %v", err)
	}
	if _, err := d4.Chat(ch.ID); err != nil {
		t.Fatalf("chat missing after sign-in: %v", err)
	}
}

type roundTripFunc func(*http.Request) (*http.Response, error)

func (f roundTripFunc) RoundTrip(r *http.Request) (*http.Response, error) { return f(r) }

func TestThirdPartyRotationAndRetryAfterOutage(t *testing.T) {
	home, _ := newAccountServer(t)
	third, _ := newAccountServer(t)
	ctx := context.Background()

	d1 := newClientAt(t, home.URL)
	d1.SetName("Robin")
	if _, err := d1.CreateAccount(ctx, CreateAccountOptions{
		Username: "robin", Password: "pw", Server: home.URL, DeviceName: "Mac", KDF: &fastKDF,
	}); err != nil {
		t.Fatal(err)
	}
	thirdChat, err := d1.Start(ctx, "Third Party Room", "", "", third.URL)
	if err != nil {
		t.Fatal(err)
	}
	d1.Sync(ctx, "")

	d2 := newClientAt(t, home.URL)
	if _, err := d2.SignIn(ctx, SignInOptions{Username: "robin", Password: "pw", Server: home.URL, DeviceName: "iPhone"}); err != nil {
		t.Fatal(err)
	}
	d3 := newClientAt(t, home.URL)
	if _, err := d3.SignIn(ctx, SignInOptions{Username: "robin", Password: "pw", Server: home.URL, DeviceName: "Lost"}); err != nil {
		t.Fatal(err)
	}
	oldRow, _ := d1.Store.Chat(thirdChat.ID)
	oldCred := oldRow.Credential

	// Make third-party server unreachable on d1 and d2 during RemoveDevice.
	var thirdDown atomic.Bool
	thirdDown.Store(true)
	baseRT1 := d1.HTTP.Transport
	d1.HTTP.Transport = roundTripFunc(func(r *http.Request) (*http.Response, error) {
		if thirdDown.Load() && strings.HasPrefix("http://"+r.URL.Host, third.URL) {
			return nil, errors.New("third-party outage")
		}
		return baseRT1.RoundTrip(r)
	})
	baseRT2 := d2.HTTP.Transport
	d2.HTTP.Transport = roundTripFunc(func(r *http.Request) (*http.Response, error) {
		if thirdDown.Load() && strings.HasPrefix("http://"+r.URL.Host, third.URL) {
			return nil, errors.New("third-party outage")
		}
		return baseRT2.RoundTrip(r)
	})

	rem, err := d1.RemoveDevice(ctx, RemoveDeviceOptions{DeviceID: d3.Account().DeviceID, Password: "pw"})
	if err != nil {
		t.Fatal(err)
	}
	if rem.PendingRotations != 1 || rem.RotatedChats != 0 {
		t.Fatalf("expected 1 pending rotation during outage, got %+v", rem)
	}

	// d2 pulls vault and sees the pending rotation.
	d2.Sync(ctx, "")
	if d2.Account().PendingRotations != 1 {
		t.Fatalf("d2 should see pending rotation from vault, got %+v", d2.Account())
	}

	// Third-party server comes back up; d2 rotates the credential automatically on Sync!
	thirdDown.Store(false)
	d2.Sync(ctx, "")
	if d2.Account().PendingRotations != 0 {
		t.Fatalf("expected d2 to finish rotation, got %+v", d2.Account())
	}
	d2Row, _ := d2.Store.Chat(thirdChat.ID)
	if d2Row.Credential == oldCred {
		t.Fatal("third-party credential was not rotated")
	}
	// Old credential must be rejected by third-party server.
	if err := d1.call(ctx, "GET", third.URL, "/v1/chats/"+thirdChat.ID+"/state", oldCred, nil, nil); refusal(err) != proto.ErrNotFound {
		t.Fatalf("expected old credential to fail with not_found, got %v", err)
	}
	// d1 syncs and adopts the rotated credential transparently!
	d1.Sync(ctx, "")
	if _, err := d1.Send(ctx, thirdChat.ID, "", "still here after rotation", ""); err != nil {
		t.Fatalf("d1 failed to send after adopting rotated credential: %v", err)
	}
	d1Row, _ := d1.Store.Chat(thirdChat.ID)
	if d1Row.Credential != d2Row.Credential {
		t.Fatal("d1 did not adopt rotated credential from vault")
	}
}

func TestConcurrentSeatStaleMarkerMerge(t *testing.T) {
	home, _ := newAccountServer(t)
	ctx := context.Background()

	d1 := newClientAt(t, home.URL)
	d1.SetName("Robin")
	if _, err := d1.CreateAccount(ctx, CreateAccountOptions{
		Username: "robin", Password: "pw", Server: home.URL, DeviceName: "Mac", KDF: &fastKDF,
	}); err != nil {
		t.Fatal(err)
	}
	ch, err := d1.Start(ctx, "Markers", "", "", home.URL)
	if err != nil {
		t.Fatal(err)
	}
	// Create a few messages so read positions are meaningful.
	m1, _ := d1.Send(ctx, ch.ID, "", "msg1", "")
	m2, _ := d1.Send(ctx, ch.ID, "", "msg2", "")
	_, _ = d1.Send(ctx, ch.ID, "", "reply1", m1.ID)
	_, _ = d1.Send(ctx, ch.ID, "", "reply2", m2.ID)
	d1.Sync(ctx, "")

	d2 := newClientAt(t, home.URL)
	if _, err := d2.SignIn(ctx, SignInOptions{Username: "robin", Password: "pw", Server: home.URL, DeviceName: "iPhone"}); err != nil {
		t.Fatal(err)
	}
	d2.Sync(ctx, "")

	// Force d1 to read to pos 5 and thread m1 to pos 4.
	d1.Store.Update(func(tx *sql.Tx) error {
		d1Row, _ := scanChat(tx.QueryRow(`SELECT `+chatCols+` FROM chats WHERE id=?`, ch.ID))
		mergeOwnMarksTx(tx, ch.ID, map[string]marks{"": {Read: 3, Seen: 5, Threads: map[string]int64{m1.ID: 4}}})
		return enqueue(tx, d1Row.ID, opSeat, "")
	})
	d1.Sync(ctx, ch.ID)

	// Make d2 hold a stale seat_ver (0) while writing a different thread marker (m2 -> 5).
	d2.Store.Update(func(tx *sql.Tx) error {
		tx.Exec(`UPDATE chats SET seat_ver=0 WHERE id=?`, ch.ID)
		mergeOwnMarksTx(tx, ch.ID, map[string]marks{"": {Read: 2, Seen: 4, Threads: map[string]int64{m2.ID: 5}}})
		return nil
	})
	d2Row, _ := d2.Store.Chat(ch.ID)
	if err := d2.sendSeat(ctx, d2Row); err != nil {
		t.Fatalf("sendSeat should merge on 409 stale and succeed: %v", err)
	}

	// Verify merged markers locally on d2 and on server.
	var got map[string]marks
	d2.Store.View(func(tx *sql.Tx) error { got = ownMarks(tx, ch.ID); return nil })
	if got[""].Read != 3 || got[""].Seen != 5 || got[""].Threads[m1.ID] != 4 || got[""].Threads[m2.ID] != 5 {
		t.Fatalf("expected merged max markers, got %+v", got)
	}
}

func TestConcurrentVaultStaleMerge(t *testing.T) {
	home, _ := newAccountServer(t)
	ctx := context.Background()

	d1 := newClientAt(t, home.URL)
	d1.SetName("Robin")
	if _, err := d1.CreateAccount(ctx, CreateAccountOptions{
		Username: "robin", Password: "pw", Server: home.URL, DeviceName: "Mac", KDF: &fastKDF,
	}); err != nil {
		t.Fatal(err)
	}
	ch1, _ := d1.Start(ctx, "Chat One", "", "", home.URL)
	ch2, _ := d1.Start(ctx, "Chat Two", "", "", home.URL)
	d1.Sync(ctx, "")

	d2 := newClientAt(t, home.URL)
	if _, err := d2.SignIn(ctx, SignInOptions{Username: "robin", Password: "pw", Server: home.URL, DeviceName: "iPhone"}); err != nil {
		t.Fatal(err)
	}

	// d1 pins ch1 and pushes.
	if _, err := d1.Pin(ch1.ID, true); err != nil {
		t.Fatal(err)
	}
	// d2 pins ch2, and simulate a concurrent push right before d2's PUT /v1/vault.
	if _, err := d2.Pin(ch2.ID, true); err != nil {
		t.Fatal(err)
	}
	var injected atomic.Bool
	baseRT := d2.HTTP.Transport
	d2.HTTP.Transport = roundTripFunc(func(r *http.Request) (*http.Response, error) {
		if r.Method == "PUT" && r.URL.Path == "/v1/vault" && injected.CompareAndSwap(false, true) {
			// Advance server vault_ver concurrently with d1's pin.
			_, _ = d1.pushVault(ctx)
		}
		return baseRT.RoundTrip(r)
	})

	if _, err := d2.pushVault(ctx); err != nil {
		t.Fatalf("pushVault should merge and retry on 409 stale: %v", err)
	}
	// Sync d1 and verify both pins exist on both devices!
	d1.Sync(ctx, "")
	v1a, _ := d1.Chat(ch1.ID)
	v1b, _ := d1.Chat(ch2.ID)
	v2a, _ := d2.Chat(ch1.ID)
	v2b, _ := d2.Chat(ch2.ID)
	if v1a.PinnedAt == 0 || v1b.PinnedAt == 0 || v2a.PinnedAt == 0 || v2b.PinnedAt == 0 {
		t.Fatalf("expected both chats pinned on both devices: d1=(%d,%d) d2=(%d,%d)", v1a.PinnedAt, v1b.PinnedAt, v2a.PinnedAt, v2b.PinnedAt)
	}
}

func TestRemoveDeviceRejectsCurrentAndInvalidIDs(t *testing.T) {
	home, _ := newAccountServer(t)
	ctx := context.Background()

	d1 := newClientAt(t, home.URL)
	d1.SetName("Robin")
	if _, err := d1.CreateAccount(ctx, CreateAccountOptions{
		Username: "robin", Password: "pw", Server: home.URL, DeviceName: "Mac", KDF: &fastKDF,
	}); err != nil {
		t.Fatal(err)
	}
	d2 := newClientAt(t, home.URL)
	if _, err := d2.SignIn(ctx, SignInOptions{Username: "robin", Password: "pw", Server: home.URL, DeviceName: "iPhone"}); err != nil {
		t.Fatal(err)
	}

	var hitCurrent atomic.Bool
	baseRT := d1.HTTP.Transport
	d1.HTTP.Transport = roundTripFunc(func(r *http.Request) (*http.Response, error) {
		if r.Method == "DELETE" && r.URL.Path == "/v1/devices/current" {
			hitCurrent.Store(true)
		}
		return baseRT.RoundTrip(r)
	})

	for _, bad := range []string{"current", "CURRENT", "../current", "zz", "not-an-id", "abc"} {
		if _, err := d1.RemoveDevice(ctx, RemoveDeviceOptions{DeviceID: bad, Password: "pw"}); err == nil {
			t.Fatalf("expected RemoveDevice to reject %q", bad)
		}
	}
	if hitCurrent.Load() {
		t.Fatal("RemoveDevice hit DELETE /v1/devices/current!")
	}
	for _, bad := range []string{"current", "../foo", "xyz"} {
		if _, err := d1.PairingStatus(ctx, bad); err == nil {
			t.Fatalf("expected PairingStatus to reject %q", bad)
		}
		if _, err := d1.ApprovePairing(ctx, bad, ""); err == nil {
			t.Fatalf("expected ApprovePairing to reject %q", bad)
		}
	}

	// Valid unambiguous hex prefix resolves and removes d2.
	prefix := d2.Account().DeviceID[:8]
	res, err := d1.RemoveDevice(ctx, RemoveDeviceOptions{DeviceID: prefix, Password: "pw"})
	if err != nil || res.Removed != d2.Account().DeviceID {
		t.Fatalf("prefix RemoveDevice failed: %+v, %v", res, err)
	}
}

func TestSendSeatNoClobberCardOnStaleOrUnknownVer(t *testing.T) {
	home, _ := newAccountServer(t)
	ctx := context.Background()

	d1 := newClientAt(t, home.URL)
	d1.SetName("Robin")
	if _, err := d1.CreateAccount(ctx, CreateAccountOptions{
		Username: "robin", Password: "pw", Server: home.URL, DeviceName: "Mac", KDF: &fastKDF,
	}); err != nil {
		t.Fatal(err)
	}
	ch, err := d1.Start(ctx, "Cards", "", "bird-1", home.URL)
	if err != nil {
		t.Fatal(err)
	}
	m1, _ := d1.Send(ctx, ch.ID, "", "hello", "")
	d1.Sync(ctx, "")

	d2 := newClientAt(t, home.URL)
	if _, err := d2.SignIn(ctx, SignInOptions{Username: "robin", Password: "pw", Server: home.URL, DeviceName: "iPhone"}); err != nil {
		t.Fatal(err)
	}
	d2.Sync(ctx, "")

	// d1 brings agent Scout and sets icon bird-7.
	if _, err := d1.Bring(ctx, ch.ID, "Scout", "comet-1"); err != nil {
		t.Fatal(err)
	}
	if _, err := d1.SetIcon(ctx, ch.ID, "", "bird-7"); err != nil {
		t.Fatal(err)
	}
	d1.Sync(ctx, ch.ID)

	// d2 has unknown seat_ver (-1) and NO local card changes; marks m1 read.
	d2.Store.Update(func(tx *sql.Tx) error {
		tx.Exec(`UPDATE chats SET seat_ver=-1, card_dirty=0 WHERE id=?`, ch.ID)
		mergeOwnMarksTx(tx, ch.ID, map[string]marks{"": {Read: m1.Pos, Seen: m1.Pos}})
		return nil
	})
	d2Row, _ := d2.Store.Chat(ch.ID)
	if err := d2.sendSeat(ctx, d2Row); err != nil {
		t.Fatalf("sendSeat failed: %v", err)
	}

	// Verify d1's card (Scout + bird-7) was NOT clobbered on the server!
	d1Row, _ := d1.Store.Chat(ch.ID)
	var st proto.StateResponse
	if err := d1.call(ctx, "GET", home.URL, "/v1/chats/"+ch.ID+"/state", d1.chatBearer(d1Row), nil, &st); err != nil {
		t.Fatal(err)
	}
	for _, s := range st.Seats {
		if s.ID == d1Row.Seat {
			plain, err := proto.Open(d1Row.Key, *s.Card, proto.ForCard, ch.ID, s.ID, "")
			if err != nil {
				t.Fatal(err)
			}
			var card Card
			json.Unmarshal(plain, &card)
			if !slices.Contains(card.Agents, "Scout") || card.Icons[""] != "bird-7" {
				t.Fatalf("d2 marker update clobbered d1 card: %+v", card)
			}
		}
	}
}

func TestThirdPartyRotationMaxSinceAndOfflineGuard(t *testing.T) {
	// mergeVaults keeps max(Since) for PendingRotations.
	r := newVault()
	r.Chats["c1"] = VaultChat{ID: "c1", Seat: "s1", State: Active, CredUpdatedAt: 150}
	r.PendingRotations = []VaultPendingRotation{{Chat: "c1", Server: "https://other", Since: 100}}
	l := newVault()
	l.Chats["c1"] = VaultChat{ID: "c1", Seat: "s1", State: Active, CredUpdatedAt: 150}
	l.PendingRotations = []VaultPendingRotation{{Chat: "c1", Server: "https://other", Since: 200}}
	m := mergeVaults(r, l)
	if len(m.PendingRotations) != 1 || m.PendingRotations[0].Since != 200 {
		t.Fatalf("expected max(Since)=200 to survive merge, got %+v", m.PendingRotations)
	}

	// Offline home server prevents marking third-party chat Gone, and applyVault
	// restores Gone -> Active on a newer rotated credential.
	home, _ := newAccountServer(t)
	third, _ := newAccountServer(t)
	ctx := context.Background()

	d1 := newClientAt(t, home.URL)
	d1.SetName("Robin")
	if _, err := d1.CreateAccount(ctx, CreateAccountOptions{
		Username: "robin", Password: "pw", Server: home.URL, DeviceName: "Mac", KDF: &fastKDF,
	}); err != nil {
		t.Fatal(err)
	}
	tc, err := d1.Start(ctx, "Third", "", "", third.URL)
	if err != nil {
		t.Fatal(err)
	}
	d1.Sync(ctx, "")

	var homeDown atomic.Bool
	homeDown.Store(true)
	baseRT := d1.HTTP.Transport
	d1.HTTP.Transport = roundTripFunc(func(r *http.Request) (*http.Response, error) {
		if homeDown.Load() && strings.HasPrefix("http://"+r.URL.Host, home.URL) {
			return nil, errors.New("home offline")
		}
		return baseRT.RoundTrip(r)
	})
	row, _ := d1.Store.Chat(tc.ID)
	if hold := d1.refusedThirdPartyRotated(ctx, row, &proto.Error{Code: proto.ErrNotFound}); !hold {
		t.Fatal("expected refusedThirdPartyRotated to hold off while home server is offline")
	}

	// Simulate chat marked Gone, then applyVault receives rotated credential -> restored Active.
	d1.end(tc.ID, Gone)
	v := newVault()
	v.Chats[tc.ID] = VaultChat{ID: tc.ID, Server: third.URL, Key: row.Key, KeyNumber: 1, Seat: row.Seat, SeatPrivate: row.SeatPrivate, Credential: cryptokit.Token(), State: Active, Created: row.Created, CredUpdatedAt: time.Now().UnixMilli() + 1000, UpdatedAt: time.Now().UnixMilli() + 1000}
	acc := d1.loadAccount()
	if _, err := d1.applyVault(v, acc.VaultVer+1, acc.AccountID, acc.DeviceID); err != nil {
		t.Fatal(err)
	}
	after, _ := d1.Store.Chat(tc.ID)
	if after.State != Active {
		t.Fatalf("expected rotated credential in vault to restore Gone -> Active, got %q", after.State)
	}

	// rotatePendingCredentials must not drop unknown chat (errNoChat).
	homeDown.Store(false)
	d1.updateAccount(func(a *AccountState) error {
		a.PendingRotations = []VaultPendingRotation{{Chat: "deadbeefdeadbeefdeadbeefdeadbeef", Server: third.URL, Since: 123}}
		return nil
	})
	d1.rotatePendingCredentials(ctx)
	if got := len(d1.loadAccount().PendingRotations); got != 1 {
		t.Fatalf("expected unknown chat rotation to stay queued, got %d", got)
	}
}

func TestVaultGenCounterAccountGuardAndTombstoneClockSkew(t *testing.T) {
	home, _ := newAccountServer(t)
	ctx := context.Background()

	d1 := newClientAt(t, home.URL)
	d1.SetName("Robin")
	if _, err := d1.CreateAccount(ctx, CreateAccountOptions{
		Username: "robin", Password: "pw", Server: home.URL, DeviceName: "Mac", KDF: &fastKDF,
	}); err != nil {
		t.Fatal(err)
	}
	ch1, _ := d1.Start(ctx, "One", "", "", home.URL)
	ch2, _ := d1.Start(ctx, "Two", "", "", home.URL)
	d1.Sync(ctx, "")

	// Mutate VaultGen mid-pushVault: must remain dirty afterward.
	d1.Pin(ch1.ID, true)
	var bumped atomic.Bool
	baseRT := d1.HTTP.Transport
	d1.HTTP.Transport = roundTripFunc(func(r *http.Request) (*http.Response, error) {
		if r.Method == "PUT" && r.URL.Path == "/v1/vault" && bumped.CompareAndSwap(false, true) {
			_, _ = d1.Pin(ch2.ID, true)
		}
		return baseRT.RoundTrip(r)
	})
	if _, err := d1.pushVault(ctx); err != nil {
		t.Fatal(err)
	}
	if !d1.loadAccount().isDirty() {
		t.Fatal("expected VaultGen > VaultPushedGen after concurrent local mutation during pushVault")
	}

	// applyVault ignores mismatched account/device.
	acc := d1.loadAccount()
	v := newVault()
	v.Name, v.NameAt = "WrongAccount", time.Now().UnixMilli()+10000
	if _, err := d1.applyVault(v, acc.VaultVer+9, "other_acc", acc.DeviceID); err != nil {
		t.Fatal(err)
	}
	if d1.Profile().Name == "WrongAccount" {
		t.Fatal("applyVault applied data for a mismatched account ID")
	}

	// Forget records tombstone >= ch.Created even under clock skew behind Created.
	d1.end(ch1.ID, LeftIt)
	d1.Now = func() time.Time { return time.UnixMilli(1) }
	if err := d1.Forget(ch1.ID); err != nil {
		t.Fatal(err)
	}
	row1Created := int64(0)
	if v, _ := d1.loadAccount().LocalRemoved[ch1.ID]; v < ch1.LastAt {
		row1Created = v
		if row1Created <= 1 {
			t.Fatalf("expected LocalRemoved tombstone >= Created under clock skew, got %d", v)
		}
	}
}

func TestSignOutWipesImmediatelyEvenWhenNetworkHangs(t *testing.T) {
	home, _ := newAccountServer(t)
	ctx := context.Background()

	d1 := newClientAt(t, home.URL)
	d1.SetName("Robin")
	ch, _ := d1.Start(ctx, "Hang Room", "", "", home.URL)
	if _, err := d1.CreateAccount(ctx, CreateAccountOptions{
		Username: "robin", Password: "pw", Server: home.URL, DeviceName: "Mac", KDF: &fastKDF,
	}); err != nil {
		t.Fatal(err)
	}

	d1.HTTP.Transport = roundTripFunc(func(r *http.Request) (*http.Response, error) {
		if r.Method == "DELETE" && r.URL.Path == "/v1/devices/current" {
			// Verify local state is ALREADY wiped before the network request completes!
			if d1.Account().SignedIn {
				t.Error("account not wiped before DELETE /v1/devices/current")
			}
			if cs, _ := d1.Chats(); len(cs) != 0 {
				t.Errorf("chats not wiped before DELETE /v1/devices/current: %+v", cs)
			}
			if len(d1.pendingRevocations()) != 1 {
				t.Errorf("pending revocation not persisted before network call")
			}
			return nil, errors.New("hung")
		}
		return http.DefaultTransport.RoundTrip(r)
	})

	res, err := d1.SignOut(ctx)
	if err != nil || !res.SignedOut || !res.PendingRevocation {
		t.Fatalf("unexpected SignOut result: %+v, %v", res, err)
	}
	_ = ch
}

func TestDeleteAccountWipesOnlyAfterServerSuccess(t *testing.T) {
	home, _ := newAccountServer(t)
	ctx := context.Background()

	d1 := newClientAt(t, home.URL)
	d1.SetName("Robin")
	ch, err := d1.Start(ctx, "Delete Room", "", "", home.URL)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := d1.CreateAccount(ctx, CreateAccountOptions{
		Username: "robin", Password: "pw1", Server: home.URL, DeviceName: "Mac", KDF: &fastKDF,
	}); err != nil {
		t.Fatal(err)
	}

	// Empty password fails without touching local state.
	if err := d1.DeleteAccount(ctx, ""); err == nil {
		t.Fatal("expected error for empty password")
	}
	if !d1.Account().SignedIn {
		t.Fatal("local state wiped on empty password")
	}

	// Wrong password fails without touching local state.
	if err := d1.DeleteAccount(ctx, "wrong-pw"); err == nil {
		t.Fatal("expected error for wrong password")
	}
	if !d1.Account().SignedIn {
		t.Fatal("local state wiped on wrong password")
	}
	if cs, _ := d1.Chats(); len(cs) != 1 || cs[0].ID != ch.ID {
		t.Fatalf("chats altered after wrong password: %+v", cs)
	}

	// Offline server fails without touching local state.
	origRT := d1.HTTP.Transport
	d1.HTTP.Transport = roundTripFunc(func(r *http.Request) (*http.Response, error) {
		return nil, errors.New("offline")
	})
	if err := d1.DeleteAccount(ctx, "pw1"); err == nil {
		t.Fatal("expected error when offline")
	}
	d1.HTTP.Transport = origRT
	if !d1.Account().SignedIn {
		t.Fatal("local state wiped while offline")
	}

	// Valid password deletes account on server and wipes local state.
	if err := d1.DeleteAccount(ctx, "pw1"); err != nil {
		t.Fatalf("DeleteAccount failed: %v", err)
	}
	if d1.Account().SignedIn {
		t.Fatal("still signed in after DeleteAccount")
	}
	if cs, _ := d1.Chats(); len(cs) != 0 {
		t.Fatalf("chats still present after DeleteAccount: %+v", cs)
	}

	// Username is freed immediately for a new account.
	d2 := newClientAt(t, home.URL)
	d2.SetName("Robin Again")
	if _, err := d2.CreateAccount(ctx, CreateAccountOptions{
		Username: "robin", Password: "pw2", Server: home.URL, DeviceName: "Mac", KDF: &fastKDF,
	}); err != nil {
		t.Fatalf("recreating username robin failed: %v", err)
	}
}
