package proto

import (
	"encoding/base64"
	"encoding/hex"
	"errors"
	"net/url"
	"strings"

	"github.com/marcus/hilltop/internal/cryptokit"
)

// Refusal codes for accounts, devices, vault and pairing.
const (
	ErrDeviceRemoved    = "device_removed"    // this device was signed out or removed
	ErrNoMatch          = "no_match"          // wrong username, password, or reset code/token
	ErrUsernameTaken    = "username_taken"    // username already belongs to an account
	ErrStale            = "stale"             // optimistic version check failed
	ErrPairingExpired   = "pairing_expired"   // QR pairing session expired
	ErrPairingUsed      = "pairing_used"      // QR pairing session already claimed or approved
	ErrDevicesFull      = "devices_full"      // account reached the active device ceiling
	ErrEmailUnavailable = "email_unavailable" // server has no email service configured
	ErrEmailTaken       = "email_taken"       // email already belongs to another account
	ErrInvalidCode      = "invalid_code"      // wrong or expired verification code
	ErrEmailFailed      = "email_failed"      // email service could not send the message
)

// AccountChange reports account-level changes on /v1/stream.
type AccountChange struct {
	VaultVer   int64 `json:"vault_ver,omitempty"`
	DevicesRev int64 `json:"devices_rev,omitempty"`
	// InvitationsRev is InvitationsResponse.Rev. A server from before has none.
	InvitationsRev int64  `json:"invitations_rev,omitempty"`
	Pairing        string `json:"pairing,omitempty"` // pairing ID that received a request
	Gone           string `json:"gone,omitempty"`    // device_removed or not_found
}

// PutSeatResponse returns the seat's new optimistic concurrency version.
type PutSeatResponse struct {
	Ver int64 `json:"ver"`
}

// CreateAccountRequest registers a new account and its first device.
type CreateAccountRequest struct {
	Username        string `json:"username"`
	Salt            []byte `json:"salt"`
	KDF             string `json:"kdf"`
	Proof           string `json:"proof"`
	WrappedVaultKey []byte `json:"wrapped_vault_key"`
	Vault           []byte `json:"vault,omitempty"`
	DeviceName      []byte `json:"device_name,omitempty"`
	DeviceKind      string `json:"device_kind,omitempty"`
	// Contact is the public contact key, which opens the account to invitations.
	Contact []byte `json:"contact,omitempty"`
}

// LoginParamsResponse gives the salt and Argon2id params needed to stretch a
// password. For unknown usernames, the server returns deterministic fake values.
type LoginParamsResponse struct {
	Salt []byte `json:"salt"`
	KDF  string `json:"kdf"`
}

// LoginRequest signs a new device into an existing account.
type LoginRequest struct {
	Username   string `json:"username"`
	Proof      string `json:"proof"`
	DeviceName []byte `json:"device_name,omitempty"`
	DeviceKind string `json:"device_kind,omitempty"`
}

// AccountAuthResponse is returned by account creation and login.
type AccountAuthResponse struct {
	AccountID       string `json:"account_id"`
	Username        string `json:"username"`
	DeviceID        string `json:"device_id"`
	DeviceToken     string `json:"device_token"`
	WrappedVaultKey []byte `json:"wrapped_vault_key"`
	Vault           []byte `json:"vault,omitempty"`
	VaultVer        int64  `json:"vault_ver"`
	DevicesRev      int64  `json:"devices_rev"`
}

// DeviceInfo describes one active device on an account.
type DeviceInfo struct {
	ID         string `json:"id"`
	Name       []byte `json:"name,omitempty"`
	Kind       string `json:"kind,omitempty"`
	CreatedAt  int64  `json:"created_at"`
	LastSeenAt int64  `json:"last_seen_at"`
	Current    bool   `json:"current,omitempty"`
}

// DevicesResponse lists all active devices on the caller's account.
type DevicesResponse struct {
	Devices    []DeviceInfo `json:"devices"`
	DevicesRev int64        `json:"devices_rev"`
}

// PasswordUpdate carries a new password verifier and re-wrapped vault key.
type PasswordUpdate struct {
	Salt            []byte `json:"salt"`
	KDF             string `json:"kdf"`
	Proof           string `json:"proof"`
	WrappedVaultKey []byte `json:"wrapped_vault_key"`
}

// RemoveDeviceRequest removes another device on the caller's account, and
// optionally changes the account password in the same transaction.
type RemoveDeviceRequest struct {
	Proof       string          `json:"proof"`
	NewPassword *PasswordUpdate `json:"new_password,omitempty"`
}

// RemoveDeviceResponse reports the updated device revision.
type RemoveDeviceResponse struct {
	DevicesRev int64 `json:"devices_rev"`
}

// ChangePasswordRequest changes the account's password verifier and re-wrapped
// vault key after checking the current password proof.
type ChangePasswordRequest struct {
	Proof           string `json:"proof"`
	Salt            []byte `json:"salt"`
	KDF             string `json:"kdf"`
	NewProof        string `json:"new_proof"`
	WrappedVaultKey []byte `json:"wrapped_vault_key"`
}

// DeleteAccountRequest permanently deletes the caller's account after verifying
// the current password proof.
type DeleteAccountRequest struct {
	Proof string `json:"proof"`
}

// VaultResponse returns the encrypted vault blob and its version.
type VaultResponse struct {
	Vault    []byte `json:"vault,omitempty"`
	VaultVer int64  `json:"vault_ver"`
}

// PutVaultRequest replaces the encrypted vault blob, optionally guarded by On.
type PutVaultRequest struct {
	Vault []byte `json:"vault"`
	On    *int64 `json:"on,omitempty"`
}

// PutVaultResponse returns the vault's new version.
type PutVaultResponse struct {
	VaultVer int64 `json:"vault_ver"`
}

// ClaimSeatRequest attaches an existing single-device seat to the caller's account.
type ClaimSeatRequest struct {
	Sig []byte `json:"sig"`
}

// RotateCredentialRequest rotates a seat's per-seat credential hash on a server.
type RotateCredentialRequest struct {
	CredentialHash string `json:"credential_hash"`
	Sig            []byte `json:"sig"`
}

// Pairing states.
const (
	PairingWaiting   = "waiting"
	PairingRequested = "requested"
	PairingApproved  = "approved"
)

// CreatePairingRequest registers a short-lived QR pairing session.
type CreatePairingRequest struct {
	ID       string `json:"id"`
	CodeHash string `json:"code_hash"`
}

// CreatePairingResponse returns the created pairing ID and expiry timestamp.
type CreatePairingResponse struct {
	ID        string `json:"id"`
	ExpiresAt int64  `json:"expires_at"`
}

// PairingRequestBody is sent by the new device after scanning the QR code.
type PairingRequestBody struct {
	Code string `json:"code"`
	Pub  []byte `json:"pub"`
	Kind string `json:"kind,omitempty"`
	Note []byte `json:"note,omitempty"`
}

// PairingStatusResponse is polled by the existing signed-in device.
type PairingStatusResponse struct {
	ID        string `json:"id"`
	State     string `json:"state"`
	ExpiresAt int64  `json:"expires_at"`
	Pub       []byte `json:"pub,omitempty"`
	Kind      string `json:"kind,omitempty"`
	Note      []byte `json:"note,omitempty"`
	DeviceID  string `json:"device_id,omitempty"`
}

// ApprovePairingRequest stores the vault payload sealed to the new device's
// ephemeral X25519 public key and creates the new device record.
type ApprovePairingRequest struct {
	SealedPayload []byte `json:"sealed_payload"`
	DeviceName    []byte `json:"device_name,omitempty"`
	DeviceKind    string `json:"device_kind,omitempty"`
}

// ApprovePairingResponse returns the newly created device ID.
type ApprovePairingResponse struct {
	DeviceID   string `json:"device_id"`
	DevicesRev int64  `json:"devices_rev"`
}

// FinishPairingRequest collects the approved device credentials and deletes the
// pairing session.
type FinishPairingRequest struct {
	Code string `json:"code"`
}

// FinishPairingResponse is returned once when pairing completes.
type FinishPairingResponse struct {
	AccountID     string `json:"account_id"`
	Username      string `json:"username"`
	DeviceID      string `json:"device_id"`
	DeviceToken   string `json:"device_token"`
	SealedPayload []byte `json:"sealed_payload"`
	Vault         []byte `json:"vault,omitempty"`
	VaultVer      int64  `json:"vault_ver"`
	DevicesRev    int64  `json:"devices_rev"`
}

// EmailStatusResponse reports the account's verified recovery email (if set)
// and whether this server has email sending configured.
type EmailStatusResponse struct {
	Email   string `json:"email,omitempty"`
	Enabled bool   `json:"enabled"`
}

// EmailStartRequest starts verifying a recovery email for the signed-in account.
type EmailStartRequest struct {
	Email string `json:"email"`
}

// EmailConfirmRequest confirms a 6-digit email code and stores a recovery copy
// of the account's 32-byte vault key on the server.
type EmailConfirmRequest struct {
	Email    string `json:"email"`
	Code     string `json:"code"`
	VaultKey []byte `json:"vault_key"`
}

// EmailConfirmResponse returns the normalized verified email address.
type EmailConfirmResponse struct {
	Email string `json:"email"`
}

// ResetStartRequest requests a 6-digit password reset code for a username or
// verified recovery email.
type ResetStartRequest struct {
	Identifier string `json:"identifier"`
}

// ResetVerifyRequest exchanges a 6-digit reset code for a short-lived one-time
// reset token and the account's recovery vault key.
type ResetVerifyRequest struct {
	Identifier string `json:"identifier"`
	Code       string `json:"code"`
}

// ResetVerifyResponse carries the one-time reset token and recovery vault key.
type ResetVerifyResponse struct {
	AccountID  string `json:"account_id"`
	Username   string `json:"username"`
	ResetToken string `json:"reset_token"`
	VaultKey   []byte `json:"vault_key"`
}

// ResetFinishRequest consumes a reset token, installs a new password verifier
// and wrapped vault key, and registers a new device on the account.
type ResetFinishRequest struct {
	ResetToken      string `json:"reset_token"`
	Salt            []byte `json:"salt"`
	KDF             string `json:"kdf"`
	NewProof        string `json:"new_proof"`
	WrappedVaultKey []byte `json:"wrapped_vault_key"`
	DeviceName      []byte `json:"device_name,omitempty"`
	DeviceKind      string `json:"device_kind,omitempty"`
}

// NormalizeEmail trims surrounding whitespace and lowercases an email address.
func NormalizeEmail(e string) string {
	return strings.ToLower(strings.TrimSpace(e))
}

// ValidEmail reports whether e is a plausible normalized email address without
// whitespace, control characters, or angle brackets.
func ValidEmail(e string) bool {
	if len(e) < 3 || len(e) > 254 {
		return false
	}
	for i := 0; i < len(e); i++ {
		c := e[i]
		if c <= 0x20 || c >= 0x7f || c == '<' || c == '>' {
			return false
		}
	}
	local, domain, ok := strings.Cut(e, "@")
	if !ok || strings.Contains(domain, "@") {
		return false
	}
	if len(local) == 0 || len(local) > 64 || len(domain) < 3 || len(domain) > 253 {
		return false
	}
	if !strings.Contains(domain, ".") || strings.HasPrefix(domain, ".") || strings.HasSuffix(domain, ".") {
		return false
	}
	for _, label := range strings.Split(domain, ".") {
		if len(label) == 0 {
			return false
		}
	}
	return true
}

// ValidEmailCode reports whether code is exactly 6 ASCII digits.
func ValidEmailCode(code string) bool {
	if len(code) != 6 {
		return false
	}
	for i := 0; i < 6; i++ {
		if code[i] < '0' || code[i] > '9' {
			return false
		}
	}
	return true
}

// NormalizeUsername trims surrounding space and lowercases a username.
func NormalizeUsername(u string) string {
	return strings.ToLower(strings.TrimSpace(u))
}

// ValidUsername reports whether u is 3 to 30 lowercase ASCII characters in
// [a-z0-9._-].
func ValidUsername(u string) bool {
	if len(u) < 3 || len(u) > 30 {
		return false
	}
	for i := 0; i < len(u); i++ {
		c := u[i]
		if !(c >= 'a' && c <= 'z' || c >= '0' && c <= '9' || c == '.' || c == '_' || c == '-') {
			return false
		}
	}
	return true
}

// FormatDeviceToken formats a bearer token for account/device/vault endpoints.
func FormatDeviceToken(deviceID, secret string) string {
	return deviceID + "." + secret
}

// FormatSeatToken formats a bearer token for chat endpoints belonging to an
// account device.
func FormatSeatToken(deviceID, secret, seatID string) string {
	return deviceID + "." + secret + "." + seatID
}

// ParseBearer classifies an Authorization bearer token into either a
// single-device seat credential or an account device token (with optional seat
// ID). Legacy multi-part tokens from 0.14.0 return all empty strings.
func ParseBearer(token string) (seatCred, deviceID, deviceSecret, seatID string) {
	if ValidID(token, 32) {
		return token, "", "", ""
	}
	parts := strings.Split(token, ".")
	switch len(parts) {
	case 2:
		if ValidID(parts[0], 16) && ValidID(parts[1], 32) {
			return "", parts[0], parts[1], ""
		}
	case 3:
		if ValidID(parts[0], 16) && ValidID(parts[1], 32) && ValidID(parts[2], 32) {
			return "", parts[0], parts[1], parts[2]
		}
	}
	return "", "", "", ""
}

// PairingParts splits a 32-byte QR pairing secret into the pairing ID, the
// proof code sent to the server (server stores only its SHA-256), and a note
// key for sealing the new device's ephemeral label.
func PairingParts(secret []byte) (id, code string, noteKey []byte, err error) {
	if len(secret) != SecretSize {
		return "", "", nil, errors.New("this is not a Hilltop pairing code")
	}
	a, _ := cryptokit.Expand(secret, "hilltop/m1/pair/id")
	b, _ := cryptokit.Expand(secret, "hilltop/m1/pair/code")
	c, _ := cryptokit.Expand(secret, "hilltop/m1/pair/note")
	return hex.EncodeToString(a[:16]), hex.EncodeToString(b), c, nil
}

// FormatPairing writes a QR pairing code as a URL with the secret in the fragment.
func FormatPairing(server string, secret []byte) string {
	return strings.TrimRight(server, "/") + "/pair#" + base64.RawURLEncoding.EncodeToString(secret)
}

// ParsePairing parses a QR pairing URL produced by FormatPairing.
func ParsePairing(raw string) (server string, secret []byte, err error) {
	bad := errors.New("this is not a Hilltop pairing code")
	u, e := url.Parse(strings.TrimSpace(raw))
	if e != nil || !strings.HasSuffix(u.Path, "/pair") || u.RawQuery != "" || u.User != nil {
		return "", nil, bad
	}
	secret, e = base64.RawURLEncoding.DecodeString(u.Fragment)
	if e != nil || len(secret) != SecretSize {
		return "", nil, bad
	}
	server = u.Scheme + "://" + u.Host + strings.TrimSuffix(u.Path, "/pair")
	if e := ValidServer(server); e != nil {
		return "", nil, e
	}
	return server, secret, nil
}

// PairingBoxContext returns the domain-separation context for sealing the
// pairing payload to the new device's ephemeral X25519 key.
func PairingBoxContext(pairingID string) string {
	return "pair/" + pairingID
}

func SealPairingNote(noteKey []byte, pairingID string, plain []byte) ([]byte, error) {
	return cryptokit.Seal(noteKey, plain, "hilltop/m1/pair-note/"+pairingID)
}

func OpenPairingNote(noteKey []byte, pairingID string, sealed []byte) ([]byte, error) {
	return cryptokit.Open(noteKey, sealed, "hilltop/m1/pair-note/"+pairingID)
}

func claimMessage(chat, seat, accountID string) []byte {
	return []byte("hilltop/m1/claim\n" + chat + "\n" + seat + "\n" + accountID)
}

// SignClaim proves that the seat's private key attaches this seat to accountID.
func SignClaim(private []byte, chat, seat, accountID string) ([]byte, error) {
	return cryptokit.Sign(private, claimMessage(chat, seat, accountID))
}

func ClaimSigned(sig []byte, chat, seat, accountID string) bool {
	pub, err := hex.DecodeString(seat)
	return err == nil && cryptokit.Verify(pub, claimMessage(chat, seat, accountID), sig)
}

func rotateCredMessage(chat, seat, newCredHash string) []byte {
	return []byte("hilltop/m1/rotate-cred\n" + chat + "\n" + seat + "\n" + newCredHash)
}

// SignRotateCred proves that the seat's private key rotates its credential hash.
func SignRotateCred(private []byte, chat, seat, newCredHash string) ([]byte, error) {
	return cryptokit.Sign(private, rotateCredMessage(chat, seat, newCredHash))
}

func RotateCredSigned(sig []byte, chat, seat, newCredHash string) bool {
	pub, err := hex.DecodeString(seat)
	return err == nil && cryptokit.Verify(pub, rotateCredMessage(chat, seat, newCredHash), sig)
}
