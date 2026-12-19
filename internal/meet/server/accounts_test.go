package server

import (
	"bufio"
	"bytes"
	"encoding/hex"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/meet/proto"
)

var fastTestKDF = cryptokit.KDFParams{Alg: "argon2id", Time: 1, Memory: 8 * 1024, Threads: 1}

type accountWorld struct {
	t   *testing.T
	dir string
	db  *DB
	srv *Server
	hs  *httptest.Server
	now time.Time
}

func newAccountWorld(t *testing.T) *accountWorld {
	t.Helper()
	dir := filepath.Join(t.TempDir(), "server")
	db, err := Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	srv, err := New(db)
	if err != nil {
		db.Close()
		t.Fatal(err)
	}
	w := &accountWorld{t: t, dir: dir, db: db, srv: srv, now: time.Unix(1_800_000_000, 0)}
	srv.Now = func() time.Time { return w.now }
	srv.TrustProxy = true
	w.hs = httptest.NewServer(srv.Handler())
	t.Cleanup(func() {
		w.hs.Close()
		db.Close()
	})
	return w
}

func (w *accountWorld) req(method, path, bearer, ip string, body any, dst any) (int, string) {
	w.t.Helper()
	var r io.Reader
	if body != nil {
		b, err := json.Marshal(body)
		if err != nil {
			w.t.Fatal(err)
		}
		r = bytes.NewReader(b)
	}
	req, err := http.NewRequest(method, w.hs.URL+path, r)
	if err != nil {
		w.t.Fatal(err)
	}
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	if bearer != "" {
		req.Header.Set("Authorization", "Bearer "+bearer)
	}
	if ip != "" {
		req.Header.Set("X-Forwarded-For", ip)
	}
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		w.t.Fatal(err)
	}
	defer res.Body.Close()
	raw, _ := io.ReadAll(res.Body)
	if res.StatusCode != http.StatusOK {
		var pe proto.Error
		_ = json.Unmarshal(raw, &pe)
		return res.StatusCode, pe.Code
	}
	if dst != nil && len(raw) > 0 {
		if err := json.Unmarshal(raw, dst); err != nil {
			w.t.Fatalf("decoding %s %s response %q: %v", method, path, raw, err)
		}
	}
	return res.StatusCode, ""
}

func (w *accountWorld) openStream(reqBody proto.StreamRequest, ip string) (<-chan proto.StreamEvent, func()) {
	w.t.Helper()
	b, _ := json.Marshal(reqBody)
	req, _ := http.NewRequest("POST", w.hs.URL+"/v1/stream", bytes.NewReader(b))
	req.Header.Set("Content-Type", "application/json")
	if ip != "" {
		req.Header.Set("X-Forwarded-For", ip)
	}
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		w.t.Fatal(err)
	}
	ch := make(chan proto.StreamEvent, 64)
	go func() {
		defer res.Body.Close()
		defer close(ch)
		sc := bufio.NewScanner(res.Body)
		sc.Buffer(make([]byte, 64<<10), 1<<20)
		for sc.Scan() {
			line := sc.Bytes()
			if len(line) == 0 {
				continue
			}
			var ev proto.StreamEvent
			if json.Unmarshal(line, &ev) == nil {
				ch <- ev
			}
		}
	}()
	return ch, func() { res.Body.Close() }
}

func waitEvent(t *testing.T, ch <-chan proto.StreamEvent) proto.StreamEvent {
	t.Helper()
	select {
	case ev, ok := <-ch:
		if !ok {
			t.Fatal("stream closed unexpectedly before event")
		}
		return ev
	case <-time.After(3 * time.Second):
		t.Fatal("timed out waiting for stream event")
		return proto.StreamEvent{}
	}
}

func waitClosed(t *testing.T, ch <-chan proto.StreamEvent) {
	t.Helper()
	deadline := time.After(3 * time.Second)
	for {
		select {
		case _, ok := <-ch:
			if !ok {
				return
			}
		case <-deadline:
			t.Fatal("stream did not close in time")
		}
	}
}

func stretch(t *testing.T, password string, salt []byte, kdf cryptokit.KDFParams) (proofHex string, wrapKey []byte) {
	t.Helper()
	proof, wrap, err := cryptokit.StretchPassword(password, salt, kdf)
	if err != nil {
		t.Fatal(err)
	}
	return hex.EncodeToString(proof), wrap
}

func makeAccount(t *testing.T, w *accountWorld, username, password string, vaultPlain []byte) (auth proto.AccountAuthResponse, vaultKey, salt []byte) {
	t.Helper()
	salt = cryptokit.Random(cryptokit.PasswordSaltSize)
	proof, wrap := stretch(t, password, salt, fastTestKDF)
	vaultKey = cryptokit.Random(cryptokit.KeySize)
	wrapped, err := cryptokit.Seal(wrap, vaultKey, "hilltop/v1/vault-key")
	if err != nil {
		t.Fatal(err)
	}
	var vault []byte
	if len(vaultPlain) > 0 {
		vault, err = cryptokit.Seal(vaultKey, vaultPlain, "hilltop/v1/vault")
		if err != nil {
			t.Fatal(err)
		}
	}
	name, _ := cryptokit.Seal(vaultKey, []byte("MacBook Pro"), "hilltop/v1/device-name")
	st, code := w.req("POST", "/v1/accounts", "", "198.51.100.1", proto.CreateAccountRequest{
		Username:        username,
		Salt:            salt,
		KDF:             fastTestKDF.Encode(),
		Proof:           proof,
		WrappedVaultKey: wrapped,
		Vault:           vault,
		DeviceName:      name,
		DeviceKind:      "mac",
	}, &auth)
	if st != http.StatusOK {
		t.Fatalf("createAccount %s got %d %s", username, st, code)
	}
	return auth, vaultKey, salt
}

func makeChat(t *testing.T, w *accountWorld, bearer string) (chatID, seatID, cred string, priv, chatKey []byte) {
	t.Helper()
	chatID = cryptokit.ID()
	priv, pub, _ := cryptokit.SigningKey()
	seatID = hex.EncodeToString(pub)
	cred = cryptokit.Token()
	chatKey = cryptokit.Random(32)
	card, err := proto.Seal(chatKey, 1, priv, proto.ForCard, chatID, seatID, "", []byte(`{"person":"Robin"}`))
	if err != nil {
		t.Fatal(err)
	}
	st, code := w.req("POST", "/v1/chats", bearer, "198.51.100.1", proto.CreateChat{
		Chat:           chatID,
		Seat:           seatID,
		CredentialHash: cryptokit.Hash(cred),
		Card:           card,
	}, nil)
	if st != http.StatusOK {
		t.Fatalf("createChat got %d %s", st, code)
	}
	return chatID, seatID, cred, priv, chatKey
}

func TestAccountCreateLoginAndEnumerationProtection(t *testing.T) {
	w := newAccountWorld(t)

	// Health advertises accounts: 1 and omits sets.
	var health map[string]any
	if st, _ := w.req("GET", "/v1/health", "", "", nil, &health); st != http.StatusOK {
		t.Fatalf("health status %d", st)
	}
	if health["accounts"] != float64(1) {
		t.Fatalf("health accounts=%v, want 1", health["accounts"])
	}
	if _, has := health["sets"]; has {
		t.Fatalf("health still has sets: %v", health)
	}

	// Create account (also verifies NFC password normalization).
	acc1, vaultKey, _ := makeAccount(t, w, "robin", "caf\u00e9-secret", []byte(`{"chats":[]}`))
	if acc1.VaultVer != 1 || acc1.DevicesRev != 1 {
		t.Fatalf("unexpected versions: %+v", acc1)
	}

	// Duplicate username refused.
	salt2 := cryptokit.Random(cryptokit.PasswordSaltSize)
	proof2, wrap2 := stretch(t, "other", salt2, fastTestKDF)
	wrapped2, _ := cryptokit.Seal(wrap2, cryptokit.Random(32), "hilltop/v1/vault-key")
	if st, code := w.req("POST", "/v1/accounts", "", "198.51.100.2", proto.CreateAccountRequest{
		Username: "robin", Salt: salt2, KDF: fastTestKDF.Encode(), Proof: proof2, WrappedVaultKey: wrapped2,
	}, nil); st != http.StatusConflict || code != proto.ErrUsernameTaken {
		t.Fatalf("duplicate username got %d %s", st, code)
	}

	// Unknown username returns deterministic fake login params.
	var p1, p2 proto.LoginParamsResponse
	if st, code := w.req("GET", "/v1/accounts/login-params?username=nobody_here", "", "", nil, &p1); st != http.StatusOK {
		t.Fatalf("unknown login-params got %d %s", st, code)
	}
	if st, _ := w.req("GET", "/v1/accounts/login-params?username=nobody_here", "", "", nil, &p2); st != http.StatusOK {
		t.Fatalf("unknown login-params 2 got %d", st)
	}
	if len(p1.Salt) != cryptokit.PasswordSaltSize || !bytes.Equal(p1.Salt, p2.Salt) || p1.KDF != p2.KDF {
		t.Fatalf("unknown login-params not deterministic: %+v vs %+v", p1, p2)
	}

	// Wrong password and unknown username return the exact same 401 no_match.
	var rp proto.LoginParamsResponse
	w.req("GET", "/v1/accounts/login-params?username=robin", "", "", nil, &rp)
	rkdf, _ := cryptokit.ParseKDFParams(rp.KDF)
	wrongProof, _ := stretch(t, "wrong-password", rp.Salt, rkdf)
	stWrong, codeWrong := w.req("POST", "/v1/accounts/login", "", "198.51.100.3", proto.LoginRequest{Username: "robin", Proof: wrongProof}, nil)
	stUnk, codeUnk := w.req("POST", "/v1/accounts/login", "", "198.51.100.4", proto.LoginRequest{Username: "nobody_here", Proof: wrongProof}, nil)
	if stWrong != http.StatusUnauthorized || codeWrong != proto.ErrNoMatch || stUnk != stWrong || codeUnk != codeWrong {
		t.Fatalf("wrong=%d/%s unknown=%d/%s, want both 401/no_match", stWrong, codeWrong, stUnk, codeUnk)
	}

	// Login with NFD form of password succeeds and unwraps vault_key.
	okProof, okWrap := stretch(t, "cafe\u0301-secret", rp.Salt, rkdf)
	var acc2 proto.AccountAuthResponse
	if st, code := w.req("POST", "/v1/accounts/login", "", "198.51.100.5", proto.LoginRequest{
		Username: "robin", Proof: okProof, DeviceKind: "iphone",
	}, &acc2); st != http.StatusOK {
		t.Fatalf("login got %d %s", st, code)
	}
	gotKey, err := cryptokit.Open(okWrap, acc2.WrappedVaultKey, "hilltop/v1/vault-key")
	if err != nil || !bytes.Equal(gotKey, vaultKey) {
		t.Fatalf("login failed to unwrap vault_key: %v", err)
	}
	if acc2.DevicesRev != 2 || acc2.DeviceID == acc1.DeviceID {
		t.Fatalf("unexpected login response: %+v", acc2)
	}

	// Listing devices marks the caller as current.
	var list proto.DevicesResponse
	if st, code := w.req("GET", "/v1/devices", acc2.DeviceToken, "", nil, &list); st != http.StatusOK {
		t.Fatalf("listDevices got %d %s", st, code)
	}
	if len(list.Devices) != 2 || list.DevicesRev != 2 {
		t.Fatalf("expected 2 devices, got %+v", list)
	}
	currentCount := 0
	for _, d := range list.Devices {
		if d.Current {
			if d.ID != acc2.DeviceID {
				t.Fatalf("wrong current device: %+v", d)
			}
			currentCount++
		}
	}
	if currentCount != 1 {
		t.Fatalf("expected 1 current device, got %d", currentCount)
	}
}

func TestRateLimitsIsolateSignedInDevices(t *testing.T) {
	w := newAccountWorld(t)
	acc1, vaultKey, salt := makeAccount(t, w, "robin", "correct-horse", nil)
	proof2, _ := stretch(t, "correct-horse", salt, fastTestKDF)
	var acc2 proto.AccountAuthResponse
	if st, code := w.req("POST", "/v1/accounts/login", "", "203.0.113.10", proto.LoginRequest{Username: "robin", Proof: proof2}, &acc2); st != http.StatusOK {
		t.Fatalf("login acc2 got %d %s", st, code)
	}

	badProof := cryptokit.Hash("bad")
	// Exhaust BOTH IP limit and username limit from attacker's IP.
	for i := 0; i < FailedLoginsPerTenMinutes; i++ {
		st, code := w.req("POST", "/v1/accounts/login", "", "203.0.113.99", proto.LoginRequest{Username: "robin", Proof: badProof}, nil)
		if st != http.StatusUnauthorized || code != proto.ErrNoMatch {
			t.Fatalf("attempt %d got %d %s", i, st, code)
		}
	}
	// Login from attacker's IP AND from a different IP are both rate_limited.
	if st, code := w.req("POST", "/v1/accounts/login", "", "203.0.113.99", proto.LoginRequest{Username: "robin", Proof: proof2}, nil); st != http.StatusTooManyRequests || code != proto.ErrLimited {
		t.Fatalf("attacker IP login got %d %s, want 429 rate_limited", st, code)
	}
	if st, code := w.req("POST", "/v1/accounts/login", "", "203.0.113.100", proto.LoginRequest{Username: "robin", Proof: proof2}, nil); st != http.StatusTooManyRequests || code != proto.ErrLimited {
		t.Fatalf("username-limited login got %d %s, want 429 rate_limited", st, code)
	}

	// Already-signed-in device MUST still be able to remove acc2 using its separate bucket!
	newSalt := cryptokit.Random(cryptokit.PasswordSaltSize)
	newProof, newWrap := stretch(t, "new-password", newSalt, fastTestKDF)
	newWrapped, _ := cryptokit.Seal(newWrap, vaultKey, "hilltop/v1/vault-key")
	if st, code := w.req("DELETE", "/v1/devices/"+acc2.DeviceID, acc1.DeviceToken, "203.0.113.99", proto.RemoveDeviceRequest{
		Proof: proof2,
		NewPassword: &proto.PasswordUpdate{
			Salt: newSalt, KDF: fastTestKDF.Encode(), Proof: newProof, WrappedVaultKey: newWrapped,
		},
	}, nil); st != http.StatusOK {
		t.Fatalf("signed-in device remove failed despite exhausted login limits: %d %s", st, code)
	}

	// New accounts per hour per IP limit.
	for i := 0; i < NewAccountsPerHour; i++ {
		s := cryptokit.Random(cryptokit.PasswordSaltSize)
		p, wr := stretch(t, "pw", s, fastTestKDF)
		wk, _ := cryptokit.Seal(wr, cryptokit.Random(32), "hilltop/v1/vault-key")
		st, code := w.req("POST", "/v1/accounts", "", "192.0.2.50", proto.CreateAccountRequest{
			Username: "u" + cryptokit.ID()[:10], Salt: s, KDF: fastTestKDF.Encode(), Proof: p, WrappedVaultKey: wk,
		}, nil)
		if st != http.StatusOK {
			t.Fatalf("account %d got %d %s", i, st, code)
		}
	}
	s := cryptokit.Random(cryptokit.PasswordSaltSize)
	p, wr := stretch(t, "pw", s, fastTestKDF)
	wk, _ := cryptokit.Seal(wr, cryptokit.Random(32), "hilltop/v1/vault-key")
	if st, code := w.req("POST", "/v1/accounts", "", "192.0.2.50", proto.CreateAccountRequest{
		Username: "one_too_many", Salt: s, KDF: fastTestKDF.Encode(), Proof: p, WrappedVaultKey: wk,
	}, nil); st != http.StatusTooManyRequests || code != proto.ErrLimited {
		t.Fatalf("excess account creation got %d %s, want 429 rate_limited", st, code)
	}

	// Per-device password rate limit rejects after repeated wrong proofs.
	for i := 0; i < FailedPasswordPerDevicePerTenMinutes; i++ {
		st, code := w.req("PUT", "/v1/accounts/password", acc1.DeviceToken, "198.51.100.1", proto.ChangePasswordRequest{
			Proof: badProof, Salt: s, KDF: fastTestKDF.Encode(), NewProof: p, WrappedVaultKey: wk,
		}, nil)
		if st != http.StatusUnauthorized || code != proto.ErrNoMatch {
			t.Fatalf("wrong pw attempt %d got %d %s", i, st, code)
		}
	}
	if st, code := w.req("PUT", "/v1/accounts/password", acc1.DeviceToken, "198.51.100.1", proto.ChangePasswordRequest{
		Proof: newProof, Salt: s, KDF: fastTestKDF.Encode(), NewProof: p, WrappedVaultKey: wk,
	}, nil); st != http.StatusTooManyRequests || code != proto.ErrLimited {
		t.Fatalf("expected per-device 429 rate_limited, got %d %s", st, code)
	}
}

func TestSignOutRemoveDeviceLinksAndStreams(t *testing.T) {
	w := newAccountWorld(t)
	acc1, _, salt := makeAccount(t, w, "robin", "my-pass", []byte("v1"))
	proof, _ := stretch(t, "my-pass", salt, fastTestKDF)
	var acc2 proto.AccountAuthResponse
	w.req("POST", "/v1/accounts/login", "", "198.51.100.2", proto.LoginRequest{Username: "robin", Proof: proof, DeviceKind: "iphone"}, &acc2)
	var acc3 proto.AccountAuthResponse
	w.req("POST", "/v1/accounts/login", "", "198.51.100.3", proto.LoginRequest{Username: "robin", Proof: proof, DeviceKind: "linux"}, &acc3)

	// Device 1 creates a chat attached to the account.
	chatID, seatID, createdCred, _, _ := makeChat(t, w, acc1.DeviceToken)
	_, dev1ID, dev1Sec, _ := proto.ParseBearer(acc1.DeviceToken)
	_, dev2ID, dev2Sec, _ := proto.ParseBearer(acc2.DeviceToken)
	_, dev3ID, dev3Sec, _ := proto.ParseBearer(acc3.DeviceToken)
	seatTok1 := proto.FormatSeatToken(dev1ID, dev1Sec, seatID)
	seatTok2 := proto.FormatSeatToken(dev2ID, dev2Sec, seatID)
	seatTok3 := proto.FormatSeatToken(dev3ID, dev3Sec, seatID)

	// Single-device cred_hash MUST NOT work on an account-owned seat.
	if st, code := w.req("GET", "/v1/chats/"+chatID+"/log", createdCred, "", nil, nil); st != http.StatusNotFound || code != proto.ErrNotFound {
		t.Fatalf("account seat accepted single-device cred: %d %s", st, code)
	}

	// Self-removal via DELETE /v1/devices/{id} MUST be refused with 400 bad_request.
	if st, code := w.req("DELETE", "/v1/devices/"+acc1.DeviceID, acc1.DeviceToken, "", proto.RemoveDeviceRequest{Proof: proof}, nil); st != http.StatusBadRequest || code != proto.ErrBadRequest {
		t.Fatalf("self-removal via /{id} got %d %s, want 400 bad_request", st, code)
	}

	// Device 2 creates an invite link in that chat.
	linkSecret := cryptokit.Random(32)
	linkID, linkProof, _, _ := proto.LinkParts(linkSecret)
	if st, code := w.req("POST", "/v1/chats/"+chatID+"/links", seatTok2, "", proto.CreateLink{
		ID: linkID, ProofHash: cryptokit.Hash(linkProof), Note: []byte("note"), History: "all",
	}, nil); st != http.StatusOK {
		t.Fatalf("dev2 addLink got %d %s", st, code)
	}

	// Open streams for device 1 (stays), device 2 (removed), and device 3 (self sign-out).
	s1, close1 := w.openStream(proto.StreamRequest{AccountDevice: acc1.DeviceToken, Chats: []proto.StreamChat{{Chat: chatID, Credential: seatTok1}}}, "")
	defer close1()
	s2, close2 := w.openStream(proto.StreamRequest{AccountDevice: acc2.DeviceToken, Chats: []proto.StreamChat{{Chat: chatID, Credential: seatTok2}}}, "")
	defer close2()
	s3, close3 := w.openStream(proto.StreamRequest{AccountDevice: acc3.DeviceToken, Chats: []proto.StreamChat{{Chat: chatID, Credential: seatTok3}}}, "")
	defer close3()

	r1 := waitEvent(t, s1)
	r2 := waitEvent(t, s2)
	r3 := waitEvent(t, s3)
	if !r1.Ready || r1.Account == nil || r1.Account.VaultVer != 1 || len(r1.Chats) != 1 || r1.Chats[0].Gone != "" {
		t.Fatalf("s1 ready unexpected: %+v", r1)
	}
	if !r2.Ready || !r3.Ready {
		t.Fatalf("s2/s3 not ready: %+v %+v", r2, r3)
	}

	// Vault update reaches all online devices immediately.
	on := int64(1)
	if st, code := w.req("PUT", "/v1/vault", acc1.DeviceToken, "", proto.PutVaultRequest{Vault: []byte("v2"), On: &on}, nil); st != http.StatusOK {
		t.Fatalf("putVault got %d %s", st, code)
	}
	if ev := waitEvent(t, s2); ev.Account == nil || ev.Account.VaultVer != 2 {
		t.Fatalf("s2 expected vault_ver=2, got %+v", ev)
	}
	waitEvent(t, s1)
	waitEvent(t, s3)

	// Stale vault write returns 409 stale.
	if st, code := w.req("PUT", "/v1/vault", acc1.DeviceToken, "", proto.PutVaultRequest{Vault: []byte("v3"), On: &on}, nil); st != http.StatusConflict || code != proto.ErrStale {
		t.Fatalf("stale putVault got %d %s", st, code)
	}

	// Passwordless self sign-out for device 3 closes its stream immediately.
	if st, code := w.req("DELETE", "/v1/devices/current", acc3.DeviceToken, "", nil, nil); st != http.StatusOK {
		t.Fatalf("self sign-out got %d %s", st, code)
	}
	// s3 receives device_removed and closes.
	ev3 := waitEvent(t, s3)
	if (ev3.Account == nil || ev3.Account.Gone != proto.ErrDeviceRemoved) && (len(ev3.Chats) == 0 || ev3.Chats[0].Gone != proto.ErrDeviceRemoved) {
		t.Fatalf("s3 expected device_removed, got %+v", ev3)
	}
	waitClosed(t, s3)
	if st, code := w.req("GET", "/v1/chats/"+chatID+"/log", seatTok3, "", nil, nil); st != http.StatusForbidden || code != proto.ErrDeviceRemoved {
		t.Fatalf("signed-out device chat access got %d %s, want 403 device_removed", st, code)
	}
	if st, code := w.req("GET", "/v1/vault", acc3.DeviceToken, "", nil, nil); st != http.StatusForbidden || code != proto.ErrDeviceRemoved {
		t.Fatalf("signed-out device vault access got %d %s, want 403 device_removed", st, code)
	}

	// Device 1 removes device 2 with password (and no password change).
	if st, code := w.req("DELETE", "/v1/devices/"+acc2.DeviceID, acc1.DeviceToken, "", proto.RemoveDeviceRequest{Proof: proof}, nil); st != http.StatusOK {
		t.Fatalf("removeDevice got %d %s", st, code)
	}
	// s2 may first see the DevicesRev update from device 3 signing out; wait for device_removed.
	deadline := time.After(3 * time.Second)
	gotRemoved := false
	for !gotRemoved {
		select {
		case ev2, ok := <-s2:
			if !ok {
				t.Fatal("s2 closed before sending device_removed")
			}
			if (ev2.Account != nil && ev2.Account.Gone == proto.ErrDeviceRemoved) || (len(ev2.Chats) > 0 && ev2.Chats[0].Gone == proto.ErrDeviceRemoved) {
				gotRemoved = true
			}
		case <-deadline:
			t.Fatal("timed out waiting for s2 device_removed")
		}
	}
	waitClosed(t, s2)

	// Device 2's open invite link is now revoked!
	if st, code := w.req("POST", "/v1/links/"+linkID+"/look", "", "", proto.LookRequest{Proof: linkProof}, nil); st != http.StatusGone || code != proto.ErrLinkRevoked {
		t.Fatalf("removed device's link look got %d %s, want 410 link_revoked", st, code)
	}
	// Device 2 gets 403 device_removed everywhere; device 1 stays active.
	if st, code := w.req("GET", "/v1/chats/"+chatID+"/log", seatTok2, "", nil, nil); st != http.StatusForbidden || code != proto.ErrDeviceRemoved {
		t.Fatalf("removed device chat access got %d %s", st, code)
	}
	if st, code := w.req("GET", "/v1/chats/"+chatID+"/log", seatTok1, "", nil, nil); st != http.StatusOK {
		t.Fatalf("device 1 should remain active, got %d %s", st, code)
	}
}

func TestQRPairingEndToEndExpiryAndOneTimePickup(t *testing.T) {
	w := newAccountWorld(t)
	acc1, vaultKey, _ := makeAccount(t, w, "robin", "pw-1234", []byte("sealed-vault"))

	// Watch account stream on device 1 so we see the pairing wakeup immediately.
	s1, close1 := w.openStream(proto.StreamRequest{AccountDevice: acc1.DeviceToken}, "")
	defer close1()
	if ready := waitEvent(t, s1); !ready.Ready || ready.Account == nil {
		t.Fatalf("unexpected ready: %+v", ready)
	}

	// Step 1: Device 1 opens a pairing session.
	secret := cryptokit.Random(proto.SecretSize)
	pairID, pairCode, noteKey, _ := proto.PairingParts(secret)
	var created proto.CreatePairingResponse
	if st, code := w.req("POST", "/v1/pairings", acc1.DeviceToken, "", proto.CreatePairingRequest{
		ID: pairID, CodeHash: cryptokit.Hash(pairCode),
	}, &created); st != http.StatusOK {
		t.Fatalf("createPairing got %d %s", st, code)
	}

	// Finishing before request/approval MUST be refused with 403 forbidden.
	if st, code := w.req("POST", "/v1/pairings/"+pairID+"/finish", "", "", proto.FinishPairingRequest{Code: pairCode}, nil); st != http.StatusForbidden || code != proto.ErrForbidden {
		t.Fatalf("early finish got %d %s, want 403 forbidden", st, code)
	}

	// Step 2: New device scans QR, generates ephemeral X25519 keypair, requests pairing.
	ephPriv, ephPub, _ := cryptokit.Keypair()
	note, _ := proto.SealPairingNote(noteKey, pairID, []byte("Robin's iPhone"))
	if st, code := w.req("POST", "/v1/pairings/"+pairID+"/request", "", "", proto.PairingRequestBody{
		Code: pairCode, Pub: ephPub, Kind: "iphone", Note: note,
	}, nil); st != http.StatusOK {
		t.Fatalf("requestPairing got %d %s", st, code)
	}

	// Device 1's stream wakes up with pairing ID.
	if ev := waitEvent(t, s1); ev.Account == nil || ev.Account.Pairing != pairID {
		t.Fatalf("expected pairing wakeup for %s, got %+v", pairID, ev)
	}

	// Finishing after request but before approval MUST still be refused!
	if st, code := w.req("POST", "/v1/pairings/"+pairID+"/finish", "", "", proto.FinishPairingRequest{Code: pairCode}, nil); st != http.StatusForbidden || code != proto.ErrForbidden {
		t.Fatalf("unapproved finish got %d %s, want 403 forbidden", st, code)
	}

	// Step 3: Device 1 polls status, decrypts note, seals vault_key to ephPub, approves.
	var status proto.PairingStatusResponse
	if st, code := w.req("GET", "/v1/pairings/"+pairID, acc1.DeviceToken, "", nil, &status); st != http.StatusOK {
		t.Fatalf("pairingStatus got %d %s", st, code)
	}
	if status.State != proto.PairingRequested || !bytes.Equal(status.Pub, ephPub) {
		t.Fatalf("unexpected pairing status: %+v", status)
	}
	openedNote, err := proto.OpenPairingNote(noteKey, pairID, status.Note)
	if err != nil || string(openedNote) != "Robin's iPhone" {
		t.Fatalf("note decrypt got %q err=%v", openedNote, err)
	}
	sealedPayload, err := cryptokit.Box(status.Pub, vaultKey, proto.PairingBoxContext(pairID))
	if err != nil {
		t.Fatal(err)
	}
	devName, _ := cryptokit.Seal(vaultKey, openedNote, "hilltop/v1/device-name")
	var approved proto.ApprovePairingResponse
	if st, code := w.req("POST", "/v1/pairings/"+pairID+"/approve", acc1.DeviceToken, "", proto.ApprovePairingRequest{
		SealedPayload: sealedPayload, DeviceName: devName,
	}, &approved); st != http.StatusOK {
		t.Fatalf("approvePairing got %d %s", st, code)
	}
	if ev := waitEvent(t, s1); ev.Account == nil || ev.Account.DevicesRev != approved.DevicesRev {
		t.Fatalf("expected devices_rev=%d on s1, got %+v", approved.DevicesRev, ev)
	}

	// Wrong code on finish returns 404 and does NOT consume the pairing.
	if st, code := w.req("POST", "/v1/pairings/"+pairID+"/finish", "", "", proto.FinishPairingRequest{Code: cryptokit.Token()}, nil); st != http.StatusNotFound || code != proto.ErrNotFound {
		t.Fatalf("wrong code finish got %d %s, want 404 not_found", st, code)
	}

	// Step 4: New device calls finish once and unboxes vault_key.
	var fin proto.FinishPairingResponse
	if st, code := w.req("POST", "/v1/pairings/"+pairID+"/finish", "", "", proto.FinishPairingRequest{Code: pairCode}, &fin); st != http.StatusOK {
		t.Fatalf("finishPairing got %d %s", st, code)
	}
	gotVK, err := cryptokit.Unbox(ephPriv, fin.SealedPayload, proto.PairingBoxContext(pairID))
	if err != nil || !bytes.Equal(gotVK, vaultKey) {
		t.Fatalf("unbox vault_key failed: %v", err)
	}
	if fin.AccountID != acc1.AccountID || fin.Username != "robin" || fin.DeviceID != approved.DeviceID {
		t.Fatalf("unexpected finish response: %+v", fin)
	}

	// Second finish MUST fail because the pairing row was deleted on pickup.
	if st, code := w.req("POST", "/v1/pairings/"+pairID+"/finish", "", "", proto.FinishPairingRequest{Code: pairCode}, nil); st != http.StatusNotFound || code != proto.ErrNotFound {
		t.Fatalf("replay finish got %d %s, want 404 not_found", st, code)
	}

	// New device can authenticate immediately.
	var vault proto.VaultResponse
	if st, code := w.req("GET", "/v1/vault", fin.DeviceToken, "", nil, &vault); st != http.StatusOK {
		t.Fatalf("paired device getVault got %d %s", st, code)
	}

	// Expiry test: create a pairing, advance clock past PairingLife, verify 410 pairing_expired.
	expSecret := cryptokit.Random(proto.SecretSize)
	expID, expCode, _, _ := proto.PairingParts(expSecret)
	if st, code := w.req("POST", "/v1/pairings", acc1.DeviceToken, "", proto.CreatePairingRequest{
		ID: expID, CodeHash: cryptokit.Hash(expCode),
	}, nil); st != http.StatusOK {
		t.Fatalf("create expired pairing got %d %s", st, code)
	}
	w.now = w.now.Add(PairingLife + time.Second)
	if st, code := w.req("POST", "/v1/pairings/"+expID+"/request", "", "", proto.PairingRequestBody{
		Code: expCode, Pub: ephPub, Kind: "iphone",
	}, nil); st != http.StatusGone || code != proto.ErrPairingExpired {
		t.Fatalf("expired pairing request got %d %s, want 410 pairing_expired", st, code)
	}
	// Row was actually deleted even though the handler returned an error.
	if st, code := w.req("GET", "/v1/pairings/"+expID, acc1.DeviceToken, "", nil, nil); st != http.StatusNotFound || code != proto.ErrNotFound {
		t.Fatalf("expired pairing row survived delete: got %d %s", st, code)
	}
}

func TestSeatClaimCredentialRotationOptimisticVerAndBackupRestore(t *testing.T) {
	w := newAccountWorld(t)
	acc, vaultKey, _ := makeAccount(t, w, "sam", "secret-pass", []byte("initial-vault"))

	// Create a single-device seat (no device bearer).
	chatID, seatID, oldCred, priv, chatKey := makeChat(t, w, "")

	// Device cannot access unclaimed seat yet.
	seatTok := proto.FormatSeatToken(acc.DeviceID, acc.DeviceToken[len(acc.DeviceID)+1:], seatID)
	if st, code := w.req("GET", "/v1/chats/"+chatID+"/log", seatTok, "", nil, nil); st != http.StatusNotFound || code != proto.ErrNotFound {
		t.Fatalf("unclaimed seat access got %d %s, want 404 not_found", st, code)
	}

	// Open a single-device stream before claiming; claiming MUST close it and
	// reject future single-device cred_hash requests on the account-owned seat.
	claimStream, closeClaimStream := w.openStream(proto.StreamRequest{Chats: []proto.StreamChat{{Chat: chatID, Credential: oldCred}}}, "")
	defer closeClaimStream()
	if ready := waitEvent(t, claimStream); !ready.Ready || len(ready.Chats) != 1 || ready.Chats[0].Gone != "" {
		t.Fatalf("pre-claim stream not ready: %+v", ready)
	}

	// Claim seat signed by seat private key (and verify idempotency).
	sig, _ := proto.SignClaim(priv, chatID, seatID, acc.AccountID)
	for i := 0; i < 2; i++ {
		if st, code := w.req("PUT", "/v1/chats/"+chatID+"/seats/"+seatID+"/claim", acc.DeviceToken, "", proto.ClaimSeatRequest{Sig: sig}, nil); st != http.StatusOK {
			t.Fatalf("claim seat attempt %d got %d %s", i, st, code)
		}
	}
	if ev := waitEvent(t, claimStream); len(ev.Chats) != 1 || ev.Chats[0].Gone != proto.ErrNotFound {
		t.Fatalf("claimStream expected gone=not_found, got %+v", ev)
	}
	waitClosed(t, claimStream)
	if st, code := w.req("GET", "/v1/chats/"+chatID+"/log", oldCred, "", nil, nil); st != http.StatusNotFound || code != proto.ErrNotFound {
		t.Fatalf("oldCred should fail after ClaimSeat, got %d %s", st, code)
	}

	// Invalid claim signatures return the same 400 bad_request for nonexistent,
	// left, and active seats (no existence/state leak).
	badSig := make([]byte, 64)
	_, ghostPub, _ := cryptokit.SigningKey()
	ghostSeat := hex.EncodeToString(ghostPub)
	if st, code := w.req("PUT", "/v1/chats/"+chatID+"/seats/"+ghostSeat+"/claim", acc.DeviceToken, "", proto.ClaimSeatRequest{Sig: badSig}, nil); st != http.StatusBadRequest || code != proto.ErrBadRequest {
		t.Fatalf("invalid sig on ghost seat got %d %s, want 400 bad_request", st, code)
	}
	if st, code := w.req("PUT", "/v1/chats/"+chatID+"/seats/"+seatID+"/claim", acc.DeviceToken, "", proto.ClaimSeatRequest{Sig: badSig}, nil); st != http.StatusBadRequest || code != proto.ErrBadRequest {
		t.Fatalf("invalid sig on active seat got %d %s, want 400 bad_request", st, code)
	}
	leftChat, leftSeat, leftCred, leftPriv, _ := makeChat(t, w, "")
	otherChat := leftChat
	// Add a second seat so leaving doesn't delete the chat, then leave with leftSeat.
	lSec := cryptokit.Random(32)
	lID, lProof, _, _ := proto.LinkParts(lSec)
	w.req("POST", "/v1/chats/"+otherChat+"/links", leftCred, "", proto.CreateLink{ID: lID, ProofHash: cryptokit.Hash(lProof), Note: []byte("n"), History: "all"}, nil)
	jPriv, jPub, _ := cryptokit.SigningKey()
	jSeat := hex.EncodeToString(jPub)
	jCard, _ := proto.Seal(cryptokit.Random(32), 1, jPriv, proto.ForCard, otherChat, jSeat, "", []byte(`{"person":"J"}`))
	w.req("POST", "/v1/links/"+lID+"/join", "", "", proto.JoinRequest{Proof: lProof, Seat: jSeat, CredentialHash: cryptokit.Hash(cryptokit.Token()), Card: jCard}, nil)
	endSig, _ := proto.SignEnd(leftPriv, otherChat, leftSeat, leftSeat)
	if st, code := w.req("POST", "/v1/chats/"+otherChat+"/seats/"+leftSeat+"/end", leftCred, "", proto.EndRequest{Sig: endSig}, nil); st != http.StatusOK {
		t.Fatalf("end leftSeat got %d %s", st, code)
	}
	if st, code := w.req("PUT", "/v1/chats/"+otherChat+"/seats/"+leftSeat+"/claim", acc.DeviceToken, "", proto.ClaimSeatRequest{Sig: badSig}, nil); st != http.StatusBadRequest || code != proto.ErrBadRequest {
		t.Fatalf("invalid sig on left seat got %d %s, want 400 bad_request", st, code)
	}

	// Another account cannot hijack the already-claimed seat.
	other, _, _ := makeAccount(t, w, "lee", "other-pass", nil)
	otherSig, _ := proto.SignClaim(priv, chatID, seatID, other.AccountID)
	if st, code := w.req("PUT", "/v1/chats/"+chatID+"/seats/"+seatID+"/claim", other.DeviceToken, "", proto.ClaimSeatRequest{Sig: otherSig}, nil); st != http.StatusForbidden || code != proto.ErrForbidden {
		t.Fatalf("hijack claim got %d %s, want 403 forbidden", st, code)
	}

	// Optimistic concurrency on PUT /v1/chats/{chat}/seat.
	var state proto.StateResponse
	if st, code := w.req("GET", "/v1/chats/"+chatID+"/state", seatTok, "", nil, &state); st != http.StatusOK {
		t.Fatalf("state got %d %s", st, code)
	}
	marker, _ := proto.Seal(chatKey, 1, priv, proto.ForMarker, chatID, seatID, "", []byte(`{"":1}`))
	on := state.SeatVer
	var ps proto.PutSeatResponse
	if st, code := w.req("PUT", "/v1/chats/"+chatID+"/seat", seatTok, "", proto.PutSeat{Marker: &marker, On: &on}, &ps); st != http.StatusOK {
		t.Fatalf("putSeat got %d %s", st, code)
	}
	if ps.Ver != on+1 {
		t.Fatalf("putSeat ver=%d, want %d", ps.Ver, on+1)
	}
	if st, code := w.req("PUT", "/v1/chats/"+chatID+"/seat", seatTok, "", proto.PutSeat{Marker: &marker, On: &on}, nil); st != http.StatusConflict || code != proto.ErrStale {
		t.Fatalf("stale putSeat got %d %s, want 409 stale", st, code)
	}

	// Third-party (unclaimed) seat credential rotation closes streams using the old credential!
	tpChat, tpSeat, tpOldCred, tpPriv, _ := makeChat(t, w, "")
	oldStream, closeOld := w.openStream(proto.StreamRequest{Chats: []proto.StreamChat{{Chat: tpChat, Credential: tpOldCred}}}, "")
	defer closeOld()
	if ready := waitEvent(t, oldStream); !ready.Ready || len(ready.Chats) != 1 || ready.Chats[0].Gone != "" {
		t.Fatalf("tpOldCred stream not ready: %+v", ready)
	}
	newCred := cryptokit.Token()
	newHash := cryptokit.Hash(newCred)
	rsig, _ := proto.SignRotateCred(tpPriv, tpChat, tpSeat, newHash)
	if st, code := w.req("PUT", "/v1/chats/"+tpChat+"/seat-credential", tpOldCred, "", proto.RotateCredentialRequest{
		CredentialHash: newHash, Sig: rsig,
	}, nil); st != http.StatusOK {
		t.Fatalf("rotateSeatCredential got %d %s", st, code)
	}
	ev := waitEvent(t, oldStream)
	if len(ev.Chats) != 1 || ev.Chats[0].Gone != proto.ErrNotFound {
		t.Fatalf("tpOldCred stream expected gone=not_found, got %+v", ev)
	}
	waitClosed(t, oldStream)
	if st, _ := w.req("GET", "/v1/chats/"+tpChat+"/log", tpOldCred, "", nil, nil); st != http.StatusNotFound {
		t.Fatalf("tpOldCred should fail after rotation, got %d", st)
	}
	if st, code := w.req("GET", "/v1/chats/"+tpChat+"/log", newCred, "", nil, nil); st != http.StatusOK {
		t.Fatalf("newCred should work after rotation, got %d %s", st, code)
	}

	// Snapshot -> Check -> Restore preserves accounts, devices, vault, and clears pairings.
	pSecret := cryptokit.Random(proto.SecretSize)
	pID, pCode, _, _ := proto.PairingParts(pSecret)
	w.req("POST", "/v1/pairings", acc.DeviceToken, "", proto.CreatePairingRequest{ID: pID, CodeHash: cryptokit.Hash(pCode)}, nil)

	var snap bytes.Buffer
	if err := Snapshot(w.dir, &snap); err != nil {
		t.Fatalf("snapshot: %v", err)
	}
	snapPath := filepath.Join(t.TempDir(), "snap.db")
	if err := os.WriteFile(snapPath, snap.Bytes(), 0600); err != nil {
		t.Fatal(err)
	}
	rep := Check(snapPath)
	if !rep.OK || rep.Accounts != 2 || rep.Devices != 2 {
		t.Fatalf("check snapshot got %+v", rep)
	}
	restoreDir := filepath.Join(t.TempDir(), "restored")
	if rrep, err := Restore(restoreDir, bytes.NewReader(snap.Bytes())); err != nil || !rrep.OK {
		t.Fatalf("restore got %+v err=%v", rrep, err)
	}
	rdb, err := Open(restoreDir)
	if err != nil {
		t.Fatal(err)
	}
	defer rdb.Close()
	vr, err := rdb.GetVault(acc.DeviceToken, w.now.UnixMilli())
	if err != nil {
		t.Fatalf("restored vault err=%v", err)
	}
	plainVault, err := cryptokit.Open(vaultKey, vr.Vault, "hilltop/v1/vault")
	if err != nil || string(plainVault) != "initial-vault" {
		t.Fatalf("restored vault plain=%q err=%v", plainVault, err)
	}
	if _, err := rdb.PairingStatus(acc.DeviceToken, pID, w.now.UnixMilli()); !isCode(err, proto.ErrNotFound) {
		t.Fatalf("restored DB should drop pairings, got err=%v", err)
	}
}

func TestRemoveDeviceAbortsInFlightUpload(t *testing.T) {
	w := newAccountWorld(t)
	acc1, _, salt := makeAccount(t, w, "robin", "upload-pass", nil)
	proof, _ := stretch(t, "upload-pass", salt, fastTestKDF)
	var acc2 proto.AccountAuthResponse
	if st, code := w.req("POST", "/v1/accounts/login", "", "198.51.100.2", proto.LoginRequest{Username: "robin", Proof: proof, DeviceKind: "iphone"}, &acc2); st != http.StatusOK {
		t.Fatalf("login acc2 got %d %s", st, code)
	}

	chatID, seatID, _, _, _ := makeChat(t, w, acc1.DeviceToken)
	_, dev2ID, dev2Sec, _ := proto.ParseBearer(acc2.DeviceToken)
	seatTok2 := proto.FormatSeatToken(dev2ID, dev2Sec, seatID)

	fileID := cryptokit.ID()
	const fileSize = 64
	if st, code := w.req("POST", "/v1/chats/"+chatID+"/files", seatTok2, "", proto.BeginFile{ID: fileID, Size: fileSize}, nil); st != http.StatusOK {
		t.Fatalf("beginFile got %d %s", st, code)
	}

	// Start uploading piece 0, send a few bytes, then stall the body pipe.
	pr, pw := io.Pipe()
	defer pw.Close()
	uploadDone := make(chan struct {
		status int
		code   string
		err    error
	}, 1)
	go func() {
		req, _ := http.NewRequest("PUT", w.hs.URL+"/v1/chats/"+chatID+"/files/"+fileID+"/0", pr)
		req.Header.Set("Authorization", "Bearer "+seatTok2)
		req.ContentLength = proto.PieceSize(fileSize, 0)
		res, err := http.DefaultClient.Do(req)
		if err != nil {
			uploadDone <- struct {
				status int
				code   string
				err    error
			}{err: err}
			return
		}
		defer res.Body.Close()
		var pe proto.Error
		_ = json.NewDecoder(res.Body).Decode(&pe)
		uploadDone <- struct {
			status int
			code   string
			err    error
		}{status: res.StatusCode, code: pe.Code}
	}()

	// Write partial bytes so the server is definitely inside Blobs.Put reading.
	if _, err := pw.Write([]byte("partial-piece-data")); err != nil {
		t.Fatalf("pipe write: %v", err)
	}
	// Wait until the upload is registered in s.transfers.
	deadline := time.After(3 * time.Second)
	for {
		w.srv.transfers.mu.Lock()
		n := len(w.srv.transfers.byDev[dev2ID])
		w.srv.transfers.mu.Unlock()
		if n > 0 {
			break
		}
		select {
		case <-deadline:
			t.Fatal("in-flight upload was never registered")
		case <-time.After(5 * time.Millisecond):
		}
	}

	// Removing device 2 MUST abort the in-flight upload promptly before pw closes.
	if st, code := w.req("DELETE", "/v1/devices/"+acc2.DeviceID, acc1.DeviceToken, "", proto.RemoveDeviceRequest{Proof: proof}, nil); st != http.StatusOK {
		t.Fatalf("removeDevice got %d %s", st, code)
	}

	select {
	case res := <-uploadDone:
		if res.err == nil && (res.status != http.StatusForbidden || res.code != proto.ErrDeviceRemoved) {
			t.Fatalf("aborted upload got %d %s, want error or 403 device_removed", res.status, res.code)
		}
	case <-time.After(3 * time.Second):
		t.Fatal("in-flight upload was not aborted after device removal")
	}

	// No piece blob committed and files.next remains 0.
	if _, _, err := w.srv.Blobs.Get(chatID, fileID, 0); !os.IsNotExist(err) {
		t.Fatalf("aborted upload left a committed blob: err=%v", err)
	}
	var next int
	if err := w.db.db.QueryRow(`SELECT next FROM files WHERE chat=? AND id=?`, chatID, fileID).Scan(&next); err != nil || next != 0 {
		t.Fatalf("files.next=%d err=%v, want 0", next, err)
	}
}

func TestDeleteAccount(t *testing.T) {
	w := newAccountWorld(t)

	// Create account with two devices, email_codes, pairing, chat, seat, and open link.
	acc1, _, salt := makeAccount(t, w, "robin", "secret-pw", []byte(`{"chats":[]}`))
	proof, _ := stretch(t, "secret-pw", salt, fastTestKDF)
	wrongProof := cryptokit.Token()

	var acc2 proto.AccountAuthResponse
	if st, code := w.req("POST", "/v1/accounts/login", "", "10.0.0.2", proto.LoginRequest{
		Username:   "robin",
		Proof:      proof,
		DeviceName: []byte("iPhone"),
		DeviceKind: "iphone",
	}, &acc2); st != http.StatusOK {
		t.Fatalf("login second device got %d %s", st, code)
	}

	// Set a recovery email, an email_code row, and a pairing row.
	if _, err := w.db.db.Exec(`UPDATE accounts SET email='robin@example.org', recovery_vault_key=X'0102' WHERE id=?`, acc1.AccountID); err != nil {
		t.Fatal(err)
	}
	if _, err := w.db.db.Exec(`INSERT INTO email_codes(id,purpose,account_id,email,code_hash,attempts,expires_at) VALUES(?,?,?,?,?,0,?)`,
		cryptokit.ID(), "verify", acc1.AccountID, "robin@example.org", cryptokit.Hash("123456"), w.now.Add(time.Hour).UnixMilli()); err != nil {
		t.Fatal(err)
	}
	if _, err := w.db.db.Exec(`INSERT INTO pairings(id,code_hash,account_id,new_device_pub,state,expires_at) VALUES(?,?,?,?,?,?)`,
		cryptokit.ID(), cryptokit.Hash(cryptokit.Token()), acc1.AccountID, []byte{}, proto.PairingWaiting, w.now.Add(time.Minute).UnixMilli()); err != nil {
		t.Fatal(err)
	}

	// Create a chat as device 1, join a second collaborator (Lee), and create an open link as device 2.
	chatID, robinSeat, robinCred, _, chatKey := makeChat(t, w, acc1.DeviceToken)
	_, dev1ID, dev1Sec, _ := proto.ParseBearer(acc1.DeviceToken)
	_, dev2ID, dev2Sec, _ := proto.ParseBearer(acc2.DeviceToken)
	robinSeatTok := proto.FormatSeatToken(dev1ID, dev1Sec, robinSeat)
	robinSeatTok2 := proto.FormatSeatToken(dev2ID, dev2Sec, robinSeat)

	linkID := cryptokit.ID()
	linkProof := cryptokit.Token()
	if st, code := w.req("POST", "/v1/chats/"+chatID+"/links", robinSeatTok2, "10.0.0.2", proto.CreateLink{
		ID:        linkID,
		ProofHash: cryptokit.Hash(linkProof),
		Note:      []byte("open-link"),
		History:   "now",
	}, nil); st != http.StatusOK {
		t.Fatalf("addLink got %d %s", st, code)
	}
	leeLinkID := cryptokit.ID()
	leeLinkProof := cryptokit.Token()
	if st, code := w.req("POST", "/v1/chats/"+chatID+"/links", robinSeatTok, "10.0.0.1", proto.CreateLink{
		ID:        leeLinkID,
		ProofHash: cryptokit.Hash(leeLinkProof),
		Note:      []byte("lee-link"),
		History:   "all",
	}, nil); st != http.StatusOK {
		t.Fatalf("addLink lee got %d %s", st, code)
	}
	leePriv, leePub, _ := cryptokit.SigningKey()
	leeSeat := hex.EncodeToString(leePub)
	leeCred := cryptokit.Token()
	leeCard, err := proto.Seal(chatKey, 1, leePriv, proto.ForCard, chatID, leeSeat, "", []byte(`{"person":"Lee"}`))
	if err != nil {
		t.Fatal(err)
	}
	if st, code := w.req("POST", "/v1/links/"+leeLinkID+"/join", "", "10.0.0.3", proto.JoinRequest{
		Proof:          leeLinkProof,
		Seat:           leeSeat,
		CredentialHash: cryptokit.Hash(leeCred),
		Card:           leeCard,
	}, nil); st != http.StatusOK {
		t.Fatalf("lee join got %d %s", st, code)
	}

	// Subscribe both devices to account & chat streams and Lee to the chat stream.
	s1, close1 := w.openStream(proto.StreamRequest{AccountDevice: acc1.DeviceToken, Chats: []proto.StreamChat{{Chat: chatID, Credential: robinSeatTok}}}, "10.0.0.1")
	defer close1()
	s2, close2 := w.openStream(proto.StreamRequest{AccountDevice: acc2.DeviceToken}, "10.0.0.2")
	defer close2()
	sLee, closeLee := w.openStream(proto.StreamRequest{Chats: []proto.StreamChat{{Chat: chatID, Credential: leeCred}}}, "10.0.0.3")
	defer closeLee()
	if !waitEvent(t, s1).Ready || !waitEvent(t, s2).Ready || !waitEvent(t, sLee).Ready {
		t.Fatal("streams did not become ready")
	}

	// Wrong password fails with 401 no_match and is rate-limited per device.
	if st, code := w.req("DELETE", "/v1/accounts/current", acc1.DeviceToken, "10.0.0.1", proto.DeleteAccountRequest{Proof: wrongProof}, nil); st != http.StatusUnauthorized || code != proto.ErrNoMatch {
		t.Fatalf("wrong proof got %d %s, want 401 %s", st, code, proto.ErrNoMatch)
	}
	for i := 1; i < FailedPasswordPerDevicePerTenMinutes; i++ {
		if st, code := w.req("DELETE", "/v1/accounts/current", acc1.DeviceToken, "10.0.0.1", proto.DeleteAccountRequest{Proof: wrongProof}, nil); st != http.StatusUnauthorized || code != proto.ErrNoMatch {
			t.Fatalf("attempt %d got %d %s, want 401 %s", i+1, st, code, proto.ErrNoMatch)
		}
	}
	if st, code := w.req("DELETE", "/v1/accounts/current", acc1.DeviceToken, "10.0.0.1", proto.DeleteAccountRequest{Proof: proof}, nil); st != http.StatusTooManyRequests || code != proto.ErrLimited {
		t.Fatalf("rate-limited device got %d %s, want 429 %s", st, code, proto.ErrLimited)
	}

	// Second device has its own bucket and deletes the account cleanly.
	if st, code := w.req("DELETE", "/v1/accounts/current", acc2.DeviceToken, "10.0.0.2", proto.DeleteAccountRequest{Proof: proof}, nil); st != http.StatusOK {
		t.Fatalf("deleteAccount got %d %s", st, code)
	}

	// Both devices receive device_removed on their streams.
	waitGone := func(ch <-chan proto.StreamEvent, label string) {
		t.Helper()
		deadline := time.After(2 * time.Second)
		for {
			select {
			case ev, ok := <-ch:
				if !ok {
					t.Fatalf("%s stream closed before device_removed", label)
				}
				if ev.Account != nil && ev.Account.Gone == proto.ErrDeviceRemoved {
					return
				}
			case <-deadline:
				t.Fatalf("%s stream timed out waiting for device_removed", label)
			}
		}
	}
	waitGone(s1, "dev1")
	waitGone(s2, "dev2")

	// Verify all account rows, devices, pairings, and email_codes are permanently gone.
	for _, tc := range []struct {
		query string
		arg   string
	}{
		{`SELECT COUNT(*) FROM accounts WHERE id=?`, acc1.AccountID},
		{`SELECT COUNT(*) FROM devices WHERE account_id=?`, acc1.AccountID},
		{`SELECT COUNT(*) FROM pairings WHERE account_id=?`, acc1.AccountID},
		{`SELECT COUNT(*) FROM email_codes WHERE account_id=?`, acc1.AccountID},
	} {
		var n int
		if err := w.db.db.QueryRow(tc.query, tc.arg).Scan(&n); err != nil || n != 0 {
			t.Fatalf("%s got %d (err=%v), want 0", tc.query, n, err)
		}
	}

	// Open link created by device 2 is revoked.
	var linkState string
	if err := w.db.db.QueryRow(`SELECT state FROM links WHERE id=?`, linkID).Scan(&linkState); err != nil || linkState != "revoked" {
		t.Fatalf("link state=%q (err=%v), want revoked", linkState, err)
	}

	// Robin's seat has cleared account_id and invalidated cred_hash; old single-device credential cannot authenticate.
	var seatAcc, seatCredHash string
	if err := w.db.db.QueryRow(`SELECT account_id, cred_hash FROM seats WHERE chat=? AND id=?`, chatID, robinSeat).Scan(&seatAcc, &seatCredHash); err != nil {
		t.Fatal(err)
	}
	if seatAcc != "" || seatCredHash != "deleted:"+robinSeat {
		t.Fatalf("seat not cleared: account_id=%q cred_hash=%q", seatAcc, seatCredHash)
	}
	if st, _ := w.req("GET", "/v1/chats/"+chatID+"/state", robinCred, "10.0.0.1", nil, nil); st != http.StatusNotFound {
		t.Fatalf("old single-device seat credential got %d, want 404", st)
	}

	// Lee's chat remains completely intact and readable.
	if st, code := w.req("GET", "/v1/chats/"+chatID+"/state", leeCred, "10.0.0.3", nil, nil); st != http.StatusOK {
		t.Fatalf("Lee's chat state got %d %s, want 200", st, code)
	}

	// A second member in the same chat can also claim and delete their account without hitting UNIQUE(chat, cred_hash).
	leeAcc, _, leeSalt := makeAccount(t, w, "lee", "lee-pw", nil)
	leeProof, _ := stretch(t, "lee-pw", leeSalt, fastTestKDF)
	leeClaimSig, err := proto.SignClaim(leePriv, chatID, leeSeat, leeAcc.AccountID)
	if err != nil {
		t.Fatal(err)
	}
	if st, code := w.req("PUT", "/v1/chats/"+chatID+"/seats/"+leeSeat+"/claim", leeAcc.DeviceToken, "10.0.0.3", proto.ClaimSeatRequest{Sig: leeClaimSig}, nil); st != http.StatusOK {
		t.Fatalf("lee claim got %d %s", st, code)
	}
	if st, code := w.req("DELETE", "/v1/accounts/current", leeAcc.DeviceToken, "10.0.0.3", proto.DeleteAccountRequest{Proof: leeProof}, nil); st != http.StatusOK {
		t.Fatalf("second member deleteAccount in same chat got %d %s", st, code)
	}

	// Username "robin" and email "robin@example.org" are immediately freed.
	recreated, _, _ := makeAccount(t, w, "robin", "new-pw", nil)
	if recreated.AccountID == acc1.AccountID {
		t.Fatal("recreated account reused deleted account ID")
	}
}
