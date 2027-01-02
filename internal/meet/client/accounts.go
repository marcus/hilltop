package client

import (
	"cmp"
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
	VaultGen         int64                    `json:"vault_gen,omitempty"`
	VaultPushedGen   int64                    `json:"vault_pushed_gen,omitempty"`
	Name             string                   `json:"name,omitempty"`
	NameAt           int64                    `json:"name_at,omitempty"`
	Icon             string                   `json:"icon,omitempty"`
	IconAt           int64                    `json:"icon_at,omitempty"`
	Picture          string                   `json:"picture,omitempty"`
	PictureAt        int64                    `json:"picture_at,omitempty"`
	NotifDefaults    map[string]string        `json:"notif_defaults,omitempty"`
	ChatMeta         map[string]chatVaultMeta `json:"chat_meta,omitempty"`
	AgentMeta        map[string]int64         `json:"agent_meta,omitempty"`
	AgentTombstones  map[string]VaultAgent    `json:"agent_tombstones,omitempty"`
	LocalRemoved     map[string]int64         `json:"local_removed,omitempty"`
	DeviceNames      map[string]string        `json:"device_names,omitempty"`
	PendingRotations []VaultPendingRotation   `json:"pending_rotations,omitempty"`
	UnclaimedChats   map[string]bool          `json:"unclaimed_chats,omitempty"`
	TwoSeats         map[string]bool          `json:"two_seats,omitempty"` // chats with one seat here and another in the vault, until oneSeat is through

	// What the home server last said about invitations by username.
	InvitationsRev    int64 `json:"invitations_rev,omitempty"`
	OpenToInvitations bool  `json:"open_to_invitations,omitempty"`
	AskInvitations    bool  `json:"ask_invitations,omitempty"`
}

func (acc *AccountState) isDirty() bool {
	return acc != nil && acc.VaultGen > acc.VaultPushedGen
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
	// OpenToInvitations is whether others can invite this account by username,
	// and left out on a server that doesn't know invitations.
	// AskInvitations is true until its person has chosen, for an account made
	// before that could be done.
	OpenToInvitations *bool `json:"open_to_invitations,omitempty"`
	AskInvitations    bool  `json:"ask_invitations,omitempty"`
}

// CreateAccountOptions configures account creation on a home server.
type CreateAccountOptions struct {
	Username   string
	Password   string
	Server     string
	DeviceName string
	DeviceKind string
	ForAgent   bool                 // an agent makes it, so nobody can invite it by username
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
	v := AccountView{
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
		AskInvitations:   acc.AskInvitations,
	}
	if acc.InvitationsRev > 0 {
		v.OpenToInvitations = &acc.OpenToInvitations
	}
	return v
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
// "<device_id>.<secret>.<seat_id>" for signed-in claimed home-server chats,
// or the per-seat credential for single-device profiles, third-party servers,
// and home-server seats still waiting for a transient claim retry.
func (c *Client) chatBearer(ch *chatRow) string { return bearerFor(c.loadAccount(), ch) }

func bearerFor(acc *AccountState, ch *chatRow) string {
	if acc != nil && acc.HomeServer == ch.Server && !acc.UnclaimedChats[ch.first()] {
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

// markVaultDirtyTx bumps the monotonic VaultGen counter and updates per-entity
// metadata timestamps when signed in. It is a no-op for single-device profiles.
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
	acc.VaultGen++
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

func (c *Client) removePendingRevocation(server, token string) {
	_ = c.Store.Update(func(tx *sql.Tx) error {
		var raw string
		if tx.QueryRow(`SELECT value FROM config WHERE key=?`, pendingRevocationsConfig).Scan(&raw) != nil || raw == "" {
			return nil
		}
		var list []PendingRevocation
		_ = json.Unmarshal([]byte(raw), &list)
		var keep []PendingRevocation
		for _, r := range list {
			if r.Server == server && r.Token == token {
				continue
			}
			keep = append(keep, r)
		}
		if len(keep) == 0 {
			_, err := tx.Exec(`DELETE FROM config WHERE key=?`, pendingRevocationsConfig)
			return err
		}
		b, _ := json.Marshal(keep)
		_, err := tx.Exec(`INSERT INTO config VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value`, pendingRevocationsConfig, string(b))
		return err
	})
}

func (c *Client) flushPendingRevocations(ctx context.Context) {
	list := c.pendingRevocations()
	if len(list) == 0 {
		return
	}
	for _, r := range list {
		err := c.callRaw(ctx, "", "DELETE", r.Server, "/v1/devices/current", r.Token, nil, nil, false)
		if err != errOffline {
			c.removePendingRevocation(r.Server, r.Token)
		}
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
		if err := rememberDevice(tx); err != nil {
			return err
		}
		for _, t := range []string{"entries", "members", "markers", "thread_markers", "replying", "agents", "links", "outbox", "uploads", "previews", "pictures", "group_icons", "group_art", "around", "chats"} {
			if _, err := tx.Exec(`DELETE FROM ` + t); err != nil {
				return err
			}
		}
		for _, q := range []string{
			// The phone's push address stays, for whoever starts or signs in next.
			`DELETE FROM config WHERE key IN ('account','name','icon','picture','` + contactConfig + `','` + invitationsConfig + `','` + pushDeviceTagConfig + `','` + pushDeviceConfig + `','` + readGenConfig + `','` + readSentConfig + `')`,
			`DELETE FROM config WHERE key LIKE 'join:%'`,
			`DELETE FROM config WHERE key LIKE 'pairing:%'`,
			`DELETE FROM config WHERE key LIKE '` + deletesConfig + `%'`,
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
	_ = os.RemoveAll(c.pictureFolder())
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
		case proto.ErrEmailUnavailable:
			return fail(pe.Code, "This server does not have email recovery enabled.")
		case proto.ErrEmailTaken:
			return fail(pe.Code, "That email address is already used by another account.")
		case proto.ErrInvalidCode:
			return fail(pe.Code, "That code is wrong or has expired.")
		case proto.ErrEmailFailed:
			return fail(pe.Code, "The server could not send the email right now. Try again in a moment.")
		}
	}
	return err
}

// pairingRefusal also knows that the server forgets a pairing code soon after it expires.
func pairingRefusal(err error) error {
	if refusal(err) == proto.ErrNotFound {
		err = &proto.Error{Code: proto.ErrPairingExpired}
	}
	return accountRefusal(err)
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
	if acc.isDirty() {
		return c.pushVault(ctx)
	}
	return c.pullVault(ctx)
}

func (c *Client) pullVault(ctx context.Context) (chatsChanged bool, err error) {
	acc := c.loadAccount()
	if acc == nil {
		return false, nil
	}
	startAccID, startDevID := acc.AccountID, acc.DeviceID
	var res proto.VaultResponse
	if err := c.call(ctx, "GET", acc.HomeServer, "/v1/vault", acc.DeviceToken, nil, &res); err != nil {
		return false, err
	}
	if len(res.Vault) == 0 && res.VaultVer == 0 {
		return c.pushVault(ctx)
	}
	if res.VaultVer == acc.VaultVer && !acc.isDirty() {
		return false, nil
	}
	remote, err := openVault(acc.VaultKey, acc.AccountID, res.Vault)
	if err != nil {
		return false, err
	}
	// Reload latest local account state before snapshotting.
	cur := c.loadAccount()
	if cur == nil || cur.AccountID != startAccID || cur.DeviceID != startDevID {
		return false, nil
	}
	local, err := c.snapshotVault(cur)
	if err != nil {
		return false, err
	}
	merged := mergeVaults(remote, local)
	changed, err := c.applyVault(merged, res.VaultVer, startAccID, startDevID)
	if err != nil {
		return false, err
	}
	if after := c.loadAccount(); after != nil && after.AccountID == startAccID && after.DeviceID == startDevID && after.isDirty() {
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
		startAccID, startDevID, startGen := acc.AccountID, acc.DeviceID, acc.VaultGen
		var res proto.VaultResponse
		if err := c.call(ctx, "GET", acc.HomeServer, "/v1/vault", acc.DeviceToken, nil, &res); err != nil {
			return chatsChanged, err
		}
		var remote *Vault
		if len(res.Vault) > 0 {
			remote, err = openVault(acc.VaultKey, acc.AccountID, res.Vault)
			if err != nil {
				return chatsChanged, err
			}
		} else {
			remote = newVault()
		}
		cur := c.loadAccount()
		if cur == nil || cur.AccountID != startAccID || cur.DeviceID != startDevID {
			return chatsChanged, nil
		}
		local, err := c.snapshotVault(cur)
		if err != nil {
			return chatsChanged, err
		}
		merged := mergeVaults(remote, local)
		changed, err := c.applyVault(merged, res.VaultVer, startAccID, startDevID)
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
			if a.AccountID != startAccID || a.DeviceID != startDevID {
				return nil
			}
			if putRes.VaultVer > a.VaultVer {
				a.VaultVer = putRes.VaultVer
			}
			// Only mark pushed up to the generation we snapshotted; concurrent
			// local mutations keep VaultGen > VaultPushedGen.
			if startGen > a.VaultPushedGen {
				a.VaultPushedGen = startGen
			}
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

	var contact []byte // opens it to invitations, which are for people
	if !opts.ForAgent && !c.onlyAgents() {
		if contact, err = cryptokit.Public(proto.ContactKey(vaultKey)); err != nil {
			return nil, err
		}
	}

	var auth proto.AccountAuthResponse
	err = c.call(ctx, "POST", homeServer, "/v1/accounts", "", proto.CreateAccountRequest{
		Contact:         contact,
		Username:        username,
		Salt:            salt,
		KDF:             kdf.Encode(),
		Proof:           hex.EncodeToString(proof),
		WrappedVaultKey: wrapped,
		DeviceName:      sealedName,
		DeviceKind:      deviceKind,
	}, &auth)
	if refusal(err) == proto.ErrForbidden {
		// A closed server makes accounts only on its own machine.
		return nil, fail(proto.ErrForbidden, "Accounts on this server are created by whoever runs it.")
	}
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
		VaultGen:    1,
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
	if acc.Picture = c.Store.Config("picture"); acc.Picture != "" {
		acc.PictureAt = now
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

	// Claim all existing local active chats on homeServer. Transient failures
	// are recorded in UnclaimedChats so chatBearer keeps using per-seat
	// credentials until Sync retries the claim.
	chats, _ := c.Store.Chats()
	for _, ch := range chats {
		if ch.State != Active || ch.Server != homeServer || ch.Group != "" {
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
		if cerr := c.claimSeat(ctx, ch, acc); cerr != nil && isTransientClaimErr(cerr) {
			c.markUnclaimed(ch.ID, true)
		}
	}

	if _, err := c.pushVault(ctx); err != nil && err != errOffline {
		return nil, accountRefusal(err)
	}
	c.reconcilePush(ctx, "", nil)
	c.fetchInvitations(ctx) // a listener asks again if this gets no answer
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

type seatProbe struct {
	reached bool
	alive   bool
	joined  int64
}

func (c *Client) probeSeat(ctx context.Context, server, chatID, seatID, bearer string) seatProbe {
	var st proto.StateResponse
	err := c.call(ctx, "GET", server, "/v1/chats/"+chatID+"/state", bearer, nil, &st)
	if err == errOffline || refusal(err) == proto.ErrLimited {
		return seatProbe{}
	}
	if err != nil {
		// Explicit refusal (left, removed, not_found) means the seat is not active.
		return seatProbe{reached: true, alive: false}
	}
	for _, s := range st.Seats {
		if s.ID == seatID {
			return seatProbe{reached: true, alive: s.State == "in", joined: s.Joined}
		}
	}
	return seatProbe{reached: true, alive: false}
}

func (c *Client) completeSignIn(ctx context.Context, homeServer, accountID, username, deviceID, deviceToken, deviceName, deviceKind string, vaultKey []byte, vaultVer, devicesRev int64, remoteVault *Vault) (*SignInResult, error) {
	remoteVault = normalizeVault(remoteVault)
	if err := c.stillHere(remoteVault, deviceID, deviceName); err != nil {
		return nil, err
	}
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
		VaultGen:    1,
		Name:        prof.Name,
		Icon:        prof.Icon,
		ChatMeta:    map[string]chatVaultMeta{},
		AgentMeta:   map[string]int64{},
		DeviceNames: map[string]string{},

		UnclaimedChats: map[string]bool{},
		TwoSeats:       map[string]bool{},
	}
	if prof.Name != "" && remoteVault.Name == "" {
		acc.NameAt = now
	}
	if prof.Icon != "" && remoteVault.Icon == "" {
		acc.IconAt = now
	}
	if own := c.Store.Config("picture"); own != "" && remoteVault.PictureAt == 0 {
		acc.Picture, acc.PictureAt = own, now
	}
	maps.Copy(acc.DeviceNames, remoteVault.Devices)
	if deviceName != "" {
		acc.DeviceNames[deviceID] = deviceName
	}

	localChats, err := c.Store.Chats()
	if err != nil {
		return nil, err
	}

	localByID := map[string]*chatRow{}
	for _, ch := range localChats {
		localByID[ch.ID] = ch
	}
	res := &SignInResult{}
	for id, vc := range remoteVault.Chats {
		lc, exists := localByID[id]
		if !exists {
			if remAt := remoteVault.Removed[id]; remAt > 0 && remAt >= vc.Created {
				continue
			}
			res.AddedChats++
		} else if twoSeats(lc, vc) {
			acc.TwoSeats[id] = true
			if lc.Server == homeServer {
				acc.UnclaimedChats[id] = true
			}
		}
	}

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

	for _, lc := range localChats {
		// A chat's old key is refused once its seat belongs to an account, so it
		// may only have looked ended from here. Ask again as the account.
		if rc, ok := remoteVault.Chats[lc.ID]; ok && lc.State == Gone && rc.Seat == lc.Seat && (rc.State == Gone || !inactiveForMerge(rc.State)) {
			if err := c.Store.Update(func(tx *sql.Tx) error {
				_, err := tx.Exec(`UPDATE chats SET state=?, changed=changed+1 WHERE id=?`, Active, lc.ID)
				return err
			}); err != nil {
				return nil, err
			}
			continue
		}
		// Only Active local seats participate in claiming or duplicate merging.
		// Leaving seats must never beat an active remote seat.
		if lc.State != Active || lc.Group != "" { // the seat in a group's first chat is that in the others
			continue
		}
		rc, inRemote := remoteVault.Chats[lc.ID]
		if !inRemote || inactiveForMerge(rc.State) {
			if lc.Server == homeServer {
				var pendingCreate int
				_ = c.Store.View(func(tx *sql.Tx) error {
					return tx.QueryRow(`SELECT COUNT(*) FROM outbox WHERE chat=? AND op=?`, lc.ID, opCreate).Scan(&pendingCreate)
				})
				if pendingCreate > 0 {
					c.Sync(ctx, lc.ID)
				} else if cerr := c.claimSeat(ctx, lc, acc); cerr == nil {
					res.ClaimedChats++
				} else if isTransientClaimErr(cerr) {
					c.markUnclaimed(lc.ID, true)
				}
			} else {
				res.ClaimedChats++
			}
			continue
		}
		if acc.TwoSeats[lc.ID] && c.oneSeat(ctx, acc, lc, remoteVault) {
			res.MergedChats++
		}
	}

	curAcc := c.loadAccount()
	if curAcc == nil {
		return nil, fail(proto.ErrDeviceRemoved, "This device was removed from the account.")
	}
	localSnap, err := c.snapshotVault(curAcc)
	if err != nil {
		return nil, err
	}
	merged := mergeVaults(remoteVault, localSnap)
	if _, err := c.applyVault(merged, vaultVer, accountID, deviceID); err != nil {
		return nil, err
	}
	_, _ = c.pushVault(ctx)

	c.Sync(ctx, "")
	c.fetchInvitations(ctx)
	res.Account = c.Account()
	return res, nil
}

// twoSeats says whether the person has one seat in a chat here and another in
// the vault. A seat that is leaving never beats one that stays.
func twoSeats(lc *chatRow, rc VaultChat) bool {
	return lc.State == Active && lc.Group == "" && rc.ID != "" && !inactiveForMerge(rc.State) && rc.Seat != lc.Seat
}

// mergeSeats goes on where signing in was cut off.
func (c *Client) mergeSeats(ctx context.Context) {
	acc := c.loadAccount()
	if acc == nil || len(acc.TwoSeats) == 0 {
		return
	}
	var res proto.VaultResponse
	if c.call(ctx, "GET", acc.HomeServer, "/v1/vault", acc.DeviceToken, nil, &res) != nil {
		return
	}
	vault, err := openVault(acc.VaultKey, acc.AccountID, res.Vault)
	if err != nil {
		return
	}
	for id := range acc.TwoSeats {
		if lc, err := c.Store.Chat(id); err == nil && twoSeats(lc, vault.Chats[id]) {
			c.oneSeat(ctx, acc, lc, vault)
		} else {
			c.markVaultDirty(func(a *AccountState, _ int64) { delete(a.TwoSeats, id) })
		}
	}
}

// oneSeat gives up one of the two seats someone has in a chat, the one here or
// the one in the vault. While both still work, the other gets everything that
// seat has, and only once the server has ended it does anything change here or
// in the vault. Cut off before that, the person is in the chat twice, each
// device keeps the seat it had, and the next sync does it over.
func (c *Client) oneSeat(ctx context.Context, acc *AccountState, lc *chatRow, vault *Vault) bool {
	rc := vault.Chats[lc.ID]
	theirs := &chatRow{ID: rc.ID, Server: rc.Server, Key: rc.Key, KeyNumber: rc.KeyNumber, Seat: rc.Seat, SeatPrivate: rc.SeatPrivate, Credential: rc.Credential, Epoch: c.epoch(rc.Server)}
	if rc.Server == acc.HomeServer {
		theirs.Credential = bearerFor(&AccountState{HomeServer: acc.HomeServer, DeviceToken: acc.DeviceToken}, theirs)
	}
	// The chat's server knows which seats are still in it, and who came first.
	here := c.probeSeat(ctx, lc.Server, lc.ID, lc.Seat, c.chatBearer(lc))
	there := c.probeSeat(ctx, rc.Server, rc.ID, rc.Seat, theirs.Credential)
	if !here.reached || !there.reached {
		return false
	}
	merged := func(a *AccountState, _ int64) { delete(a.TwoSeats, lc.ID) }
	if !here.alive && !there.alive {
		c.markVaultDirty(merged)
		return true
	}

	var keepHere bool
	switch {
	case here.alive != there.alive:
		keepHere = here.alive
	case (lc.Person == "") != c.onlyAgentsAt(lc.ID, rc.Seat):
		// Whoever joined first, the seat the person sits at is the one to
		// keep. Agents move to it.
		keepHere = lc.Person != ""
	case here.joined != there.joined:
		keepHere = here.joined < there.joined
	default:
		keepHere = lc.Created < rc.Created || (lc.Created == rc.Created && lc.Seat < rc.Seat)
	}

	if keepHere {
		if lc.Server == acc.HomeServer {
			if err := c.claimSeat(ctx, lc, acc); isTransientClaimErr(err) {
				return false
			}
		}
		// Syncing brings the chats that come with the places.
		if there.alive && (!c.handOver(ctx, theirs, lc) || c.syncChat(ctx, lc.ID, -1) != nil) {
			return false
		}
		// Agents move before the seat they sat at ends.
		moved := map[string]bool{}
		for _, va := range vault.Agents {
			ch, err := c.Store.Chat(va.Chat)
			if err != nil || ch.first() != lc.ID || ch.State != Active || va.RemovedAt != 0 {
				continue
			}
			_ = c.Store.Update(func(tx *sql.Tx) error {
				ins, _ := tx.Exec(`INSERT OR IGNORE INTO agents(chat, name, icon, mode, wake_cursor, join_wake, device_id, device_name) VALUES(?,?,?,?,?,0,?,?)`,
					ch.ID, va.Name, va.Icon, va.Mode, ch.Cursor, va.DeviceID, va.DeviceName)
				if n, _ := ins.RowsAffected(); n > 0 {
					moved[ch.ID] = true
					c.markVaultDirtyTx(tx, func(a *AccountState, ts int64) {
						key := vaultAgentKey(ch.ID, va.Name)
						delete(a.AgentTombstones, key)
						a.AgentMeta[key] = ts
					})
					saveOwnCard(tx, ch)
					enqueueCardSeat(tx, ch.ID)
					c.post(tx, ch, Body{Kind: "agent", Name: va.Name, Action: "brought"})
				}
				return nil
			})
		}
		for id := range moved {
			_ = c.syncChat(ctx, id, -1)
		}
		if there.alive && !c.endSeatDirect(ctx, acc, rc.Server, rc.ID, rc.Seat, rc.SeatPrivate, rc.Credential, lc.Seat) {
			return false
		}
		return c.Store.Update(func(tx *sql.Tx) error {
			// Every device keeps the seat with the earlier date, whatever the
			// clocks said.
			_, err := tx.Exec(`UPDATE chats SET created=min(created, ?) WHERE id=?`, rc.Created-1, lc.ID)
			c.markVaultDirtyTx(tx, merged)
			return err
		}) == nil
	}

	// What waits to be sent from the seat here goes first.
	if here.alive && (c.syncChat(ctx, lc.ID, -1) != nil || c.flushBeside(ctx, lc) != nil || !c.handOver(ctx, lc, theirs)) {
		return false
	}
	type agentMove struct{ chat, name, icon, mode, deviceID, deviceName string }
	var agents, agentsBeside []agentMove
	_ = c.Store.View(func(tx *sql.Tx) error {
		rows, err := tx.Query(`SELECT chat, name, icon, mode, device_id, device_name FROM agents WHERE name<>'' AND chat IN (SELECT id FROM chats WHERE id=?1 OR (grp=?1 AND state=?2))`, lc.ID, Active)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var a agentMove
			rows.Scan(&a.chat, &a.name, &a.icon, &a.mode, &a.deviceID, &a.deviceName)
			if a.chat == lc.ID {
				agents = append(agents, a)
			} else {
				agentsBeside = append(agentsBeside, a)
			}
		}
		return rows.Err()
	})
	if here.alive && !c.endSeatDirect(ctx, acc, lc.Server, lc.ID, lc.Seat, lc.SeatPrivate, lc.Credential, rc.Seat) {
		return false
	}
	var folders []string
	if err := c.Store.Update(func(tx *sql.Tx) error {
		if err := tx.QueryRow(`SELECT 1 FROM chats WHERE id=? AND seat=?`, lc.ID, lc.Seat).Scan(new(int)); err != nil {
			return err // a listener, which syncs at the same time, was here first
		}
		for _, t := range []string{"entries", "members", "markers", "thread_markers", "links", "outbox", "uploads", "pictures", "group_icons", "group_art", "agents"} {
			tx.Exec(`DELETE FROM `+t+` WHERE chat=?`, lc.ID)
		}
		tx.Exec(unplaceReplying, lc.ID)
		folders, _ = c.dropBeside(tx, lc.ID)
		tx.Exec(`UPDATE chats SET server=?, key=?, key_number=?, seat=?, seat_private=?, credential=?, title=?, cursor=0, from_pos=0, rev=-1, epoch='', eldest='', state=?, created=?, seat_ver=-1, group_rev=0, card_dirty=0, changed=changed+1 WHERE id=?`,
			rc.Server, rc.Key, max(rc.KeyNumber, 1), rc.Seat, rc.SeatPrivate, cmp.Or(rc.Credential, cryptokit.Token()), rc.Title, Active, rc.Created, lc.ID)
		c.markVaultDirtyTx(tx, func(a *AccountState, ts int64) {
			merged(a, ts)
			delete(a.UnclaimedChats, lc.ID)
		})
		// Only agents may have sat at the seat given up here. The person
		// sits at this one. The card goes out before the vault is applied.
		sitDownTx(tx, lc.ID, cmp.Or(vault.Name, acc.Name), cmp.Or(vault.Icon, acc.Icon))
		if ch, err := scanChat(tx.QueryRow(`SELECT `+chatCols+` FROM chats WHERE id=?`, lc.ID)); err == nil {
			for _, a := range agents {
				ins, _ := tx.Exec(`INSERT OR IGNORE INTO agents(chat, name, icon, mode, wake_cursor, join_wake, device_id, device_name) VALUES(?,?,?,?,0,0,?,?)`,
					lc.ID, a.name, a.icon, a.mode, a.deviceID, a.deviceName)
				if n, _ := ins.RowsAffected(); n > 0 {
					c.markVaultDirtyTx(tx, func(st *AccountState, ts int64) {
						key := vaultAgentKey(lc.ID, a.name)
						delete(st.AgentTombstones, key)
						st.AgentMeta[key] = ts
					})
					c.post(tx, ch, Body{Kind: "agent", Name: a.name, Action: "brought"})
				}
			}
			saveOwnCard(tx, ch)
			if len(agents) > 0 {
				enqueueCardSeat(tx, ch.ID)
			}
		}
		return nil
	}); err != nil {
		return err == sql.ErrNoRows
	}
	_ = os.RemoveAll(c.fileFolder(lc.ID))
	forgetFiles(folders)
	_ = c.syncChat(ctx, lc.ID, -1)
	for _, a := range agentsBeside {
		if ch, err := c.Store.Chat(a.chat); err == nil && ch.State == Active {
			_, _ = c.bring(ctx, ch, a.name, a.icon, "")
		}
	}
	return true
}

func isTransientClaimErr(err error) bool {
	return err == errOffline || refusal(err) == proto.ErrLimited
}

func (c *Client) markUnclaimed(chatID string, unclaimed bool) {
	_ = c.updateAccount(func(a *AccountState) error {
		if unclaimed {
			if a.UnclaimedChats == nil {
				a.UnclaimedChats = map[string]bool{}
			}
			a.UnclaimedChats[chatID] = true
		} else if a.UnclaimedChats != nil {
			delete(a.UnclaimedChats, chatID)
		}
		return nil
	})
}

func (c *Client) claimUnclaimedChats(ctx context.Context) {
	acc := c.loadAccount()
	if acc == nil || len(acc.UnclaimedChats) == 0 {
		return
	}
	for id := range acc.UnclaimedChats {
		ch, err := c.Store.Chat(id)
		if err != nil || ch.State != Active || ch.Server != acc.HomeServer {
			c.markUnclaimed(id, false)
			continue
		}
		if cerr := c.claimSeat(ctx, ch, acc); cerr == nil || !isTransientClaimErr(cerr) {
			c.markUnclaimed(id, false)
		}
	}
}

func (c *Client) claimSeat(ctx context.Context, ch *chatRow, acc *AccountState) error {
	sig, err := proto.SignClaim(ch.SeatPrivate, ch.ID, ch.Seat, acc.AccountID)
	if err != nil {
		return err
	}
	err = c.call(ctx, "PUT", ch.Server, "/v1/chats/"+ch.ID+"/seats/"+ch.Seat+"/claim", acc.DeviceToken, proto.ClaimSeatRequest{Sig: sig}, nil)
	if err == nil {
		c.markUnclaimed(ch.ID, false)
		return nil
	}
	if !isTransientClaimErr(err) {
		c.refused(ctx, ch, err)
	}
	return err
}

// endSeatDirect gives up a seat whose person goes on in another one, and reports
// whether the server has heard of it.
func (c *Client) endSeatDirect(ctx context.Context, acc *AccountState, server, chatID, seatID string, seatPriv []byte, cred, goesOn string) bool {
	sig, err := proto.SignEnd(seatPriv, chatID, seatID, seatID)
	if err != nil {
		return true
	}
	end := func(bearer string) error {
		return c.call(ctx, "POST", server, "/v1/chats/"+chatID+"/seats/"+seatID+"/end", bearer, proto.EndRequest{Sig: sig, GoesOn: goesOn}, nil)
	}
	if acc != nil && acc.HomeServer == server {
		_, devID, sec, _ := proto.ParseBearer(acc.DeviceToken)
		if devID != "" && sec != "" {
			if err := end(proto.FormatSeatToken(devID, sec, seatID)); err == nil || isTransientClaimErr(err) {
				return err == nil
			}
		}
	}
	return cred == "" || !isTransientClaimErr(end(cred))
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

func (c *Client) resolvePairingID(idOrURI string) (id string, noteKey []byte, err error) {
	idOrURI = strings.TrimSpace(idOrURI)
	if _, secret, perr := proto.ParsePairing(idOrURI); perr == nil {
		pid, _, nk, derr := proto.PairingParts(secret)
		if derr == nil && proto.ValidID(pid, 16) {
			return pid, nk, nil
		}
		return "", nil, fail("bad_pairing", "Invalid pairing ID.")
	}
	if !proto.ValidID(idOrURI, 16) {
		return "", nil, fail("bad_pairing", "Invalid pairing ID.")
	}
	if saved := c.Store.Config(pairingConfigPrefix + idOrURI); saved != "" {
		if b, derr := base64.RawURLEncoding.DecodeString(saved); derr == nil && len(b) == cryptokit.KeySize {
			return idOrURI, b, nil
		}
	}
	return idOrURI, nil, nil
}

// PairingStatus returns the current status of a pairing session for the approving device.
func (c *Client) PairingStatus(ctx context.Context, idOrURI string) (*PairingStatusView, error) {
	acc, err := c.requireAccount()
	if err != nil {
		return nil, err
	}
	id, noteKey, err := c.resolvePairingID(idOrURI)
	if err != nil {
		return nil, err
	}
	var res proto.PairingStatusResponse
	if err := c.call(ctx, "GET", acc.HomeServer, "/v1/pairings/"+id, acc.DeviceToken, nil, &res); err != nil {
		return nil, pairingRefusal(err)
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
	id, noteKey, err := c.resolvePairingID(idOrURI)
	if err != nil {
		return nil, err
	}
	var st proto.PairingStatusResponse
	if err := c.call(ctx, "GET", acc.HomeServer, "/v1/pairings/"+id, acc.DeviceToken, nil, &st); err != nil {
		return nil, pairingRefusal(err)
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
		return nil, pairingRefusal(err)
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
		return nil, fail("bad_pairing", "That isn’t a Hilltop pairing code.")
	}
	id, code, noteKey, err := proto.PairingParts(secret)
	if err != nil {
		return nil, fail("bad_pairing", "That isn’t a Hilltop pairing code.")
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
		return nil, pairingRefusal(err)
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
		return nil, pairingRefusal(err)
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
	needVault := res.DevicesRev > acc.DevicesRev
	if !needVault {
		for _, d := range res.Devices {
			if openDeviceName(acc.VaultKey, d.Name) == "" && acc.DeviceNames[d.ID] == "" {
				needVault = true
				break
			}
		}
	}
	if needVault {
		_, _ = c.pullVault(ctx)
		if fresh := c.loadAccount(); fresh != nil {
			acc = fresh
		}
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
// It wipes all local chats, messages, files, outbox, markers, links, agents,
// and account secrets FIRST (recording only the minimal revocation token), then
// attempts best-effort remote revocation and clears the pending entry on answer.
func (c *Client) SignOut(ctx context.Context) (*SignOutResult, error) {
	acc, err := c.requireAccount()
	if err != nil {
		return nil, err
	}
	server, token := acc.HomeServer, acc.DeviceToken
	pending := &PendingRevocation{Server: server, Token: token}
	elsewhere := c.pushedElsewhere(acc)
	if err := c.wipeLocal(pending); err != nil {
		return nil, err
	}
	rerr := c.callRaw(ctx, "", "DELETE", server, "/v1/devices/current", token, nil, nil, false)
	res := &SignOutResult{SignedOut: true}
	if rerr == errOffline {
		res.PendingRevocation = true
	} else {
		c.removePendingRevocation(server, token)
		res.RemoteRevoked = true
	}
	c.stopPushes(ctx, elsewhere)
	return res, nil
}

func (c *Client) resolveDeviceID(ctx context.Context, acc *AccountState, raw string) (string, error) {
	raw = strings.TrimSpace(strings.ToLower(raw))
	if raw == "" {
		return "", fail("bad_request", "Specify which device to remove.")
	}
	// Never allow path confusion with DELETE /v1/devices/current.
	if raw == "current" {
		return "", fail("bad_device", "Invalid device ID.")
	}
	if proto.ValidID(raw, 16) {
		return raw, nil
	}
	if len(raw) < 4 {
		return "", fail("bad_device", "Invalid device ID.")
	}
	for _, r := range raw {
		if !(r >= '0' && r <= '9' || r >= 'a' && r <= 'f') {
			return "", fail("bad_device", "Invalid device ID.")
		}
	}
	devs, err := c.Devices(ctx)
	if err != nil {
		return "", err
	}
	var match string
	for _, d := range devs.Devices {
		if strings.HasPrefix(d.ID, raw) {
			if match != "" {
				return "", fail("ambiguous", "More than one device matches that prefix. Use the full device ID.")
			}
			match = d.ID
		}
	}
	if match == "" || !proto.ValidID(match, 16) {
		return "", fail("not_found", "No device matches that ID.")
	}
	return match, nil
}

// RemoveDevice removes another device after verifying the current password
// (optionally changing the password in the same transaction) and rotates
// per-seat credentials on all third-party servers.
func (c *Client) RemoveDevice(ctx context.Context, opts RemoveDeviceOptions) (*RemoveDeviceResult, error) {
	acc, err := c.requireAccount()
	if err != nil {
		return nil, err
	}
	targetID, err := c.resolveDeviceID(ctx, acc, opts.DeviceID)
	if err != nil {
		return nil, err
	}
	if targetID == acc.DeviceID {
		return nil, fail("use_sign_out", "That is this device. Use `sign-out` instead.")
	}
	if !proto.ValidID(targetID, 16) {
		return nil, fail("bad_device", "Invalid device ID.")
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

	now := c.now()
	var queued []VaultPendingRotation
	seen := map[string]bool{}
	if chats, err := c.Store.Chats(); err == nil {
		for _, ch := range chats {
			if ch.State == Active && ch.Group == "" && ch.Server != acc.HomeServer && !seen[ch.ID] {
				seen[ch.ID] = true
				since := now
				if meta, ok := acc.ChatMeta[ch.ID]; ok && meta.CredUpdatedAt >= since {
					since = meta.CredUpdatedAt + 1
				}
				queued = append(queued, VaultPendingRotation{Chat: ch.ID, Server: ch.Server, Since: since})
			}
		}
	}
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
				// Keep the latest Since so a newer device removal is never masked by an older entry.
				if cur, ok := existing[p.Chat]; !ok || p.Since > cur.Since {
					existing[p.Chat] = p
				}
			}
			a.PendingRotations = make([]VaultPendingRotation, 0, len(existing))
			for _, p := range existing {
				a.PendingRotations = append(a.PendingRotations, p)
			}
			a.VaultGen++
		}
		return nil
	})

	rotated := 0
	if len(queued) > 0 {
		_, _ = c.pushVault(ctx)
		rotated, _ = c.rotatePendingCredentials(ctx)
		c.reconcilePush(ctx, "", nil)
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
// third-party chats recorded in PendingRotations. Unreachable servers and
// chats not yet present locally remain queued for retry. Only the specific
// rotations (by chat and Since) that actually completed are removed.
func (c *Client) rotatePendingCredentials(ctx context.Context) (rotated int, retErr error) {
	acc := c.loadAccount()
	if acc == nil || len(acc.PendingRotations) == 0 {
		return 0, nil
	}
	list := append([]VaultPendingRotation(nil), acc.PendingRotations...)
	completed := map[string]int64{} // chat_id -> max Since cleared
	markDone := func(chat string, since int64) {
		if cur, ok := completed[chat]; !ok || since > cur {
			completed[chat] = since
		}
	}
	now := c.now()

	for _, p := range list {
		ch, err := c.Store.Chat(p.Chat)
		if err != nil {
			// Do not drop if the chat simply hasn't synced locally yet.
			continue
		}
		if endedState(ch.State) || ch.Server == acc.HomeServer {
			markDone(p.Chat, p.Since)
			continue
		}
		newCred := cryptokit.Token()
		newHash := cryptokit.Hash(newCred)
		sig, err := proto.SignRotateCred(ch.SeatPrivate, ch.ID, ch.Seat, newHash)
		if err != nil {
			continue
		}
		err = c.call(ctx, "PUT", ch.Server, "/v1/chats/"+ch.ID+"/seat-credential", ch.Credential, proto.RotateCredentialRequest{
			CredentialHash: newHash,
			Sig:            sig,
		}, nil)
		switch {
		case err == nil:
			rotated++
			markDone(p.Chat, p.Since)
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
		case refusal(err) == proto.ErrDeviceRemoved:
			return rotated, err
		case refusal(err) == proto.ErrNotFound || refusal(err) == proto.ErrLeft || refusal(err) == proto.ErrRemoved:
			// Pull vault first; if offline or home server unreachable, keep p queued.
			_, perr := c.pullVault(ctx)
			if perr != nil {
				if refusal(perr) == proto.ErrDeviceRemoved {
					return rotated, perr
				}
				continue
			}
			markDone(p.Chat, p.Since)
		default:
			// Offline, rate limited, or 5xx: keep queued.
		}
	}

	if len(completed) > 0 {
		_ = c.updateAccount(func(a *AccountState) error {
			var remaining []VaultPendingRotation
			for _, ep := range a.PendingRotations {
				if doneSince, ok := completed[ep.Chat]; ok && doneSince >= ep.Since {
					continue
				}
				remaining = append(remaining, ep)
			}
			a.PendingRotations = remaining
			return nil
		})
	}
	// Only a new key is news. A chat that turns out to have ended isn't, and
	// telling each other so would never stop.
	if rotated > 0 {
		if _, err := c.pushVault(ctx); refusal(err) == proto.ErrDeviceRemoved {
			return rotated, err
		}
	}
	return rotated, nil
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

// DeleteAccount verifies the current password, permanently deletes the account
// on the home server, and wipes all local chats, files, and account secrets
// only after the server confirms deletion.
func (c *Client) DeleteAccount(ctx context.Context, password string) error {
	acc, err := c.requireAccount()
	if err != nil {
		return err
	}
	if password == "" {
		return fail("bad_password", "Enter your password to delete your account.")
	}
	var params proto.LoginParamsResponse
	if err := c.call(ctx, "GET", acc.HomeServer, "/v1/accounts/login-params?username="+acc.Username, "", nil, &params); err != nil {
		return accountRefusal(err)
	}
	kdf, err := cryptokit.ParseKDFParams(params.KDF)
	if err != nil {
		return fail("bad_server", "The server returned invalid password parameters.")
	}
	proof, _, err := cryptokit.StretchPassword(password, params.Salt, kdf)
	if err != nil {
		return err
	}
	if err := c.call(ctx, "DELETE", acc.HomeServer, "/v1/accounts/current", acc.DeviceToken, proto.DeleteAccountRequest{
		Proof: hex.EncodeToString(proof),
	}, nil); err != nil {
		return accountRefusal(err)
	}
	elsewhere := c.pushedElsewhere(acc)
	if err := c.wipeLocal(nil); err != nil {
		return err
	}
	c.stopPushes(ctx, elsewhere)
	return nil
}
