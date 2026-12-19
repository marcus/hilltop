package client

import (
	"context"
	"crypto/ecdh"
	"crypto/rand"
	"database/sql"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"maps"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"time"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/meet/proto"
)

const (
	accountConfigKey           = "account"
	pendingRevocationsConfig   = "pending_revocations"
	pairingConfigPrefix        = "pairing:"
	defaultPairingPollInterval = 500 * time.Millisecond
)

type chatVaultMeta struct {
	PinnedAt      int64 `json:"pinned_at,omitempty"`
	ModeAt        int64 `json:"mode_at,omitempty"`
	SnoozeAt      int64 `json:"snooze_at,omitempty"`
	CredUpdatedAt int64 `json:"cred_updated_at,omitempty"`
	UpdatedAt     int64 `json:"updated_at,omitempty"`
}

// AccountState is the signed-in account persisted in the profile's config table.
// It is never returned directly to callers or printed by the CLI.
type AccountState struct {
	AccountID        string                   `json:"account_id"`
	Username         string                   `json:"username"`
	HomeServer       string                   `json:"home_server"`
	DeviceID         string                   `json:"device_id"`
	DeviceToken      string                   `json:"device_token"`
	DeviceName       string                   `json:"device_name,omitempty"`
	DeviceKind       string                   `json:"device_kind,omitempty"`
	VaultKey         []byte                   `json:"vault_key"`
	VaultVer         int64                    `json:"vault_ver"`
	DevicesRev       int64                    `json:"devices_rev"`
	VaultDirty       bool                     `json:"vault_dirty,omitempty"`
	Name             string                   `json:"name,omitempty"`
	NameAt           int64                    `json:"name_at,omitempty"`
	Icon             string                   `json:"icon,omitempty"`
	IconAt           int64                    `json:"icon_at,omitempty"`
	NotifDefaults    map[string]string        `json:"notif_defaults,omitempty"`
	ChatMeta         map[string]chatVaultMeta `json:"chat_meta,omitempty"`
	AgentMeta        map[string]int64         `json:"agent_meta,omitempty"`
	AgentTombstones  map[string]VaultAgent    `json:"agent_tombstones,omitempty"`
	LocalRemoved     map[string]int64         `json:"local_removed,omitempty"`
	DeviceNames      map[string]string        `json:"device_names,omitempty"`
	PendingRotations []VaultPendingRotation   `json:"pending_rotations,omitempty"`
}

// PendingRevocation holds only the remote server URL and bearer token of an
// offline sign-out so no chat data or keys remain on disk after signing out.
type PendingRevocation struct {
	Server string `json:"server"`
	Token  string `json:"token"`
}

// AccountView is the safe, public summary of the profile's account state.
type AccountView struct {
	SignedIn         bool   `json:"signed_in"`
	AccountID        string `json:"account_id,omitempty"`
	Username         string `json:"username,omitempty"`
	HomeServer       string `json:"home_server,omitempty"`
	DeviceID         string `json:"device_id,omitempty"`
	DeviceName       string `json:"device_name,omitempty"`
	DeviceKind       string `json:"device_kind,omitempty"`
	VaultVer         int64  `json:"vault_ver,omitempty"`
	DevicesRev       int64  `json:"devices_rev,omitempty"`
	PendingRotations int    `json:"pending_rotations,omitempty"`
}

// CreateAccountOptions configures account creation on a home server.
type CreateAccountOptions struct {
	Username   string
	Password   string
	Server     string
	DeviceName string
	DeviceKind string
	KDF        *cryptokit.KDFParams // optional override (tests); nil uses cryptokit.DefaultKDF
}

// SignInOptions configures username/password sign-in.
type SignInOptions struct {
	Username   string
	Password   string
	Server     string
	DeviceName string
	DeviceKind string
}

// SignInResult summarizes the account and chat merge after sign-in or pairing.
type SignInResult struct {
	Account      AccountView `json:"account"`
	AddedChats   int         `json:"added_chats"`
	ClaimedChats int         `json:"claimed_chats"`
	MergedChats  int         `json:"merged_chats"`
}

// DeviceView describes one active device on the account with its decrypted name.
type DeviceView struct {
	ID         string `json:"id"`
	Name       string `json:"name,omitempty"`
	Kind       string `json:"kind,omitempty"`
	CreatedAt  int64  `json:"created_at"`
	LastSeenAt int64  `json:"last_seen_at"`
	Current    bool   `json:"current,omitempty"`
}

// DevicesView lists all active devices on the account.
type DevicesView struct {
	Devices    []DeviceView `json:"devices"`
	DevicesRev int64        `json:"devices_rev"`
}

// SignOutResult reports the outcome of a passwordless, offline-safe sign-out.
type SignOutResult struct {
	SignedOut         bool `json:"signed_out"`
	RemoteRevoked     bool `json:"remote_revoked"`
	PendingRevocation bool `json:"pending_revocation,omitempty"`
}

// RemoveDeviceOptions configures removing another device.
type RemoveDeviceOptions struct {
	DeviceID    string
	Password    string
	NewPassword string
	KDF         *cryptokit.KDFParams // optional override for NewPassword (tests)
}

// RemoveDeviceResult reports the outcome of removing another device.
type RemoveDeviceResult struct {
	Removed          string `json:"removed"`
	DevicesRev       int64  `json:"devices_rev"`
	PasswordChanged  bool   `json:"password_changed,omitempty"`
	RotatedChats     int    `json:"rotated_chats"`
	PendingRotations int    `json:"pending_rotations"`
}

// PairingSession is created by the approving device for QR pairing.
type PairingSession struct {
	ID        string `json:"id"`
	URL       string `json:"url"`
	ExpiresAt int64  `json:"expires_at"`
}

// PairingStatusView reports the current state of a pairing session.
type PairingStatusView struct {
	ID         string `json:"id"`
	State      string `json:"state"`
	ExpiresAt  int64  `json:"expires_at"`
	DeviceName string `json:"device_name,omitempty"`
	DeviceKind string `json:"device_kind,omitempty"`
	DeviceID   string `json:"device_id,omitempty"`
}

// ApprovePairingResult reports the newly added device ID after approval.
type ApprovePairingResult struct {
	DeviceID   string `json:"device_id"`
	DevicesRev int64  `json:"devices_rev"`
}

// PairRequestState holds the ephemeral state between RequestPairing and FinishPairing.
type PairRequestState struct {
	Server     string `json:"server"`
	ID         string `json:"id"`
	Code       string `json:"code"`
	Priv       []byte `json:"priv"`
	DeviceName string `json:"device_name,omitempty"`
	DeviceKind string `json:"device_kind,omitempty"`
}

// PairOptions configures QR pairing from the new device.
type PairOptions struct {
	DeviceName   string
	DeviceKind   string
	PollInterval time.Duration
}

// detectDeviceKind returns a short, non-identifying device kind.
func detectDeviceKind() string {
	switch runtime.GOOS {
	case "darwin":
		return "mac"
	case "ios":
		return "iphone"
	case "linux":
		return "linux"
	case "windows":
		return "windows"
	default:
		return runtime.GOOS
	}
}

func defaultDeviceKind(kind string) string {
	kind = strings.TrimSpace(strings.ToLower(kind))
	if kind == "" {
		return detectDeviceKind()
	}
	if len(kind) > 32 {
		kind = kind[:32]
	}
	return kind
}

func (acc *AccountState) view() AccountView {
	if acc == nil || acc.AccountID == "" {
		return AccountView{}
	}
	return AccountView{
		SignedIn:         true,
		AccountID:        acc.AccountID,
		Username:         acc.Username,
		HomeServer:       acc.HomeServer,
		DeviceID:         acc.DeviceID,
		DeviceName:       acc.DeviceName,
		DeviceKind:       acc.DeviceKind,
		VaultVer:         acc.VaultVer,
		DevicesRev:       acc.DevicesRev,
		PendingRotations: len(acc.PendingRotations),
	}
}

func loadAccountTx(tx *sql.Tx) (*AccountState, error) {
	var raw string
	err := tx.QueryRow(`SELECT value FROM config WHERE key=?`, accountConfigKey).Scan(&raw)
	if err == sql.ErrNoRows || raw == "" {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	var acc AccountState
	if err := json.Unmarshal([]byte(raw), &acc); err != nil {
		return nil, nil
	}
	if acc.AccountID == "" {
		return nil, nil
	}
	return &acc, nil
}

func saveAccountTx(tx *sql.Tx, acc *AccountState) error {
	b, err := json.Marshal(acc)
	if err != nil {
		return err
	}
	_, err = tx.Exec(`INSERT INTO config VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value`, accountConfigKey, string(b))
	return err
}

func (c *Client) loadAccount() *AccountState {
	var acc *AccountState
	_ = c.Store.View(func(tx *sql.Tx) error {
		var err error
		acc, err = loadAccountTx(tx)
		return err
	})
	return acc
}

func (c *Client) requireAccount() (*AccountState, error) {
	acc := c.loadAccount()
	if acc == nil {
		return nil, fail("not_signed_in", "You are not signed in to an account.")
	}
	return acc, nil
}

func (c *Client) saveAccount(acc *AccountState) error {
	return c.Store.Update(func(tx *sql.Tx) error {
		return saveAccountTx(tx, acc)
	})
}

func (c *Client) updateAccount(fn func(*AccountState) error) error {
	return c.Store.Update(func(tx *sql.Tx) error {
		acc, err := loadAccountTx(tx)
		if err != nil || acc == nil {
			return err
		}
		if err := fn(acc); err != nil {
			return err
		}
		return saveAccountTx(tx, acc)
	})
}

// Account returns the public account view for this profile.
func (c *Client) Account() AccountView {
	return c.loadAccount().view()
}

// homeBearer returns the account device bearer token when talking to home_server,
// or "" for single-device profiles and third-party servers.
func (c *Client) homeBearer(server string) string {
	acc := c.loadAccount()
	if acc == nil || acc.HomeServer != server {
		return ""
	}
	return acc.DeviceToken
}

// chatBearer returns the Authorization bearer token for a chat request:
// "<device_id>.<secret>.<seat_id>" for signed-in home-server chats, or the
// per-seat credential for single-device profiles and third-party servers.
func (c *Client) chatBearer(ch *chatRow) string {
	acc := c.loadAccount()
	if acc != nil && acc.HomeServer == ch.Server {
		_, devID, secret, _ := proto.ParseBearer(acc.DeviceToken)
		if devID != "" && secret != "" && ch.Seat != "" {
			return proto.FormatSeatToken(devID, secret, ch.Seat)
		}
	}
	return ch.Credential
}

func (c *Client) isCurrentDeviceBearer(server, bearer string) bool {
	if bearer == "" {
		return false
	}
	acc := c.loadAccount()
	if acc == nil || acc.HomeServer != server {
		return false
	}
	_, curDev, curSec, _ := proto.ParseBearer(acc.DeviceToken)
	_, dev, sec, _ := proto.ParseBearer(bearer)
	return curDev != "" && curDev == dev && curSec == sec
}

// markVaultDirtyTx flags the vault to be pushed and updates per-entity metadata
// timestamps when signed in. It is a no-op for single-device profiles.
func (c *Client) markVaultDirtyTx(tx *sql.Tx, fn func(*AccountState, int64)) {
	acc, err := loadAccountTx(tx)
	if err != nil || acc == nil {
		return
	}
	if acc.ChatMeta == nil {
		acc.ChatMeta = map[string]chatVaultMeta{}
	}
	if acc.AgentMeta == nil {
		acc.AgentMeta = map[string]int64{}
	}
	if acc.AgentTombstones == nil {
		acc.AgentTombstones = map[string]VaultAgent{}
	}
	if acc.LocalRemoved == nil {
		acc.LocalRemoved = map[string]int64{}
	}
	acc.VaultDirty = true
	if fn != nil {
		fn(acc, c.now())
	}
	_ = saveAccountTx(tx, acc)
}

func (c *Client) markVaultDirty(fn func(*AccountState, int64)) {
	_ = c.Store.Update(func(tx *sql.Tx) error {
		c.markVaultDirtyTx(tx, fn)
		return nil
	})
}

func (c *Client) pendingRevocations() []PendingRevocation {
	raw := c.Store.Config(pendingRevocationsConfig)
	if raw == "" {
		return nil
	}
	var out []PendingRevocation
	_ = json.Unmarshal([]byte(raw), &out)
	return out
}

func (c *Client) savePendingRevocations(list []PendingRevocation) error {
	if len(list) == 0 {
		return c.Store.Update(func(tx *sql.Tx) error {
			_, err := tx.Exec(`DELETE FROM config WHERE key=?`, pendingRevocationsConfig)
			return err
		})
	}
	b, _ := json.Marshal(list)
	return c.Store.SetConfig(pendingRevocationsConfig, string(b))
}

func (c *Client) flushPendingRevocations(ctx context.Context) {
	list := c.pendingRevocations()
	if len(list) == 0 {
		return
	}
	var keep []PendingRevocation
	for _, r := range list {
		err := c.callRaw(ctx, "", "DELETE", r.Server, "/v1/devices/current", r.Token, nil, nil, false)
		if err == errOffline {
			keep = append(keep, r)
		}
		// Any server answer (200, device_removed, not_found) means the token is done.
	}
	if len(keep) != len(list) {
		_ = c.savePendingRevocations(keep)
	}
}

// wipeLocal removes all chats, messages, files, outbox, markers, links, agents,
// and account secrets from the profile. When pendingRev is non-nil, only that
// remote revocation token is stored (for offline sign-out).
func (c *Client) wipeLocal(pendingRev *PendingRevocation) error {
	c.mu.Lock()
	c.epochs = map[string]string{}
	c.mu.Unlock()
	err := c.Store.Update(func(tx *sql.Tx) error {
		for _, t := range []string{"entries", "members", "markers", "thread_markers", "agents", "links", "outbox", "uploads", "chats"} {
			if _, err := tx.Exec(`DELETE FROM ` + t); err != nil {
				return err
			}
		}
		for _, q := range []string{
			`DELETE FROM config WHERE key IN ('account','name','icon')`,
			`DELETE FROM config WHERE key LIKE 'join:%'`,
			`DELETE FROM config WHERE key LIKE 'pairing:%'`,
		} {
			if _, err := tx.Exec(q); err != nil {
				return err
			}
		}
		if pendingRev != nil && pendingRev.Server != "" && pendingRev.Token != "" {
			var list []PendingRevocation
			var raw string
			if tx.QueryRow(`SELECT value FROM config WHERE key=?`, pendingRevocationsConfig).Scan(&raw) == nil && raw != "" {
				_ = json.Unmarshal([]byte(raw), &list)
			}
			list = append(list, *pendingRev)
			b, _ := json.Marshal(list)
			if _, err := tx.Exec(`INSERT INTO config VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value`, pendingRevocationsConfig, string(b)); err != nil {
				return err
			}
		}
		return nil
	})
	_ = os.RemoveAll(filepath.Join(c.Store.Dir(), "files"))
	return err
}

func accountRefusal(err error) error {
	if err == errOffline {
		return fail("offline", "Hilltop could not reach the server. Check your connection and try again.")
	}
	if pe, ok := err.(*proto.Error); ok {
		switch pe.Code {
		case proto.ErrNoMatch:
			return fail(pe.Code, "Wrong username or password.")
		case proto.ErrUsernameTaken:
			return fail(pe.Code, "That username is already taken.")
		case proto.ErrDeviceRemoved:
			return fail(pe.Code, "This device was removed from the account.")
		case proto.ErrDevicesFull:
			return fail(pe.Code, "This account has reached its limit of active devices.")
		case proto.ErrPairingExpired:
			return fail(pe.Code, "This pairing code has expired. Start a new one.")
		case proto.ErrPairingUsed:
			return fail(pe.Code, "This pairing code has already been used.")
		case proto.ErrLimited:
			return fail(pe.Code, "Too many attempts. Try again in a few minutes.")
		case proto.ErrBadRequest:
			return fail(pe.Code, "The server could not accept that request.")
		case proto.ErrForbidden:
			return fail(pe.Code, "Not allowed yet.")
		case proto.ErrNotFound:
			return fail(pe.Code, "Not found.")
		case proto.ErrStale:
			return fail(pe.Code, "Another device updated this first. Try again.")
		}
	}
	return err
}

func normalizeAndCheckUsername(u string) (string, error) {
	u = proto.NormalizeUsername(u)
	if !proto.ValidUsername(u) {
		return "", fail("bad_username", "A username is 3 to 30 lowercase letters, digits, dots, underscores or hyphens.")
	}
	return u, nil
}

// --- Vault pull / push / reconcile ---

// SyncVault pulls the remote vault, reconciles it with local state, and pushes
// if local state has unsynced changes. Returns whether the active chat list changed.
func (c *Client) SyncVault(ctx context.Context) (chatsChanged bool, err error) {
	acc := c.loadAccount()
	if acc == nil {
		return false, nil
	}
	if acc.VaultDirty {
		return c.pushVault(ctx)
	}
	return c.pullVault(ctx)
}

func (c *Client) pullVault(ctx context.Context) (chatsChanged bool, err error) {
	acc := c.loadAccount()
	if acc == nil {
		return false, nil
	}
	var res proto.VaultResponse
	if err := c.call(ctx, "GET", acc.HomeServer, "/v1/vault", acc.DeviceToken, nil, &res); err != nil {
		return false, err
	}
	if len(res.Vault) == 0 && res.VaultVer == 0 {
		// No vault stored yet; push ours.
		return c.pushVault(ctx)
	}
	if res.VaultVer == acc.VaultVer && !acc.VaultDirty {
		return false, nil
	}
	remote, err := openVault(acc.VaultKey, acc.AccountID, res.Vault)
	if err != nil {
		return false, err
	}
	local, err := c.snapshotVault(acc)
	if err != nil {
		return false, err
	}
	merged := mergeVaults(remote, local)
	changed, err := c.applyVault(merged, res.VaultVer)
	if err != nil {
		return false, err
	}
	if acc.VaultDirty {
		pchanged, perr := c.pushVault(ctx)
		return changed || pchanged, perr
	}
	return changed, nil
}

func (c *Client) pushVault(ctx context.Context) (chatsChanged bool, err error) {
	for range 5 {
		acc := c.loadAccount()
		if acc == nil {
			return chatsChanged, nil
		}
		var remote *Vault
		var res proto.VaultResponse
		err := c.call(ctx, "GET", acc.HomeServer, "/v1/vault", acc.DeviceToken, nil, &res)
		if err != nil {
			return chatsChanged, err
		}
		if len(res.Vault) > 0 {
			remote, err = openVault(acc.VaultKey, acc.AccountID, res.Vault)
			if err != nil {
				return chatsChanged, err
			}
		} else {
			remote = newVault()
		}
		local, err := c.snapshotVault(acc)
		if err != nil {
			return chatsChanged, err
		}
		merged := mergeVaults(remote, local)
		changed, err := c.applyVault(merged, res.VaultVer)
		if err != nil {
			return chatsChanged, err
		}
		chatsChanged = chatsChanged || changed

		blob, err := sealVault(acc.VaultKey, acc.AccountID, merged)
		if err != nil {
			return chatsChanged, err
		}
		on := res.VaultVer
		var putRes proto.PutVaultResponse
		err = c.call(ctx, "PUT", acc.HomeServer, "/v1/vault", acc.DeviceToken, proto.PutVaultRequest{Vault: blob, On: &on}, &putRes)
		if refusal(err) == proto.ErrStale {
			continue
		}
		if err != nil {
			return chatsChanged, err
		}
		_ = c.updateAccount(func(a *AccountState) error {
			a.VaultVer = putRes.VaultVer
			a.VaultDirty = false
			return nil
		})
		return chatsChanged, nil
	}
	return chatsChanged, fail(proto.ErrStale, "Could not sync the account vault after several concurrent updates.")
}

// --- Account creation, sign-in, and chat merging ---

// CreateAccount creates a new account on the home server, claims all existing
// local chats on that server, and uploads the initial encrypted vault.
func (c *Client) CreateAccount(ctx context.Context, opts CreateAccountOptions) (*AccountView, error) {
	if c.loadAccount() != nil {
		return nil, fail("already_signed_in", "This profile is already signed in to an account.")
	}
	username, err := normalizeAndCheckUsername(opts.Username)
	if err != nil {
		return nil, err
	}
	if opts.Password == "" {
		return nil, fail("bad_password", "Choose a password.")
	}
	homeServer, err := c.server(opts.Server)
	if err != nil {
		return nil, err
	}
	c.flushPendingRevocations(ctx)

	kdf := cryptokit.DefaultKDF
	if opts.KDF != nil {
		kdf = *opts.KDF
	}
	salt := cryptokit.Random(cryptokit.PasswordSaltSize)
	proof, wrapKey, err := cryptokit.StretchPassword(opts.Password, salt, kdf)
	if err != nil {
		return nil, err
	}
	vaultKey := cryptokit.Random(cryptokit.KeySize)
	wrapped, err := wrapVaultKey(wrapKey, vaultKey)
	if err != nil {
		return nil, err
	}
	deviceName := strings.TrimSpace(opts.DeviceName)
	deviceKind := defaultDeviceKind(opts.DeviceKind)
	sealedName, err := sealDeviceName(vaultKey, deviceName)
	if err != nil {
		return nil, err
	}

	var auth proto.AccountAuthResponse
	err = c.call(ctx, "POST", homeServer, "/v1/accounts", "", proto.CreateAccountRequest{
		Username:        username,
		Salt:            salt,
		KDF:             kdf.Encode(),
		Proof:           hex.EncodeToString(proof),
		WrappedVaultKey: wrapped,
		DeviceName:      sealedName,
		DeviceKind:      deviceKind,
	}, &auth)
	if err != nil {
		return nil, accountRefusal(err)
	}

	now := c.now()
	prof := c.Profile()
	acc := &AccountState{
		AccountID:   auth.AccountID,
		Username:    auth.Username,
		HomeServer:  homeServer,
		DeviceID:    auth.DeviceID,
		DeviceToken: auth.DeviceToken,
		DeviceName:  deviceName,
		DeviceKind:  deviceKind,
		VaultKey:    vaultKey,
		VaultVer:    auth.VaultVer,
		DevicesRev:  auth.DevicesRev,
		VaultDirty:  true,
		Name:        prof.Name,
		Icon:        prof.Icon,
		ChatMeta:    map[string]chatVaultMeta{},
		AgentMeta:   map[string]int64{},
		DeviceNames: map[string]string{},
	}
	if prof.Name != "" {
		acc.NameAt = now
	}
	if prof.Icon != "" {
		acc.IconAt = now
	}
	if deviceName != "" {
		acc.DeviceNames[auth.DeviceID] = deviceName
	}
	if err := c.Store.Update(func(tx *sql.Tx) error {
		if err := saveAccountTx(tx, acc); err != nil {
			return err
		}
		_, _ = tx.Exec(`INSERT INTO config VALUES('server',?) ON CONFLICT(key) DO UPDATE SET value=excluded.value`, homeServer)
		_, _ = tx.Exec(`UPDATE agents SET device_id=?, device_name=? WHERE name<>'' AND device_id=''`, auth.DeviceID, deviceName)
		return nil
	}); err != nil {
		return nil, err
	}

	// Claim all existing local active chats on homeServer.
	chats, _ := c.Store.Chats()
	for _, ch := range chats {
		if ch.State != Active || ch.Server != homeServer {
			continue
		}
		var pendingCreate int
		_ = c.Store.View(func(tx *sql.Tx) error {
			return tx.QueryRow(`SELECT COUNT(*) FROM outbox WHERE chat=? AND op=?`, ch.ID, opCreate).Scan(&pendingCreate)
		})
		if pendingCreate > 0 {
			c.Sync(ctx, ch.ID)
			continue
		}
		_ = c.claimSeat(ctx, ch, acc)
	}

	// Upload initial vault bound to account_id.
	if _, err := c.pushVault(ctx); err != nil && err != errOffline {
		return nil, accountRefusal(err)
	}
	v := c.Account()
	return &v, nil
}

// SignIn authenticates with username and password, opens the encrypted vault,
// merges any pre-existing local chats, and syncs everything.
func (c *Client) SignIn(ctx context.Context, opts SignInOptions) (*SignInResult, error) {
	if c.loadAccount() != nil {
		return nil, fail("already_signed_in", "This profile is already signed in to an account.")
	}
	username, err := normalizeAndCheckUsername(opts.Username)
	if err != nil {
		return nil, err
	}
	if opts.Password == "" {
		return nil, fail("bad_password", "Enter your password.")
	}
	homeServer, err := c.server(opts.Server)
	if err != nil {
		return nil, err
	}
	c.flushPendingRevocations(ctx)

	var params proto.LoginParamsResponse
	if err := c.call(ctx, "GET", homeServer, "/v1/accounts/login-params?username="+username, "", nil, &params); err != nil {
		return nil, accountRefusal(err)
	}
	kdf, err := cryptokit.ParseKDFParams(params.KDF)
	if err != nil {
		return nil, fail("bad_server", "The server returned invalid password parameters.")
	}
	proof, wrapKey, err := cryptokit.StretchPassword(opts.Password, params.Salt, kdf)
	if err != nil {
		return nil, err
	}
	deviceName := strings.TrimSpace(opts.DeviceName)
	deviceKind := defaultDeviceKind(opts.DeviceKind)

	// Device name cannot be sealed before vault_key is unwrapped, so omit it on
	// the wire and store it inside the encrypted vault immediately after login.
	var auth proto.AccountAuthResponse
	if err := c.call(ctx, "POST", homeServer, "/v1/accounts/login", "", proto.LoginRequest{
		Username:   username,
		Proof:      hex.EncodeToString(proof),
		DeviceKind: deviceKind,
	}, &auth); err != nil {
		return nil, accountRefusal(err)
	}

	vaultKey, err := unwrapVaultKey(wrapKey, auth.WrappedVaultKey)
	if err != nil {
		return nil, fail("vault_corrupt", "Could not unlock the account vault key.")
	}
	remoteVault, err := openVault(vaultKey, auth.AccountID, auth.Vault)
	if err != nil {
		return nil, err
	}
	return c.completeSignIn(ctx, homeServer, auth.AccountID, auth.Username, auth.DeviceID, auth.DeviceToken, deviceName, deviceKind, vaultKey, auth.VaultVer, auth.DevicesRev, remoteVault)
}

func (c *Client) completeSignIn(ctx context.Context, homeServer, accountID, username, deviceID, deviceToken, deviceName, deviceKind string, vaultKey []byte, vaultVer, devicesRev int64, remoteVault *Vault) (*SignInResult, error) {
	remoteVault = normalizeVault(remoteVault)
	now := c.now()
	prof := c.Profile()

	acc := &AccountState{
		AccountID:   accountID,
		Username:    username,
		HomeServer:  homeServer,
		DeviceID:    deviceID,
		DeviceToken: deviceToken,
		DeviceName:  deviceName,
		DeviceKind:  deviceKind,
		VaultKey:    vaultKey,
		VaultVer:    vaultVer,
		DevicesRev:  devicesRev,
		VaultDirty:  true,
		Name:        prof.Name,
		Icon:        prof.Icon,
		ChatMeta:    map[string]chatVaultMeta{},
		AgentMeta:   map[string]int64{},
		DeviceNames: map[string]string{},
	}
	if prof.Name != "" && remoteVault.Name == "" {
		acc.NameAt = now
	}
	if prof.Icon != "" && remoteVault.Icon == "" {
		acc.IconAt = now
	}
	maps.Copy(acc.DeviceNames, remoteVault.Devices)
	if deviceName != "" {
		acc.DeviceNames[deviceID] = deviceName
	}

	localChats, err := c.Store.Chats()
	if err != nil {
		return nil, err
	}

	// Count added chats (remote active chats not present locally).
	localByID := map[string]*chatRow{}
	for _, ch := range localChats {
		localByID[ch.ID] = ch
	}
	res := &SignInResult{}
	for id, vc := range remoteVault.Chats {
		if _, exists := localByID[id]; !exists {
			if remAt := remoteVault.Removed[id]; remAt > 0 && remAt >= vc.Created {
				continue
			}
			res.AddedChats++
		}
	}

	// Save account state first so HTTP calls below can authenticate with the device token.
	if err := c.Store.Update(func(tx *sql.Tx) error {
		if err := saveAccountTx(tx, acc); err != nil {
			return err
		}
		_, _ = tx.Exec(`INSERT INTO config VALUES('server',?) ON CONFLICT(key) DO UPDATE SET value=excluded.value`, homeServer)
		_, _ = tx.Exec(`UPDATE agents SET device_id=?, device_name=? WHERE name<>'' AND device_id=''`, deviceID, deviceName)
		return nil
	}); err != nil {
		return nil, err
	}

	// Handle pre-existing local chats: claim unique ones and merge duplicate seats.
	type agentMove struct {
		name, icon, mode, deviceID, deviceName string
	}
	for _, lc := range localChats {
		if lc.State != Active {
			continue
		}
		rc, inRemote := remoteVault.Chats[lc.ID]
		if !inRemote || endedState(rc.State) {
			// Unique local chat: claim it on homeServer.
			if lc.Server == homeServer {
				var pendingCreate int
				_ = c.Store.View(func(tx *sql.Tx) error {
					return tx.QueryRow(`SELECT COUNT(*) FROM outbox WHERE chat=? AND op=?`, lc.ID, opCreate).Scan(&pendingCreate)
				})
				if pendingCreate > 0 {
					c.Sync(ctx, lc.ID)
				} else if err := c.claimSeat(ctx, lc, acc); err == nil {
					res.ClaimedChats++
				}
			} else {
				res.ClaimedChats++
			}
			continue
		}
		if rc.Seat == lc.Seat {
			continue
		}

		// Both account and this device already have seats in the same chat!
		// Keep the earlier seat, move the duplicate seat's agents to it, and leave the duplicate seat.
		res.MergedChats++
		localEarlier := lc.Created < rc.Created || (lc.Created == rc.Created && lc.Seat < rc.Seat)

		var localAgentsList []agentMove
		_ = c.Store.View(func(tx *sql.Tx) error {
			rows, err := tx.Query(`SELECT name, icon, mode, device_id, device_name FROM agents WHERE chat=? AND name<>''`, lc.ID)
			if err != nil {
				return err
			}
			defer rows.Close()
			for rows.Next() {
				var a agentMove
				rows.Scan(&a.name, &a.icon, &a.mode, &a.deviceID, &a.deviceName)
				localAgentsList = append(localAgentsList, a)
			}
			return rows.Err()
		})

		if localEarlier {
			// Local seat is kept; ensure it's claimed on homeServer, and end the remote duplicate seat.
			if lc.Server == homeServer {
				_ = c.claimSeat(ctx, lc, acc)
			}
			c.endSeatDirect(ctx, acc, rc.Server, rc.ID, rc.Seat, rc.SeatPrivate, rc.Credential)
			// Override remote chat entry with local seat so merge keeps local.
			remoteVault.Chats[lc.ID] = VaultChat{
				ID: lc.ID, Server: lc.Server, Key: lc.Key, KeyNumber: lc.KeyNumber,
				Seat: lc.Seat, SeatPrivate: lc.SeatPrivate, Credential: lc.Credential,
				Title: lc.Title, State: lc.State, Created: lc.Created, UpdatedAt: now,
			}
			// Keep any agents from remoteVault on this chat.
			for k, va := range remoteVault.Agents {
				if va.Chat == lc.ID && va.RemovedAt == 0 {
					_ = c.Store.Update(func(tx *sql.Tx) error {
						res, _ := tx.Exec(`INSERT OR IGNORE INTO agents(chat, name, icon, mode, wake_cursor, join_wake, device_id, device_name) VALUES(?,?,?,?,?,0,?,?)`,
							lc.ID, va.Name, va.Icon, va.Mode, lc.Cursor, va.DeviceID, va.DeviceName)
						if n, _ := res.RowsAffected(); n > 0 {
							if ch, err := scanChat(tx.QueryRow(`SELECT `+chatCols+` FROM chats WHERE id=?`, lc.ID)); err == nil {
								saveOwnCard(tx, ch)
								enqueue(tx, ch.ID, opSeat, "")
								c.post(tx, ch, Body{Kind: "agent", Name: va.Name, Action: "brought"})
							}
						}
						return nil
					})
					_ = k
				}
			}
		} else {
			// Remote seat is kept; end the local duplicate seat and move local agents onto the kept seat.
			c.endSeatDirect(ctx, acc, lc.Server, lc.ID, lc.Seat, lc.SeatPrivate, lc.Credential)
			_ = c.Store.Update(func(tx *sql.Tx) error {
				for _, t := range []string{"entries", "members", "markers", "thread_markers", "links", "outbox", "uploads"} {
					tx.Exec(`DELETE FROM `+t+` WHERE chat=?`, lc.ID)
				}
				cred := rc.Credential
				if cred == "" {
					cred = cryptokit.Token()
				}
				tx.Exec(`UPDATE chats SET server=?, key=?, key_number=?, seat=?, seat_private=?, credential=?, title=?, cursor=0, from_pos=0, rev=-1, epoch='', eldest='', state=?, created=?, seat_ver=-1, changed=changed+1 WHERE id=?`,
					rc.Server, rc.Key, max(rc.KeyNumber, 1), rc.Seat, rc.SeatPrivate, cred, rc.Title, Active, rc.Created, lc.ID)
				if ch, err := scanChat(tx.QueryRow(`SELECT `+chatCols+` FROM chats WHERE id=?`, lc.ID)); err == nil {
					for _, a := range localAgentsList {
						res, _ := tx.Exec(`INSERT OR IGNORE INTO agents(chat, name, icon, mode, wake_cursor, join_wake, device_id, device_name) VALUES(?,?,?,?,0,0,?,?)`,
							lc.ID, a.name, a.icon, a.mode, a.deviceID, a.deviceName)
						if n, _ := res.RowsAffected(); n > 0 {
							c.post(tx, ch, Body{Kind: "agent", Name: a.name, Action: "brought"})
						}
					}
					saveOwnCard(tx, ch)
					enqueue(tx, ch.ID, opSeat, "")
				}
				return nil
			})
			_ = os.RemoveAll(c.fileFolder(lc.ID))
		}
	}

	// Merge and apply remote vault, then push merged vault.
	localSnap, err := c.snapshotVault(c.loadAccount())
	if err != nil {
		return nil, err
	}
	merged := mergeVaults(remoteVault, localSnap)
	if _, err := c.applyVault(merged, vaultVer); err != nil {
		return nil, err
	}
	_, _ = c.pushVault(ctx)

	// Sync all chats so history, cards, and read markers arrive right away.
	c.Sync(ctx, "")
	res.Account = c.Account()
	return res, nil
}

func (c *Client) claimSeat(ctx context.Context, ch *chatRow, acc *AccountState) error {
	sig, err := proto.SignClaim(ch.SeatPrivate, ch.ID, ch.Seat, acc.AccountID)
	if err != nil {
		return err
	}
	err = c.call(ctx, "PUT", ch.Server, "/v1/chats/"+ch.ID+"/seats/"+ch.Seat+"/claim", acc.DeviceToken, proto.ClaimSeatRequest{Sig: sig}, nil)
	if err != nil {
		c.refused(ch, err)
	}
	return err
}

func (c *Client) endSeatDirect(ctx context.Context, acc *AccountState, server, chatID, seatID string, seatPriv []byte, cred string) {
	sig, err := proto.SignEnd(seatPriv, chatID, seatID, seatID)
	if err != nil {
		return
	}
	bearer := cred
	if acc != nil && acc.HomeServer == server {
		_, devID, sec, _ := proto.ParseBearer(acc.DeviceToken)
		if devID != "" && sec != "" {
			// Try device bearer first (for seats already attached to this account).
			if err := c.call(ctx, "POST", server, "/v1/chats/"+chatID+"/seats/"+seatID+"/end", proto.FormatSeatToken(devID, sec, seatID), proto.EndRequest{Sig: sig}, nil); err == nil {
				return
			}
		}
	}
	if bearer != "" {
		_ = c.call(ctx, "POST", server, "/v1/chats/"+chatID+"/seats/"+seatID+"/end", bearer, proto.EndRequest{Sig: sig}, nil)
	}
}

// --- QR Pairing ---

// StartPairing opens a 2-minute QR pairing session from an already signed-in device.
func (c *Client) StartPairing(ctx context.Context) (*PairingSession, error) {
	acc, err := c.requireAccount()
	if err != nil {
		return nil, err
	}
	secret := cryptokit.Random(proto.SecretSize)
	id, code, noteKey, err := proto.PairingParts(secret)
	if err != nil {
		return nil, err
	}
	var res proto.CreatePairingResponse
	if err := c.call(ctx, "POST", acc.HomeServer, "/v1/pairings", acc.DeviceToken, proto.CreatePairingRequest{
		ID:       id,
		CodeHash: cryptokit.Hash(code),
	}, &res); err != nil {
		return nil, accountRefusal(err)
	}
	_ = c.Store.SetConfig(pairingConfigPrefix+id, base64.RawURLEncoding.EncodeToString(noteKey))
	return &PairingSession{
		ID:        res.ID,
		URL:       proto.FormatPairing(acc.HomeServer, secret),
		ExpiresAt: res.ExpiresAt,
	}, nil
}

func (c *Client) resolvePairingID(idOrURI string) (id string, noteKey []byte) {
	idOrURI = strings.TrimSpace(idOrURI)
	if _, secret, err := proto.ParsePairing(idOrURI); err == nil {
		pid, _, nk, err := proto.PairingParts(secret)
		if err == nil {
			return pid, nk
		}
	}
	if saved := c.Store.Config(pairingConfigPrefix + idOrURI); saved != "" {
		if b, err := base64.RawURLEncoding.DecodeString(saved); err == nil && len(b) == cryptokit.KeySize {
			return idOrURI, b
		}
	}
	return idOrURI, nil
}

// PairingStatus returns the current status of a pairing session for the approving device.
func (c *Client) PairingStatus(ctx context.Context, idOrURI string) (*PairingStatusView, error) {
	acc, err := c.requireAccount()
	if err != nil {
		return nil, err
	}
	id, noteKey := c.resolvePairingID(idOrURI)
	var res proto.PairingStatusResponse
	if err := c.call(ctx, "GET", acc.HomeServer, "/v1/pairings/"+id, acc.DeviceToken, nil, &res); err != nil {
		return nil, accountRefusal(err)
	}
	view := &PairingStatusView{
		ID:         res.ID,
		State:      res.State,
		ExpiresAt:  res.ExpiresAt,
		DeviceKind: res.Kind,
		DeviceID:   res.DeviceID,
	}
	if len(res.Note) > 0 && len(noteKey) == cryptokit.KeySize {
		if plain, err := proto.OpenPairingNote(noteKey, id, res.Note); err == nil {
			view.DeviceName = strings.TrimSpace(string(plain))
		}
	}
	return view, nil
}

// ApprovePairing seals vault_key to the requesting device's ephemeral X25519
// public key and approves the pairing session.
func (c *Client) ApprovePairing(ctx context.Context, idOrURI, deviceNameOverride string) (*ApprovePairingResult, error) {
	acc, err := c.requireAccount()
	if err != nil {
		return nil, err
	}
	id, noteKey := c.resolvePairingID(idOrURI)
	var st proto.PairingStatusResponse
	if err := c.call(ctx, "GET", acc.HomeServer, "/v1/pairings/"+id, acc.DeviceToken, nil, &st); err != nil {
		return nil, accountRefusal(err)
	}
	if st.State != proto.PairingRequested || len(st.Pub) != 32 {
		return nil, fail("pairing_not_ready", "No device is waiting to be approved for this pairing code.")
	}
	deviceName := strings.TrimSpace(deviceNameOverride)
	if deviceName == "" && len(st.Note) > 0 && len(noteKey) == cryptokit.KeySize {
		if plain, err := proto.OpenPairingNote(noteKey, id, st.Note); err == nil {
			deviceName = strings.TrimSpace(string(plain))
		}
	}
	sealedPayload, err := cryptokit.Box(st.Pub, acc.VaultKey, proto.PairingBoxContext(id))
	if err != nil {
		return nil, err
	}
	sealedName, err := sealDeviceName(acc.VaultKey, deviceName)
	if err != nil {
		return nil, err
	}
	var res proto.ApprovePairingResponse
	if err := c.call(ctx, "POST", acc.HomeServer, "/v1/pairings/"+id+"/approve", acc.DeviceToken, proto.ApprovePairingRequest{
		SealedPayload: sealedPayload,
		DeviceName:    sealedName,
		DeviceKind:    st.Kind,
	}, &res); err != nil {
		return nil, accountRefusal(err)
	}
	_ = c.Store.Update(func(tx *sql.Tx) error {
		tx.Exec(`DELETE FROM config WHERE key=?`, pairingConfigPrefix+id)
		return nil
	})
	_ = c.updateAccount(func(a *AccountState) error {
		if res.DevicesRev > a.DevicesRev {
			a.DevicesRev = res.DevicesRev
		}
		if deviceName != "" {
			if a.DeviceNames == nil {
				a.DeviceNames = map[string]string{}
			}
			a.DeviceNames[res.DeviceID] = deviceName
		}
		return nil
	})
	return &ApprovePairingResult{DeviceID: res.DeviceID, DevicesRev: res.DevicesRev}, nil
}

// RequestPairing submits this device's ephemeral X25519 public key for a QR pairing URI.
func (c *Client) RequestPairing(ctx context.Context, uri string, opts PairOptions) (*PairRequestState, error) {
	if c.loadAccount() != nil {
		return nil, fail("already_signed_in", "This profile is already signed in to an account.")
	}
	srv, secret, err := proto.ParsePairing(uri)
	if err != nil {
		return nil, fail("bad_pairing", err.Error())
	}
	id, code, noteKey, err := proto.PairingParts(secret)
	if err != nil {
		return nil, fail("bad_pairing", err.Error())
	}
	c.flushPendingRevocations(ctx)
	priv, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		return nil, err
	}
	deviceName := strings.TrimSpace(opts.DeviceName)
	deviceKind := defaultDeviceKind(opts.DeviceKind)
	var sealedNote []byte
	if deviceName != "" {
		sealedNote, err = proto.SealPairingNote(noteKey, id, []byte(deviceName))
		if err != nil {
			return nil, err
		}
	}
	if err := c.call(ctx, "POST", srv, "/v1/pairings/"+id+"/request", "", proto.PairingRequestBody{
		Code: code,
		Pub:  priv.PublicKey().Bytes(),
		Kind: deviceKind,
		Note: sealedNote,
	}, nil); err != nil {
		return nil, accountRefusal(err)
	}
	return &PairRequestState{
		Server:     srv,
		ID:         id,
		Code:       code,
		Priv:       priv.Bytes(),
		DeviceName: deviceName,
		DeviceKind: deviceKind,
	}, nil
}

// FinishPairing picks up the approved pairing payload, unboxes vault_key,
// opens the vault, and merges any pre-existing local chats.
func (c *Client) FinishPairing(ctx context.Context, st *PairRequestState) (*SignInResult, error) {
	if st == nil {
		return nil, fail("bad_pairing", "Missing pairing request state.")
	}
	var res proto.FinishPairingResponse
	if err := c.call(ctx, "POST", st.Server, "/v1/pairings/"+st.ID+"/finish", "", proto.FinishPairingRequest{
		Code: st.Code,
	}, &res); err != nil {
		return nil, accountRefusal(err)
	}
	vaultKey, err := cryptokit.Unbox(st.Priv, res.SealedPayload, proto.PairingBoxContext(st.ID))
	if err != nil || len(vaultKey) != cryptokit.KeySize {
		return nil, fail("vault_corrupt", "Could not unlock the vault key from the pairing response.")
	}
	remoteVault, err := openVault(vaultKey, res.AccountID, res.Vault)
	if err != nil {
		return nil, err
	}
	return c.completeSignIn(ctx, st.Server, res.AccountID, res.Username, res.DeviceID, res.DeviceToken, st.DeviceName, st.DeviceKind, vaultKey, res.VaultVer, res.DevicesRev, remoteVault)
}

// PairWithURI performs RequestPairing and polls FinishPairing until approved,
// expired, or ctx is cancelled.
func (c *Client) PairWithURI(ctx context.Context, uri string, opts PairOptions) (*SignInResult, error) {
	st, err := c.RequestPairing(ctx, uri, opts)
	if err != nil {
		return nil, err
	}
	poll := opts.PollInterval
	if poll <= 0 {
		poll = defaultPairingPollInterval
	}
	for {
		res, err := c.FinishPairing(ctx, st)
		if err == nil {
			return res, nil
		}
		var ce *Error
		if !errors.As(err, &ce) || ce.Code != proto.ErrForbidden {
			return nil, err
		}
		select {
		case <-ctx.Done():
			return nil, fail("timeout", "Timed out waiting for pairing approval.")
		case <-time.After(poll):
		}
	}
}

// --- Devices, sign-out, remove device, password change ---

// Devices lists active devices on the account, unsealing device names with vault_key.
func (c *Client) Devices(ctx context.Context) (*DevicesView, error) {
	acc, err := c.requireAccount()
	if err != nil {
		return nil, err
	}
	var res proto.DevicesResponse
	if err := c.call(ctx, "GET", acc.HomeServer, "/v1/devices", acc.DeviceToken, nil, &res); err != nil {
		return nil, accountRefusal(err)
	}
	out := &DevicesView{
		Devices:    make([]DeviceView, 0, len(res.Devices)),
		DevicesRev: res.DevicesRev,
	}
	for _, d := range res.Devices {
		name := openDeviceName(acc.VaultKey, d.Name)
		if name == "" && acc.DeviceNames != nil {
			name = acc.DeviceNames[d.ID]
		}
		out.Devices = append(out.Devices, DeviceView{
			ID:         d.ID,
			Name:       name,
			Kind:       d.Kind,
			CreatedAt:  d.CreatedAt,
			LastSeenAt: d.LastSeenAt,
			Current:    d.Current,
		})
	}
	_ = c.updateAccount(func(a *AccountState) error {
		if res.DevicesRev > a.DevicesRev {
			a.DevicesRev = res.DevicesRev
		}
		return nil
	})
	return out, nil
}

// SignOut performs a passwordless, offline-safe sign-out of this device.
// It tries best-effort remote revocation and immediately wipes all local chats,
// messages, files, outbox, markers, links, agents, and account secrets.
// If offline, only the minimal remote revocation token is retained for retry.
func (c *Client) SignOut(ctx context.Context) (*SignOutResult, error) {
	acc, err := c.requireAccount()
	if err != nil {
		return nil, err
	}
	rerr := c.callRaw(ctx, "", "DELETE", acc.HomeServer, "/v1/devices/current", acc.DeviceToken, nil, nil, false)
	var pending *PendingRevocation
	res := &SignOutResult{SignedOut: true}
	if rerr == errOffline {
		pending = &PendingRevocation{Server: acc.HomeServer, Token: acc.DeviceToken}
		res.PendingRevocation = true
	} else {
		res.RemoteRevoked = true
	}
	if err := c.wipeLocal(pending); err != nil {
		return nil, err
	}
	return res, nil
}

// RemoveDevice removes another device after verifying the current password
// (optionally changing the password in the same transaction) and rotates
// per-seat credentials on all third-party servers.
func (c *Client) RemoveDevice(ctx context.Context, opts RemoveDeviceOptions) (*RemoveDeviceResult, error) {
	acc, err := c.requireAccount()
	if err != nil {
		return nil, err
	}
	targetID := strings.TrimSpace(opts.DeviceID)
	if targetID == "" {
		return nil, fail("bad_request", "Specify which device to remove.")
	}
	if targetID == acc.DeviceID {
		return nil, fail("use_sign_out", "That is this device. Use `sign-out` instead.")
	}
	if opts.Password == "" {
		return nil, fail("bad_password", "Enter your password to remove another device.")
	}
	var params proto.LoginParamsResponse
	if err := c.call(ctx, "GET", acc.HomeServer, "/v1/accounts/login-params?username="+acc.Username, "", nil, &params); err != nil {
		return nil, accountRefusal(err)
	}
	kdf, err := cryptokit.ParseKDFParams(params.KDF)
	if err != nil {
		return nil, fail("bad_server", "The server returned invalid password parameters.")
	}
	proof, _, err := cryptokit.StretchPassword(opts.Password, params.Salt, kdf)
	if err != nil {
		return nil, err
	}
	req := proto.RemoveDeviceRequest{Proof: hex.EncodeToString(proof)}
	if opts.NewPassword != "" {
		newKDF := cryptokit.DefaultKDF
		if opts.KDF != nil {
			newKDF = *opts.KDF
		}
		newSalt := cryptokit.Random(cryptokit.PasswordSaltSize)
		newProof, newWrapKey, err := cryptokit.StretchPassword(opts.NewPassword, newSalt, newKDF)
		if err != nil {
			return nil, err
		}
		wrapped, err := wrapVaultKey(newWrapKey, acc.VaultKey)
		if err != nil {
			return nil, err
		}
		req.NewPassword = &proto.PasswordUpdate{
			Salt:            newSalt,
			KDF:             newKDF.Encode(),
			Proof:           hex.EncodeToString(newProof),
			WrappedVaultKey: wrapped,
		}
	}
	var delRes proto.RemoveDeviceResponse
	if err := c.call(ctx, "DELETE", acc.HomeServer, "/v1/devices/"+targetID, acc.DeviceToken, req, &delRes); err != nil {
		return nil, accountRefusal(err)
	}

	// Queue per-seat credential rotation for every active chat on a third-party server.
	now := c.now()
	var queued []VaultPendingRotation
	seen := map[string]bool{}
	if chats, err := c.Store.Chats(); err == nil {
		for _, ch := range chats {
			if ch.State == Active && ch.Server != acc.HomeServer && !seen[ch.ID] {
				seen[ch.ID] = true
				since := now
				if meta, ok := acc.ChatMeta[ch.ID]; ok && meta.CredUpdatedAt >= since {
					since = meta.CredUpdatedAt + 1
				}
				queued = append(queued, VaultPendingRotation{Chat: ch.ID, Server: ch.Server, Since: since})
			}
		}
	}
	// Also include any third-party chats present in the remote vault.
	var vres proto.VaultResponse
	if c.call(ctx, "GET", acc.HomeServer, "/v1/vault", acc.DeviceToken, nil, &vres) == nil && len(vres.Vault) > 0 {
		if rv, err := openVault(acc.VaultKey, acc.AccountID, vres.Vault); err == nil {
			for id, vc := range rv.Chats {
				if !endedState(vc.State) && vc.Server != acc.HomeServer && !seen[id] {
					seen[id] = true
					since := max(now, vc.CredUpdatedAt+1)
					queued = append(queued, VaultPendingRotation{Chat: id, Server: vc.Server, Since: since})
				}
			}
		}
	}

	_ = c.updateAccount(func(a *AccountState) error {
		if delRes.DevicesRev > a.DevicesRev {
			a.DevicesRev = delRes.DevicesRev
		}
		if a.DeviceNames != nil {
			delete(a.DeviceNames, targetID)
		}
		if len(queued) > 0 {
			existing := map[string]VaultPendingRotation{}
			for _, p := range a.PendingRotations {
				existing[p.Chat] = p
			}
			for _, p := range queued {
				if _, ok := existing[p.Chat]; !ok {
					existing[p.Chat] = p
				}
			}
			a.PendingRotations = make([]VaultPendingRotation, 0, len(existing))
			for _, p := range existing {
				a.PendingRotations = append(a.PendingRotations, p)
			}
			a.VaultDirty = true
		}
		return nil
	})

	rotated := 0
	if len(queued) > 0 {
		_, _ = c.pushVault(ctx)
		rotated = c.rotatePendingCredentials(ctx)
	}

	accAfter := c.loadAccount()
	pendingCount := 0
	devicesRev := delRes.DevicesRev
	if accAfter != nil {
		pendingCount = len(accAfter.PendingRotations)
		devicesRev = accAfter.DevicesRev
	}
	return &RemoveDeviceResult{
		Removed:          targetID,
		DevicesRev:       devicesRev,
		PasswordChanged:  opts.NewPassword != "",
		RotatedChats:     rotated,
		PendingRotations: pendingCount,
	}, nil
}

// rotatePendingCredentials attempts to rotate per-seat credentials for any
// third-party chats recorded in PendingRotations. Unreachable servers remain
// in PendingRotations and are retried automatically during Sync and Listen.
func (c *Client) rotatePendingCredentials(ctx context.Context) (rotated int) {
	acc := c.loadAccount()
	if acc == nil || len(acc.PendingRotations) == 0 {
		return 0
	}
	list := append([]VaultPendingRotation(nil), acc.PendingRotations...)
	var remaining []VaultPendingRotation
	changed := false
	now := c.now()

	for _, p := range list {
		ch, err := c.Store.Chat(p.Chat)
		if err != nil || endedState(ch.State) || ch.Server == acc.HomeServer {
			changed = true
			continue
		}
		newCred := cryptokit.Token()
		newHash := cryptokit.Hash(newCred)
		sig, err := proto.SignRotateCred(ch.SeatPrivate, ch.ID, ch.Seat, newHash)
		if err != nil {
			remaining = append(remaining, p)
			continue
		}
		err = c.call(ctx, "PUT", ch.Server, "/v1/chats/"+ch.ID+"/seat-credential", ch.Credential, proto.RotateCredentialRequest{
			CredentialHash: newHash,
			Sig:            sig,
		}, nil)
		switch {
		case err == nil:
			rotated++
			changed = true
			_ = c.Store.Update(func(tx *sql.Tx) error {
				_, e := tx.Exec(`UPDATE chats SET credential=?, changed=changed+1 WHERE id=?`, newCred, ch.ID)
				c.markVaultDirtyTx(tx, func(a *AccountState, ts int64) {
					m := a.ChatMeta[ch.ID]
					rotAt := max(ts, now, p.Since)
					m.CredUpdatedAt = rotAt
					m.UpdatedAt = max(m.UpdatedAt, rotAt)
					a.ChatMeta[ch.ID] = m
				})
				return e
			})
		case refusal(err) == proto.ErrNotFound || refusal(err) == proto.ErrLeft || refusal(err) == proto.ErrRemoved:
			// Pull vault first in case another device already rotated this seat.
			if _, perr := c.pullVault(ctx); perr == nil {
				if fresh, ferr := c.Store.Chat(p.Chat); ferr == nil && fresh.Credential != ch.Credential {
					changed = true
					continue
				}
			}
			changed = true
		default:
			remaining = append(remaining, p)
		}
	}

	if changed {
		_ = c.updateAccount(func(a *AccountState) error {
			a.PendingRotations = remaining
			a.VaultDirty = true
			return nil
		})
		_, _ = c.pushVault(ctx)
	}
	return rotated
}

// ChangePassword verifies the current password proof and re-wraps vault_key
// under the new password.
func (c *Client) ChangePassword(ctx context.Context, currentPassword, newPassword string, kdfOverride *cryptokit.KDFParams) error {
	acc, err := c.requireAccount()
	if err != nil {
		return err
	}
	if currentPassword == "" || newPassword == "" {
		return fail("bad_password", "Provide both the current and new passwords.")
	}
	var params proto.LoginParamsResponse
	if err := c.call(ctx, "GET", acc.HomeServer, "/v1/accounts/login-params?username="+acc.Username, "", nil, &params); err != nil {
		return accountRefusal(err)
	}
	oldKDF, err := cryptokit.ParseKDFParams(params.KDF)
	if err != nil {
		return fail("bad_server", "The server returned invalid password parameters.")
	}
	oldProof, _, err := cryptokit.StretchPassword(currentPassword, params.Salt, oldKDF)
	if err != nil {
		return err
	}
	newKDF := cryptokit.DefaultKDF
	if kdfOverride != nil {
		newKDF = *kdfOverride
	}
	newSalt := cryptokit.Random(cryptokit.PasswordSaltSize)
	newProof, newWrapKey, err := cryptokit.StretchPassword(newPassword, newSalt, newKDF)
	if err != nil {
		return err
	}
	wrapped, err := wrapVaultKey(newWrapKey, acc.VaultKey)
	if err != nil {
		return err
	}
	if err := c.call(ctx, "PUT", acc.HomeServer, "/v1/accounts/password", acc.DeviceToken, proto.ChangePasswordRequest{
		Proof:           hex.EncodeToString(oldProof),
		Salt:            newSalt,
		KDF:             newKDF.Encode(),
		NewProof:        hex.EncodeToString(newProof),
		WrappedVaultKey: wrapped,
	}, nil); err != nil {
		return accountRefusal(err)
	}
	return nil
}
