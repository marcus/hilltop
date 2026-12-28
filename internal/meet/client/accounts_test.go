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
	"strconv"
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
	// The server forgets a code soon after it expires.
	forgotten := proto.FormatPairing(home.URL, cryptokit.Random(proto.SecretSize))
	if _, err := d2.RequestPairing(ctx, forgotten, PairOptions{}); err == nil || !strings.Contains(err.Error(), "This pairing code has expired") {
		t.Fatalf("a forgotten code says %v", err)
	}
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

// justins is a chat Marcus started, with Justin in it on one computer and
// Justin's agent Sorrel, which joined with its own link, on another.
func justins(t *testing.T) (home string, marcus, mac, studio *Client, chat string) {
	t.Helper()
	srv, _ := newAccountServer(t)
	marcus, mac, studio = newClientAt(t, srv.URL), newClientAt(t, srv.URL), newClientAt(t, srv.URL)
	chat = must(marcus.Start(ctx, "Tiny Kart", "Marcus", "", "")).ID
	must(mac.Join(ctx, must(marcus.Invite(ctx, chat, "all", "")).URL, "Justin", "", "bird-3"))
	must(studio.Join(ctx, must(mac.Invite(ctx, chat, "all", "")).URL, "", "Sorrel", ""))
	must(mac.Send(ctx, chat, "", "From the Mac", ""))
	return srv.URL, marcus, mac, studio, chat
}

func signUp(t *testing.T, c *Client, server string) {
	t.Helper()
	must(c.CreateAccount(ctx, CreateAccountOptions{Username: "justin", Password: "pw", Server: server, DeviceName: "First", KDF: &fastKDF}))
}

func signIn(t *testing.T, c *Client, server string) *SignInResult {
	t.Helper()
	return must(c.SignIn(ctx, SignInOptions{Username: "justin", Password: "pw", Server: server, DeviceName: "Second"}))
}

// justinSits checks that c holds the seat as Justin's, and says so to others.
func justinSits(t *testing.T, c *Client, chat, seat string) {
	t.Helper()
	ch := must(c.Store.Chat(chat))
	if ch.Seat != seat || ch.Person != "Justin" || ch.Owner != "" {
		t.Fatalf("seat %.8s (want %.8s), person %q, owner %q", ch.Seat, seat, ch.Person, ch.Owner)
	}
	var raw string
	var card Card
	c.Store.View(func(tx *sql.Tx) error {
		return tx.QueryRow(`SELECT card FROM members WHERE chat=? AND seat=?`, chat, seat).Scan(&raw)
	})
	if json.Unmarshal([]byte(raw), &card); card.Person != "Justin" || card.Owner != "" {
		t.Fatalf("own card: %s", raw)
	}
}

// everyoneSeesJustin syncs each client and checks how the seat reads there.
func everyoneSeesJustin(t *testing.T, chat, seat string, cs ...*Client) {
	t.Helper()
	for i, c := range cs {
		c.Sync(ctx, "")
		person, agent := false, false
		for _, m := range must(c.Members(chat)) {
			if strings.Contains(m.Label, "Marcus's agent") {
				t.Errorf("client %d: member %q", i, m.Label)
			}
			if m.Seat == seat && m.State == "in" {
				person = person || (m.Kind == "person" && m.Label == "Justin")
				agent = agent || (m.Agent == "Sorrel" && m.Label == "Sorrel (Justin's agent)")
			}
		}
		if !person || !agent {
			t.Errorf("client %d: Justin %v, Sorrel %v in %+v", i, person, agent, must(c.Members(chat)))
		}
		joined := false
		for _, m := range must(c.Messages(chat, 0, 100, "")) {
			if strings.Contains(m.Text, "Marcus's agent") || (m.From != nil && strings.Contains(m.From.Label, "Marcus's agent")) {
				t.Errorf("client %d: line %q from %+v", i, m.Text, m.From)
			}
			joined = joined || (m.Kind == "joined" && strings.HasPrefix(m.Text, "Justin joined"))
		}
		if !joined {
			t.Errorf("client %d: no line says Justin joined", i)
		}
	}
}

// bothSpeak checks who a message is from by default and with the agent named.
func bothSpeak(t *testing.T, c *Client, chat string) {
	t.Helper()
	if m := must(c.Send(ctx, chat, "", "It's me", "")); m.From.Agent != "" || m.From.Label != "Justin" {
		t.Fatalf("Justin's message is from %+v", m.From)
	}
	if m := must(c.Send(ctx, chat, "Sorrel", "And me", "")); m.From.Label != "Sorrel (Justin's agent)" {
		t.Fatalf("Sorrel's message is from %+v", m.From)
	}
}

func TestSigningInWhereOnlyAnAgentSat(t *testing.T) {
	for name, earlier := range map[string]bool{"agent joined later": false, "agent's clock is behind": true} {
		t.Run(name, func(t *testing.T) {
			t.Parallel()
			home, marcus, mac, studio, chat := justins(t)
			seat, agentSeat := must(mac.Store.Chat(chat)).Seat, must(studio.Store.Chat(chat)).Seat
			if earlier {
				studio.Store.Update(func(tx *sql.Tx) error {
					_, err := tx.Exec(`UPDATE chats SET created=created-3600000`)
					return err
				})
			}
			signUp(t, mac, home)
			if res := signIn(t, studio, home); res.MergedChats != 1 {
				t.Fatalf("%+v", res)
			}
			justinSits(t, studio, chat, seat)
			bothSpeak(t, studio, chat)
			everyoneSeesJustin(t, chat, seat, studio, mac, marcus)
			justinSits(t, mac, chat, seat)
			for _, m := range must(marcus.Members(chat)) {
				if m.Seat == agentSeat && m.State == "in" {
					t.Error("the agent's old seat is still in the chat")
				}
			}
		})
	}
}

// The app goes on listening while an account takes over the seats of its chats,
// so it may ask with a key that is already or still refused.
func TestAChatDoesntEndWhileAnAccountTakesItOver(t *testing.T) {
	db := must(server.Open(filepath.Join(t.TempDir(), "server")))
	t.Cleanup(func() { db.Close() })
	handler := must(server.New(db)).Handler()
	var meanwhile func()
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if !strings.HasSuffix(r.URL.Path, "/claim") {
			handler.ServeHTTP(w, r)
			return
		}
		meanwhile()
		handler.ServeHTTP(w, r)
		meanwhile()
	}))
	t.Cleanup(ts.Close)

	robin, sam := newClientAt(t, ts.URL), newClientAt(t, ts.URL)
	robin.SetName("Robin")
	sam.SetName("Sam")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	must(sam.Join(ctx, must(robin.Invite(ctx, chat, "all", "")).URL, "", "", ""))
	robin.Sync(ctx, "")
	before, asked := must(robin.Store.Chat(chat)), 0
	meanwhile = func() {
		asked++
		robin.syncChat(ctx, chat, -1)
		// What was sent with the old key is answered late.
		if err := robin.call(ctx, "GET", ts.URL, "/v1/chats/"+chat+"/state", before.Credential, nil, nil); err != nil {
			robin.refused(ctx, before, err)
		}
		// What is written in that moment goes too.
		must(robin.Send(ctx, chat, "", "lap "+strconv.Itoa(asked), ""))
	}
	must(robin.CreateAccount(ctx, CreateAccountOptions{Username: "robin", Password: "pw", KDF: &fastKDF}))
	robin.Sync(ctx, "")
	if got := must(robin.Store.Chat(chat)).State; asked != 2 || got != Active {
		t.Fatalf("after %d looks the chat is %q", asked, got)
	}
	sam.Sync(ctx, "")
	said := ""
	for _, m := range must(sam.Messages(chat, 0, 20, "")) {
		if m.Kind == "message" {
			said += m.Text + ";"
		}
	}
	if said != "lap 1;lap 2;" {
		t.Fatalf("Sam has %q", said)
	}
	// One that really ends still does.
	meanwhile = func() {}
	must(sam.Leave(ctx, chat))
	must(robin.Leave(ctx, chat))
	if got := must(robin.Store.Chat(chat)).State; got == Active {
		t.Fatal("the chat never ends")
	}
}

func TestAChatThatOnlyLookedEndedNeverWinsAMerge(t *testing.T) {
	for _, state := range []string{Active, Leaving, LeftIt, Removed, Lost} {
		gone, other := VaultChat{Seat: "s", State: Gone, UpdatedAt: 9}, VaultChat{Seat: "s", State: state, UpdatedAt: 1}
		if a, b := mergeVaultChat(gone, other).State, mergeVaultChat(other, gone).State; a != state || b != state {
			t.Errorf("%s: %q and %q", state, a, b)
		}
	}
}

// Removing a device asks for new keys for chats on other servers. One that has
// ended there can't have one, and the devices don't go on telling each other.
func TestRemovingADeviceSettlesWhenAChatElsewhereHasEnded(t *testing.T) {
	home, _ := newAccountServer(t)
	third, _ := newAccountServer(t)
	mac, phone, lost := newClientAt(t, home.URL), newClientAt(t, home.URL), newClientAt(t, home.URL)
	mac.SetName("Robin")
	must(mac.CreateAccount(ctx, CreateAccountOptions{Username: "robin", Password: "pw", KDF: &fastKDF}))
	chat := must(mac.Start(ctx, "Tiny Kart", "", "", third.URL)).ID
	mac.Sync(ctx, "")
	for _, c := range []*Client{phone, lost} {
		must(c.SignIn(ctx, SignInOptions{Username: "robin", Password: "pw"}))
	}
	ch := must(mac.Store.Chat(chat))
	mac.endSeatDirect(ctx, mac.loadAccount(), ch.Server, ch.ID, ch.Seat, ch.SeatPrivate, ch.Credential, "")
	for _, c := range []*Client{mac, phone} {
		c.Sync(ctx, "")
		if state := must(c.Store.Chat(chat)).State; state != Gone {
			t.Fatalf("the chat is %q", state)
		}
	}
	must(mac.RemoveDevice(ctx, RemoveDeviceOptions{DeviceID: lost.Account().DeviceID, Password: "pw"}))
	round := func() int64 {
		for _, c := range []*Client{mac, phone} {
			c.Sync(ctx, "")
		}
		return mac.loadAccount().VaultVer
	}
	round()
	settled := round()
	for range 3 {
		if now := round(); now != settled {
			t.Fatalf("the vault went from version %d to %d with nothing to say", settled, now)
		}
	}
}

// A chat opened with a device link is refused once its seat belongs to an
// account, which looks the same as a chat that has ended. Signing in brings it
// back, and never ends it for the devices that still have it.
func TestSigningInBringsBackAChatThatOnlyLookedEnded(t *testing.T) {
	ts, _ := newAccountServer(t)
	mac, phone, sam := newClientAt(t, ts.URL), newClientAt(t, ts.URL), newClientAt(t, ts.URL)
	mac.SetName("Robin")
	sam.SetName("Sam")
	start := func(title string) string {
		t.Helper()
		chat := must(mac.Start(ctx, title, "", "", "")).ID
		must(phone.Join(ctx, must(mac.DeviceLink(ctx, chat)).URL, "", "", ""))
		return chat
	}
	kart, alone := start("Tiny Kart"), start("Notes")
	must(sam.Join(ctx, must(mac.Invite(ctx, kart, "all", "")).URL, "", "", ""))
	state := func(c *Client, chat string) string { t.Helper(); return must(c.Store.Chat(chat)).State }

	must(mac.CreateAccount(ctx, CreateAccountOptions{Username: "robin", Password: "pw", KDF: &fastKDF}))
	phone.Sync(ctx, "")
	if state(phone, kart) != Gone || state(phone, alone) != Gone {
		t.Fatalf("before signing in: %q and %q", state(phone, kart), state(phone, alone))
	}
	// One of them really does end while the phone is out.
	must(mac.Leave(ctx, alone))

	must(phone.SignIn(ctx, SignInOptions{Username: "robin", Password: "pw"}))
	mac.Sync(ctx, "")
	mac.SyncVault(ctx)
	if state(phone, kart) != Active || state(mac, kart) != Active {
		t.Fatalf("after signing in: phone %q, mac %q", state(phone, kart), state(mac, kart))
	}
	if state(phone, alone) == Active || state(mac, alone) == Active {
		t.Fatalf("the ended chat came back: phone %q, mac %q", state(phone, alone), state(mac, alone))
	}
	m := must(phone.Send(ctx, kart, "", "Back on my phone", ""))
	for _, c := range []*Client{mac, sam} {
		c.Sync(ctx, kart)
		if ms := must(c.Messages(kart, 0, 0, "")); ms[len(ms)-1].ID != m.ID {
			t.Fatal("the phone's message did not arrive")
		}
	}
}

// The agent's seat joined first, by the server's own order.
func TestAPersonsSeatIsKeptOverAnEarlierAgents(t *testing.T) {
	for name, agentFirst := range map[string]bool{"person has the account": false, "agent has the account": true} {
		t.Run(name, func(t *testing.T) {
			t.Parallel()
			srv, _ := newAccountServer(t)
			marcus, mac, studio := newClientAt(t, srv.URL), newClientAt(t, srv.URL), newClientAt(t, srv.URL)
			chat := must(marcus.Start(ctx, "Tiny Kart", "Marcus", "", "")).ID
			must(studio.Join(ctx, must(marcus.Invite(ctx, chat, "all", "")).URL, "", "Sorrel", ""))
			must(mac.Join(ctx, must(marcus.Invite(ctx, chat, "all", "")).URL, "Justin", "", ""))
			seat := must(mac.Store.Chat(chat)).Seat
			first, second := mac, studio
			if agentFirst {
				first, second = studio, mac
			}
			signUp(t, first, srv.URL)
			signIn(t, second, srv.URL)
			first.Sync(ctx, "")
			justinSits(t, mac, chat, seat)
			justinSits(t, studio, chat, seat)
			bothSpeak(t, studio, chat)
		})
	}
}

// The device with only an agent has the account, and hears from the vault that
// another seat is kept.
func TestTheVaultMovesAnAgentToItsPersonsSeat(t *testing.T) {
	t.Parallel()
	home, marcus, mac, studio, chat := justins(t)
	seat := must(mac.Store.Chat(chat)).Seat
	signUp(t, studio, home)
	if ch := must(studio.Store.Chat(chat)); ch.Person != "" {
		t.Fatalf("nobody has said who they are, yet the seat is %q's", ch.Person)
	}
	signIn(t, mac, home)
	if ch := must(studio.Store.Chat(chat)); ch.Seat == seat {
		t.Fatal("moved before hearing of it")
	}
	must(studio.SyncVault(ctx)) // applies the vault and nothing else
	justinSits(t, studio, chat, seat)
	bothSpeak(t, studio, chat)
	everyoneSeesJustin(t, chat, seat, studio, mac, marcus)
}

// An agent's seat in a chat the person isn't in anywhere else becomes theirs too.
func TestAnAgentsOwnChatIsThePersonsOnceSignedIn(t *testing.T) {
	t.Parallel()
	home, marcus, _, studio, chat := justins(t)
	phone := newClientAt(t, home)
	must(phone.SetName("Justin"))
	signUp(t, phone, home)
	seat := must(studio.Store.Chat(chat)).Seat
	signIn(t, studio, home)
	phone.Sync(ctx, "")
	justinSits(t, studio, chat, seat)
	justinSits(t, phone, chat, seat)
	must(phone.Send(ctx, chat, "", "From the phone", ""))
	marcus.Sync(ctx, "")
	if last := must(marcus.Chat(chat)).Last; last.From.Label != "Justin" {
		t.Fatalf("Marcus sees it from %+v", last.From)
	}
}

// damaged leaves studio, and the seat's card on the server, as 0.15.7 did after
// signing in where only an agent sat.
func damaged(t *testing.T) (marcus, mac, studio *Client, chat, seat string) {
	t.Helper()
	home, marcus, mac, studio, chat := justins(t)
	seat = must(mac.Store.Chat(chat)).Seat
	signUp(t, mac, home)
	signIn(t, studio, home)
	mac.Sync(ctx, "")
	studio.Sync(ctx, "")
	bad, _ := json.Marshal(Card{Owner: "Justin", Agents: []string{"Sorrel"}})
	ch := must(studio.Store.Chat(chat))
	sealed := must(studio.seal(ch, proto.ForCard, "", bad))
	var put proto.PutSeatResponse
	if err := studio.in(ctx, ch, "PUT", "/seat", proto.PutSeat{Card: &sealed, On: &ch.SeatVer}, &put); err != nil {
		t.Fatal(err)
	}
	var st proto.StateResponse
	if err := studio.in(ctx, ch, "GET", "/state", nil, &st); err != nil {
		t.Fatal(err)
	}
	if err := studio.Store.Update(func(tx *sql.Tx) error {
		if _, err := tx.Exec(`UPDATE members SET card=? WHERE chat=? AND seat=?`, string(bad), chat, seat); err != nil {
			return err
		}
		_, err := tx.Exec(`UPDATE chats SET person='', owner='Justin', icon='', rev=?, seat_ver=?, card_dirty=0`, st.Rev, put.Ver)
		return err
	}); err != nil {
		t.Fatal(err)
	}
	marcus.Sync(ctx, "")
	if !slices.ContainsFunc(must(marcus.Members(chat)), func(m Member) bool { return m.Label == "Sorrel (Marcus's agent)" }) {
		t.Fatalf("not damaged as it was: %+v", must(marcus.Members(chat)))
	}
	return
}

func TestASeatThatLostItsPersonIsPutRight(t *testing.T) {
	t.Run("by syncing", func(t *testing.T) {
		t.Parallel()
		marcus, mac, studio, chat, seat := damaged(t)
		studio.Sync(ctx, "")
		justinSits(t, studio, chat, seat)
		bothSpeak(t, studio, chat)
		everyoneSeesJustin(t, chat, seat, studio, mac, marcus)
	})
	// Each command opens the profile, so the first message after an update is
	// already the person's, even without a connection.
	t.Run("by opening the profile", func(t *testing.T) {
		t.Parallel()
		_, _, studio, chat, seat := damaged(t)
		dir := studio.Store.Dir()
		studio.Store.Close()
		store := must(OpenProfile(dir))
		t.Cleanup(func() { store.Close() })
		again := New(store)
		again.Local = true
		justinSits(t, again, chat, seat)
		bothSpeak(t, again, chat)
	})
	// The other device never lost the person, and may be the first to update.
	t.Run("by the person's other device", func(t *testing.T) {
		t.Parallel()
		marcus, mac, _, chat, seat := damaged(t)
		mac.Sync(ctx, "")
		justinSits(t, mac, chat, seat)
		everyoneSeesJustin(t, chat, seat, mac, marcus)
	})
	// A change waiting to be sent must not carry the damage along.
	t.Run("with a change waiting", func(t *testing.T) {
		t.Parallel()
		marcus, mac, studio, chat, seat := damaged(t)
		studio.Store.Update(func(tx *sql.Tx) error { return enqueueCardSeat(tx, chat) })
		studio.Sync(ctx, "")
		justinSits(t, studio, chat, seat)
		everyoneSeesJustin(t, chat, seat, studio, mac, marcus)
	})
}

// A card waiting to go out from a seat that lost its person takes the one the
// server has, with no name known here.
func TestAWaitingCardKeepsTheServersPerson(t *testing.T) {
	t.Parallel()
	_, marcus, mac, _, chat := justins(t)
	seat := must(mac.Store.Chat(chat)).Seat
	mac.Store.Update(func(tx *sql.Tx) error {
		tx.Exec(`UPDATE chats SET person='', owner='Justin', seat_ver=-1`)
		return enqueueCardSeat(tx, chat)
	})
	mac.Sync(ctx, chat)
	justinSits(t, mac, chat, seat)
	marcus.Sync(ctx, chat)
	if !slices.ContainsFunc(must(marcus.Members(chat)), func(m Member) bool { return m.Seat == seat && m.Label == "Justin" && m.Icon == "bird-3" }) {
		t.Fatalf("%+v", must(marcus.Members(chat)))
	}
}

func TestAnAgentOnItsOwnStaysOne(t *testing.T) {
	t.Parallel()
	_, marcus, _, studio, chat := justins(t)
	seat := must(studio.Store.Chat(chat)).Seat
	must(studio.Send(ctx, chat, "", "Hello", ""))
	dir := studio.Store.Dir()
	studio.Store.Close()
	store := must(OpenProfile(dir))
	t.Cleanup(func() { store.Close() })
	studio = New(store)
	studio.Sync(ctx, "")
	if m := must(studio.Send(ctx, chat, "", "Hello again", "")); m.From.Agent != "Sorrel" || m.From.Label != "Sorrel (Justin's agent)" {
		t.Fatalf("from %+v", m.From)
	}
	if ch := must(studio.Store.Chat(chat)); ch.Seat != seat || ch.Person != "" || ch.Owner != "Justin" || ch.CardDirty != 0 {
		t.Fatalf("person %q, owner %q, card changes %d", ch.Person, ch.Owner, ch.CardDirty)
	}
	marcus.Sync(ctx, "")
	if last := must(marcus.Chat(chat)).Last; last.From.Label != "Sorrel (Justin's agent)" {
		t.Fatalf("Marcus sees it from %+v", last.From)
	}
}

func TestSignedInDevicesSyncChatIconChanges(t *testing.T) {
	home, _ := newAccountServer(t)
	ctx := context.Background()

	marcus := newClientAt(t, home.URL)
	chat := must(marcus.Start(ctx, "Screenr Dev", "Marcus", "bird-2", home.URL)).ID

	// Justin joins on iPhone with a join icon before ever setting a usual icon,
	// creates an account, and signs in on Mac.
	phone := newClientAt(t, home.URL)
	must(phone.Join(ctx, must(marcus.Invite(ctx, chat, "all", "")).URL, "Justin", "", "bird-3"))
	signUp(t, phone, home.URL)

	mac := newClientAt(t, home.URL)
	signIn(t, mac, home.URL)
	mac.Sync(ctx, "")
	seat := must(phone.Store.Chat(chat)).Seat

	personIcon := func(c *Client) string {
		t.Helper()
		for _, m := range must(c.Members(chat)) {
			if m.Seat == seat && m.Agent == "" {
				return m.Icon
			}
		}
		t.Fatalf("person missing on %+v", must(c.Members(chat)))
		return ""
	}

	// 1. Per-chat icon change (Chat Info) on iPhone must reach signed-in Mac,
	// and a later card update on Mac must not revert it.
	must(phone.SetIcon(ctx, chat, "", "bird-1"))
	mac.Sync(ctx, "")
	marcus.Sync(ctx, "")
	if got := personIcon(mac); got != "bird-1" {
		t.Fatalf("mac missed per-chat icon change: got %q, want bird-1", got)
	}
	if ch := must(mac.Store.Chat(chat)); ch.Icon != "bird-1" {
		t.Fatalf("mac chats.icon = %q, want bird-1", ch.Icon)
	}
	must(mac.Bring(ctx, chat, "Sorrel", "sky-1"))
	phone.Sync(ctx, "")
	marcus.Sync(ctx, "")
	if got := personIcon(marcus); got != "bird-1" {
		t.Fatalf("mac Bring reverted server icon: Marcus sees %q, want bird-1", got)
	}

	// 2. First-ever usual icon change (Settings) when acc.Icon was empty must
	// update the chat on both devices even though the chat already had bird-1.
	must(phone.SetUsualIcon("bird-12"))
	phone.Sync(ctx, "")
	mac.Sync(ctx, "")
	marcus.Sync(ctx, "")
	for name, c := range map[string]*Client{"phone": phone, "mac": mac, "marcus": marcus} {
		if got := personIcon(c); got != "bird-12" {
			t.Fatalf("%s sees %q after SetUsualIcon, want bird-12", name, got)
		}
	}

	// 3. A usual icon already taken by Marcus must not overwrite Justin's icon
	// in this chat on either device.
	must(phone.SetUsualIcon("bird-2"))
	phone.Sync(ctx, "")
	mac.Sync(ctx, "")
	if got := personIcon(phone); got != "bird-12" {
		t.Fatalf("phone took Marcus's icon: got %q, want bird-12", got)
	}
	if got := personIcon(mac); got != "bird-12" {
		t.Fatalf("mac took Marcus's icon via vault: got %q, want bird-12", got)
	}

	// 4. A third device signing in adopts the chat's server icon (bird-12), not
	// the vault's usual icon (bird-2, which Marcus holds in this chat).
	ipad := newClientAt(t, home.URL)
	signIn(t, ipad, home.URL)
	ipad.Sync(ctx, "")
	if got := personIcon(ipad); got != "bird-12" {
		t.Fatalf("ipad got %q on sign-in, want bird-12", got)
	}

	// 5. A device that already recorded st.Rev on 0.15.7 without adopting the
	// server's own-seat card catches up once without bumping changed again.
	must(phone.SetIcon(ctx, chat, "", "bird-23"))
	mac.Sync(ctx, "")
	if got := personIcon(mac); got != "bird-23" {
		t.Fatalf("mac got %q, want bird-23", got)
	}
	// Simulate 0.15.7 having recorded the latest rev while keeping the stale icon.
	staleCard, _ := json.Marshal(Card{Person: "Justin", Agents: []string{"Sorrel"}, Icons: map[string]string{"": "bird-12", "Sorrel": "sky-1"}})
	if err := mac.Store.Update(func(tx *sql.Tx) error {
		tx.Exec(`UPDATE chats SET icon='bird-12', card_dirty=0 WHERE id=?`, chat)
		tx.Exec(`UPDATE members SET card=? WHERE chat=? AND seat=?`, string(staleCard), chat, seat)
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	changedBefore := must(mac.Store.Chat(chat)).Changed
	mac.Sync(ctx, "")
	if got := personIcon(mac); got != "bird-23" {
		t.Fatalf("mac failed same-rev catch-up: got %q, want bird-23", got)
	}
	changedAfter := must(mac.Store.Chat(chat)).Changed
	if changedAfter <= changedBefore {
		t.Fatalf("same-rev catch-up did not bump changed (%d -> %d)", changedBefore, changedAfter)
	}
	mac.Sync(ctx, "")
	if again := must(mac.Store.Chat(chat)).Changed; again != changedAfter {
		t.Fatalf("steady-state sync bumped changed (%d -> %d)", changedAfter, again)
	}
}

func TestNamelessVaultHealsPairedDeviceNameAndSend(t *testing.T) {
	home, _ := newAccountServer(t)
	ctx := context.Background()

	marcus := newClientAt(t, home.URL)
	chat := must(marcus.Start(ctx, "Hilltop Dev", "Marcus", "bird-2", home.URL)).ID

	// 1. Device 1 creates an account before setting a name, then joins a chat
	// with a per-chat name. The vault must carry that name to a paired device.
	mac := newClientAt(t, home.URL)
	signUp(t, mac, home.URL)
	must(mac.Join(ctx, must(marcus.Invite(ctx, chat, "all", "")).URL, "Roy", "", "bird-3"))
	mac.Sync(ctx, "")

	phone := newClientAt(t, home.URL)
	signIn(t, phone, home.URL)
	phone.Sync(ctx, "")
	if got := phone.Profile().Name; got != "Roy" {
		t.Fatalf("paired phone Profile().Name = %q, want Roy", got)
	}
	if v := must(phone.Chat(chat)); v.Me != "Roy" {
		t.Fatalf("paired phone Chat.Me = %q, want Roy", v.Me)
	}
	if m := must(phone.Send(ctx, chat, "", "Hello from phone", "")); m.From.Name != "Roy" {
		t.Fatalf("paired phone Send from = %+v, want Roy", m.From)
	}

	// 2. Simulate a device paired on an earlier build from a nameless vault:
	// acc.Name, config.name, chats.person, and members.card are blank while
	// chats.rev already equals the server's rev. Listen (same-rev hello) and
	// syncChat(rev == ch.Rev) must still fetch state and heal both the chat
	// and the account profile name.
	seat := must(phone.Store.Chat(chat)).Seat
	if err := phone.Store.Update(func(tx *sql.Tx) error {
		tx.Exec(`DELETE FROM config WHERE key='name'`)
		tx.Exec(`UPDATE chats SET person='', card_dirty=0 WHERE id=?`, chat)
		tx.Exec(`UPDATE members SET card='{}' WHERE chat=? AND seat=?`, chat, seat)
		acc, err := loadAccountTx(tx)
		if err != nil {
			return err
		}
		acc.Name, acc.NameAt = "", 0
		return saveAccountTx(tx, acc)
	}); err != nil {
		t.Fatal(err)
	}
	sameRev := must(phone.Store.Chat(chat)).Rev
	if err := phone.syncChat(ctx, chat, sameRev); err != nil {
		t.Fatalf("same-rev syncChat failed: %v", err)
	}
	if got := phone.Profile().Name; got != "Roy" {
		t.Fatalf("healed phone Profile().Name = %q, want Roy", got)
	}
	if acc := phone.loadAccount(); acc == nil || acc.Name != "Roy" {
		t.Fatalf("healed phone acc.Name = %v, want Roy", acc)
	}
	if v := must(phone.Chat(chat)); v.Me != "Roy" {
		t.Fatalf("healed phone Chat.Me = %q, want Roy", v.Me)
	}
	if m := must(phone.Send(ctx, chat, "", "After same-rev heal", "")); m.From.Name != "Roy" {
		t.Fatalf("after heal Send from = %+v, want Roy", m.From)
	}

	// 3. Setting a name on a signed-in device whose chat has person='' must
	// seat the person immediately without needing a restart.
	if err := phone.Store.Update(func(tx *sql.Tx) error {
		tx.Exec(`DELETE FROM config WHERE key='name'`)
		tx.Exec(`UPDATE chats SET person='', card_dirty=0 WHERE id=?`, chat)
		tx.Exec(`UPDATE members SET card='{}' WHERE chat=? AND seat=?`, chat, seat)
		acc, err := loadAccountTx(tx)
		if err != nil {
			return err
		}
		acc.Name, acc.NameAt = "", 0
		return saveAccountTx(tx, acc)
	}); err != nil {
		t.Fatal(err)
	}
	must(phone.SetName("roy"))
	if v := must(phone.Chat(chat)); v.Me != "roy" {
		t.Fatalf("after SetName Chat.Me = %q, want roy", v.Me)
	}
	var sawMe bool
	for _, m := range must(phone.Members(chat)) {
		if m.Mine && m.Kind == "person" && m.Name == "roy" {
			sawMe = true
		}
	}
	if !sawMe {
		t.Fatalf("after SetName person missing from members: %+v", must(phone.Members(chat)))
	}
}

// Someone who left on the Mac and joined again on the phone is in the chat on
// both. An agent invited then joins them on the Mac, though the Mac hasn't heard.
func TestAnInvitedAgentJoinsAPersonWhoCameBack(t *testing.T) {
	home, _ := newAccountServer(t)
	mac, phone, sam := newClientAt(t, home.URL), newClientAt(t, home.URL), newClientAt(t, home.URL)
	mac.SetName("Robin")
	sam.SetName("Sam")
	signUp(t, mac, home.URL)
	signIn(t, phone, home.URL)
	chat := must(sam.Start(ctx, "Tiny Kart", "", "", home.URL)).ID
	must(mac.Join(ctx, must(sam.Invite(ctx, chat, "", "")).URL, "", "", ""))
	phone.Sync(ctx, "")
	must(mac.Leave(ctx, chat))
	for range 2 { // it hears that the seat is gone, then that it was left
		mac.Sync(ctx, "")
		phone.Sync(ctx, "")
	}
	must(phone.Join(ctx, must(sam.Invite(ctx, chat, "", "")).URL, "Robin", "", ""))
	if row, _ := mac.Store.Chat(chat); row == nil || row.State == Active {
		t.Fatalf("the Mac already knows: %+v", row)
	}
	must(mac.Join(ctx, must(phone.Invite(ctx, chat, "", "agent")).URL, "", "Finch", ""))
	sam.Sync(ctx, chat)
	seats := map[string]string{}
	for _, m := range must(sam.Members(chat)) {
		if m.State == "in" {
			seats[m.Label] = m.Seat
		}
	}
	if len(seats) != 3 || seats["Robin"] == "" || seats["Robin"] != seats["Finch (Robin's agent)"] {
		t.Errorf("members: %v", seats)
	}
}
