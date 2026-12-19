package client

import (
	"context"
	"encoding/hex"
	"strings"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/meet/proto"
)

// EmailStatusView reports the account's verified recovery email (if any) and
// whether the home server has email recovery enabled.
type EmailStatusView struct {
	Email   string `json:"email,omitempty"`
	Enabled bool   `json:"enabled"`
}

// ResetPasswordOptions configures finishing a password reset using a 6-digit
// code received by email.
type ResetPasswordOptions struct {
	Server      string
	Identifier  string
	Code        string
	NewPassword string
	DeviceName  string
	DeviceKind  string
	KDF         *cryptokit.KDFParams // optional override (tests); nil uses cryptokit.DefaultKDF
}

func resetRefusal(err error) error {
	if pe, ok := err.(*proto.Error); ok && pe.Code == proto.ErrNoMatch {
		return fail(pe.Code, "That code is wrong or has expired.")
	}
	return accountRefusal(err)
}

func normalizeAndCheckEmail(email string) (string, error) {
	email = proto.NormalizeEmail(email)
	if !proto.ValidEmail(email) {
		return "", fail("bad_email", "Enter a valid email address.")
	}
	return email, nil
}

// EmailStatus fetches the account's recovery email status from the home server.
func (c *Client) EmailStatus(ctx context.Context) (*EmailStatusView, error) {
	acc, err := c.requireAccount()
	if err != nil {
		return nil, err
	}
	var res proto.EmailStatusResponse
	if err := c.call(ctx, "GET", acc.HomeServer, "/v1/accounts/email", acc.DeviceToken, nil, &res); err != nil {
		return nil, accountRefusal(err)
	}
	return &EmailStatusView{Email: res.Email, Enabled: res.Enabled}, nil
}

// StartAddEmail asks the home server to send a 6-digit verification code to email.
func (c *Client) StartAddEmail(ctx context.Context, email string) error {
	acc, err := c.requireAccount()
	if err != nil {
		return err
	}
	email, err = normalizeAndCheckEmail(email)
	if err != nil {
		return err
	}
	if err := c.call(ctx, "POST", acc.HomeServer, "/v1/accounts/email/start", acc.DeviceToken, proto.EmailStartRequest{
		Email: email,
	}, nil); err != nil {
		return accountRefusal(err)
	}
	return nil
}

// ConfirmAddEmail verifies the 6-digit code and uploads a recovery copy of the
// local account vault key so future password resets can restore all chats.
func (c *Client) ConfirmAddEmail(ctx context.Context, email, code string) (*EmailStatusView, error) {
	acc, err := c.requireAccount()
	if err != nil {
		return nil, err
	}
	email, err = normalizeAndCheckEmail(email)
	if err != nil {
		return nil, err
	}
	code = strings.TrimSpace(code)
	if !proto.ValidEmailCode(code) {
		return nil, fail("invalid_code", "Enter the 6-digit code from your email.")
	}
	if len(acc.VaultKey) != cryptokit.KeySize {
		return nil, fail("vault_corrupt", "The local account vault key is missing or damaged.")
	}
	var res proto.EmailConfirmResponse
	if err := c.call(ctx, "POST", acc.HomeServer, "/v1/accounts/email/confirm", acc.DeviceToken, proto.EmailConfirmRequest{
		Email:    email,
		Code:     code,
		VaultKey: acc.VaultKey,
	}, &res); err != nil {
		return nil, accountRefusal(err)
	}
	return &EmailStatusView{Email: res.Email, Enabled: true}, nil
}

// RemoveEmail removes the account's recovery email and deletes the server's
// recovery copy of the vault key and any pending codes.
func (c *Client) RemoveEmail(ctx context.Context) error {
	acc, err := c.requireAccount()
	if err != nil {
		return err
	}
	if err := c.call(ctx, "DELETE", acc.HomeServer, "/v1/accounts/email", acc.DeviceToken, nil, nil); err != nil {
		return accountRefusal(err)
	}
	return nil
}

// StartPasswordReset requests a 6-digit password reset code for a username or
// verified recovery email. The server returns the same response whether or not
// the identifier matches an account with recovery email enabled.
func (c *Client) StartPasswordReset(ctx context.Context, srv, identifier string) error {
	homeServer, err := c.server(srv)
	if err != nil {
		return err
	}
	id := strings.ToLower(strings.TrimSpace(identifier))
	if id == "" || len(id) > 254 {
		return fail("bad_request", "Enter your username or email address.")
	}
	if err := c.call(ctx, "POST", homeServer, "/v1/accounts/reset/start", "", proto.ResetStartRequest{
		Identifier: id,
	}, nil); err != nil {
		return accountRefusal(err)
	}
	return nil
}

// CompletePasswordReset exchanges a 6-digit reset code for a one-time reset
// token and recovery vault key, sets the new password, registers this device,
// and merges any pre-existing local chats.
func (c *Client) CompletePasswordReset(ctx context.Context, opts ResetPasswordOptions) (*SignInResult, error) {
	if c.loadAccount() != nil {
		return nil, fail("already_signed_in", "This profile is already signed in to an account.")
	}
	homeServer, err := c.server(opts.Server)
	if err != nil {
		return nil, err
	}
	id := strings.ToLower(strings.TrimSpace(opts.Identifier))
	if id == "" || len(id) > 254 {
		return nil, fail("bad_request", "Enter your username or email address.")
	}
	code := strings.TrimSpace(opts.Code)
	if !proto.ValidEmailCode(code) {
		return nil, fail("no_match", "That code is wrong or has expired.")
	}
	if opts.NewPassword == "" {
		return nil, fail("bad_password", "Choose a new password.")
	}
	c.flushPendingRevocations(ctx)

	var vres proto.ResetVerifyResponse
	if err := c.call(ctx, "POST", homeServer, "/v1/accounts/reset/verify", "", proto.ResetVerifyRequest{
		Identifier: id,
		Code:       code,
	}, &vres); err != nil {
		return nil, resetRefusal(err)
	}
	if len(vres.VaultKey) != cryptokit.KeySize {
		return nil, fail("vault_corrupt", "The server returned an invalid recovery vault key.")
	}

	kdf := cryptokit.DefaultKDF
	if opts.KDF != nil {
		kdf = *opts.KDF
	}
	salt := cryptokit.Random(cryptokit.PasswordSaltSize)
	newProof, wrapKey, err := cryptokit.StretchPassword(opts.NewPassword, salt, kdf)
	if err != nil {
		return nil, err
	}
	wrapped, err := wrapVaultKey(wrapKey, vres.VaultKey)
	if err != nil {
		return nil, err
	}
	deviceName := strings.TrimSpace(opts.DeviceName)
	deviceKind := defaultDeviceKind(opts.DeviceKind)
	sealedName, err := sealDeviceName(vres.VaultKey, deviceName)
	if err != nil {
		return nil, err
	}

	var auth proto.AccountAuthResponse
	if err := c.call(ctx, "POST", homeServer, "/v1/accounts/reset/finish", "", proto.ResetFinishRequest{
		ResetToken:      vres.ResetToken,
		Salt:            salt,
		KDF:             kdf.Encode(),
		NewProof:        hex.EncodeToString(newProof),
		WrappedVaultKey: wrapped,
		DeviceName:      sealedName,
		DeviceKind:      deviceKind,
	}, &auth); err != nil {
		return nil, resetRefusal(err)
	}

	remoteVault, err := openVault(vres.VaultKey, auth.AccountID, auth.Vault)
	if err != nil {
		return nil, err
	}
	return c.completeSignIn(ctx, homeServer, auth.AccountID, auth.Username, auth.DeviceID, auth.DeviceToken, deviceName, deviceKind, vres.VaultKey, auth.VaultVer, auth.DevicesRev, remoteVault)
}
