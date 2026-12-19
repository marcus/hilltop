package server

import (
	"context"
	"database/sql"
	"errors"
	"log"
	"net/http"
	"strings"
	"time"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/meet/proto"
)

const (
	codePurposeAddEmail   = "add_email"
	codePurposeResetCode  = "reset_code"
	codePurposeResetToken = "reset_token"
)

// EmailStore persists optional verified recovery emails, recovery vault keys,
// and short-lived verification/reset codes and tokens in server.db.
type EmailStore interface {
	GetEmail(bearer string, now int64) (string, error)
	StartAddEmail(bearer, email, codeHash string, now int64) (codeID string, err error)
	DeleteEmailCode(id string) error
	ConfirmAddEmail(bearer, email, code string, vaultKey []byte, now int64) (string, error)
	RemoveEmail(bearer string, now int64) error
	StartPasswordReset(identifier, codeHash string, now int64) (codeID, toEmail string, found bool, err error)
	VerifyPasswordReset(identifier, code string, now int64) (proto.ResetVerifyResponse, error)
	FinishPasswordReset(r proto.ResetFinishRequest, now int64) (proto.AccountAuthResponse, error)
}

func (d *DB) GetEmail(bearer string, now int64) (email string, err error) {
	err = d.tx(func(tx *sql.Tx) error {
		dev, err := authDevice(tx, bearer)
		if err != nil {
			return err
		}
		touchDevice(tx, dev, now)
		return tx.QueryRow(`SELECT email FROM accounts WHERE id=?`, dev.accountID).Scan(&email)
	})
	return email, err
}

func (d *DB) StartAddEmail(bearer, email, codeHash string, now int64) (codeID string, err error) {
	email = proto.NormalizeEmail(email)
	if !proto.ValidEmail(email) {
		return "", refuse(proto.ErrBadRequest)
	}
	err = d.tx(func(tx *sql.Tx) error {
		dev, err := authDevice(tx, bearer)
		if err != nil {
			return err
		}
		touchDevice(tx, dev, now)
		var taken int
		if err := tx.QueryRow(`SELECT COUNT(*) FROM accounts WHERE email=? AND id<>?`, email, dev.accountID).Scan(&taken); err != nil {
			return err
		}
		if taken > 0 {
			return refuse(proto.ErrEmailTaken)
		}
		if _, err := tx.Exec(`DELETE FROM email_codes WHERE account_id=? AND purpose=?`, dev.accountID, codePurposeAddEmail); err != nil {
			return err
		}
		codeID = cryptokit.ID()
		expires := now + EmailCodeLife.Milliseconds()
		_, err = tx.Exec(`INSERT INTO email_codes(id,purpose,account_id,email,code_hash,attempts,expires_at) VALUES(?,?,?,?,?,0,?)`,
			codeID, codePurposeAddEmail, dev.accountID, email, codeHash, expires)
		return err
	})
	return codeID, err
}

func (d *DB) DeleteEmailCode(id string) error {
	if id == "" {
		return nil
	}
	_, err := d.db.Exec(`DELETE FROM email_codes WHERE id=?`, id)
	return err
}

func (d *DB) ConfirmAddEmail(bearer, email, code string, vaultKey []byte, now int64) (confirmed string, err error) {
	email = proto.NormalizeEmail(email)
	if !proto.ValidEmail(email) || len(vaultKey) != cryptokit.KeySize {
		return "", refuse(proto.ErrBadRequest)
	}
	var outcome error
	err = d.tx(func(tx *sql.Tx) error {
		dev, err := authDevice(tx, bearer)
		if err != nil {
			return err
		}
		touchDevice(tx, dev, now)
		if !proto.ValidEmailCode(code) {
			return refuse(proto.ErrInvalidCode)
		}
		var id, storedHash string
		var attempts int
		var expires int64
		if tx.QueryRow(`SELECT id, code_hash, attempts, expires_at FROM email_codes WHERE account_id=? AND purpose=? AND email=?`,
			dev.accountID, codePurposeAddEmail, email).Scan(&id, &storedHash, &attempts, &expires) != nil {
			return refuse(proto.ErrInvalidCode)
		}
		if now >= expires {
			outcome = refuse(proto.ErrInvalidCode)
			_, err := tx.Exec(`DELETE FROM email_codes WHERE id=?`, id)
			return err
		}
		if !cryptokit.EqualHash(storedHash, cryptokit.Hash(code)) {
			outcome = refuse(proto.ErrInvalidCode)
			attempts++
			if attempts >= EmailCodeMaxAttempts {
				_, err := tx.Exec(`DELETE FROM email_codes WHERE id=?`, id)
				return err
			}
			_, err := tx.Exec(`UPDATE email_codes SET attempts=? WHERE id=?`, attempts, id)
			return err
		}
		var taken int
		if err := tx.QueryRow(`SELECT COUNT(*) FROM accounts WHERE email=? AND id<>?`, email, dev.accountID).Scan(&taken); err != nil {
			return err
		}
		if taken > 0 {
			outcome = refuse(proto.ErrEmailTaken)
			_, err := tx.Exec(`DELETE FROM email_codes WHERE id=?`, id)
			return err
		}
		if _, err := tx.Exec(`UPDATE accounts SET email=?, recovery_vault_key=? WHERE id=?`, email, vaultKey, dev.accountID); err != nil {
			return err
		}
		if _, err := tx.Exec(`DELETE FROM email_codes WHERE account_id=?`, dev.accountID); err != nil {
			return err
		}
		confirmed = email
		return nil
	})
	if err == nil && outcome != nil {
		return "", outcome
	}
	return confirmed, err
}

func (d *DB) RemoveEmail(bearer string, now int64) error {
	return d.tx(func(tx *sql.Tx) error {
		dev, err := authDevice(tx, bearer)
		if err != nil {
			return err
		}
		touchDevice(tx, dev, now)
		if _, err := tx.Exec(`UPDATE accounts SET email='', recovery_vault_key=NULL WHERE id=?`, dev.accountID); err != nil {
			return err
		}
		_, err = tx.Exec(`DELETE FROM email_codes WHERE account_id=?`, dev.accountID)
		return err
	})
}

func lookupRecoverableAccountTx(tx *sql.Tx, identifier string) (accountID, username, email string, recoveryKey []byte, ok bool) {
	err := tx.QueryRow(`SELECT id, username, email, recovery_vault_key FROM accounts
		WHERE (username=? OR (email<>'' AND email=?)) AND email<>'' AND recovery_vault_key IS NOT NULL AND length(recovery_vault_key)=?`,
		identifier, identifier, cryptokit.KeySize).Scan(&accountID, &username, &email, &recoveryKey)
	if err != nil {
		return "", "", "", nil, false
	}
	return accountID, username, email, recoveryKey, true
}

func (d *DB) StartPasswordReset(identifier, codeHash string, now int64) (codeID, toEmail string, found bool, err error) {
	identifier = strings.ToLower(strings.TrimSpace(identifier))
	if identifier == "" || len(identifier) > 254 {
		return "", "", false, refuse(proto.ErrBadRequest)
	}
	err = d.tx(func(tx *sql.Tx) error {
		accountID, _, email, _, ok := lookupRecoverableAccountTx(tx, identifier)
		if !ok {
			return nil
		}
		if _, err := tx.Exec(`DELETE FROM email_codes WHERE account_id=? AND purpose=?`, accountID, codePurposeResetCode); err != nil {
			return err
		}
		codeID = cryptokit.ID()
		expires := now + EmailCodeLife.Milliseconds()
		if _, err := tx.Exec(`INSERT INTO email_codes(id,purpose,account_id,email,code_hash,attempts,expires_at) VALUES(?,?,?,?,?,0,?)`,
			codeID, codePurposeResetCode, accountID, email, codeHash, expires); err != nil {
			return err
		}
		toEmail = email
		found = true
		return nil
	})
	return codeID, toEmail, found, err
}

func (d *DB) VerifyPasswordReset(identifier, code string, now int64) (res proto.ResetVerifyResponse, err error) {
	identifier = strings.ToLower(strings.TrimSpace(identifier))
	if identifier == "" || len(identifier) > 254 || !proto.ValidEmailCode(code) {
		return res, refuse(proto.ErrNoMatch)
	}
	var outcome error
	err = d.tx(func(tx *sql.Tx) error {
		accountID, username, _, recoveryKey, ok := lookupRecoverableAccountTx(tx, identifier)
		if !ok {
			return refuse(proto.ErrNoMatch)
		}
		var id, storedHash string
		var attempts int
		var expires int64
		if tx.QueryRow(`SELECT id, code_hash, attempts, expires_at FROM email_codes WHERE account_id=? AND purpose=?`,
			accountID, codePurposeResetCode).Scan(&id, &storedHash, &attempts, &expires) != nil {
			return refuse(proto.ErrNoMatch)
		}
		if now >= expires {
			outcome = refuse(proto.ErrNoMatch)
			_, err := tx.Exec(`DELETE FROM email_codes WHERE id=?`, id)
			return err
		}
		if !cryptokit.EqualHash(storedHash, cryptokit.Hash(code)) {
			outcome = refuse(proto.ErrNoMatch)
			attempts++
			if attempts >= EmailCodeMaxAttempts {
				_, err := tx.Exec(`DELETE FROM email_codes WHERE id=?`, id)
				return err
			}
			_, err := tx.Exec(`UPDATE email_codes SET attempts=? WHERE id=?`, attempts, id)
			return err
		}
		if _, err := tx.Exec(`DELETE FROM email_codes WHERE account_id=? AND purpose IN (?,?)`,
			accountID, codePurposeResetCode, codePurposeResetToken); err != nil {
			return err
		}
		resetToken := cryptokit.Token()
		tokenExpires := now + ResetTokenLife.Milliseconds()
		if _, err := tx.Exec(`INSERT INTO email_codes(id,purpose,account_id,email,code_hash,attempts,expires_at) VALUES(?,?,?,'',?,0,?)`,
			cryptokit.ID(), codePurposeResetToken, accountID, cryptokit.Hash(resetToken), tokenExpires); err != nil {
			return err
		}
		res = proto.ResetVerifyResponse{
			AccountID:  accountID,
			Username:   username,
			ResetToken: resetToken,
			VaultKey:   recoveryKey,
		}
		return nil
	})
	if err == nil && outcome != nil {
		return proto.ResetVerifyResponse{}, outcome
	}
	return res, err
}

func (d *DB) FinishPasswordReset(r proto.ResetFinishRequest, now int64) (res proto.AccountAuthResponse, err error) {
	newKDF, ok := validPasswordFields(r.Salt, r.KDF, r.NewProof, r.WrappedVaultKey)
	if !ok || !validDeviceMeta(r.DeviceName, r.DeviceKind) {
		return res, refuse(proto.ErrBadRequest)
	}
	if !proto.ValidID(r.ResetToken, 32) {
		return res, refuse(proto.ErrNoMatch)
	}
	var outcome error
	err = d.tx(func(tx *sql.Tx) error {
		var id, accountID string
		var expires int64
		if tx.QueryRow(`SELECT id, account_id, expires_at FROM email_codes WHERE purpose=? AND code_hash=?`,
			codePurposeResetToken, cryptokit.Hash(r.ResetToken)).Scan(&id, &accountID, &expires) != nil {
			return refuse(proto.ErrNoMatch)
		}
		if now >= expires {
			outcome = refuse(proto.ErrNoMatch)
			_, err := tx.Exec(`DELETE FROM email_codes WHERE id=?`, id)
			return err
		}
		n, err := activeDeviceCount(tx, accountID)
		if err != nil {
			return err
		}
		if n >= MaxDevicesPerAccount {
			return refuse(proto.ErrDevicesFull)
		}
		if _, err := tx.Exec(`DELETE FROM email_codes WHERE account_id=? AND purpose IN (?,?)`,
			accountID, codePurposeResetCode, codePurposeResetToken); err != nil {
			return err
		}
		var username string
		var vault []byte
		var vaultVer, devicesRev int64
		if err := tx.QueryRow(`UPDATE accounts SET salt=?, kdf=?, proof_hash=?, wrapped_vault_key=?, devices_rev=devices_rev+1 WHERE id=? RETURNING username, vault, vault_ver, devices_rev`,
			r.Salt, newKDF, cryptokit.Hash(r.NewProof), r.WrappedVaultKey, accountID).Scan(&username, &vault, &vaultVer, &devicesRev); err != nil {
			return err
		}
		deviceID := cryptokit.ID()
		deviceSecret := cryptokit.Token()
		if _, err := tx.Exec(`INSERT INTO devices(id,account_id,token_hash,name,kind,created_at,last_seen_at,revoked_at) VALUES(?,?,?,?,?,?,?,0)`,
			deviceID, accountID, cryptokit.Hash(deviceSecret), nullableBytes(r.DeviceName), r.DeviceKind, now, now); err != nil {
			return err
		}
		res = proto.AccountAuthResponse{
			AccountID:       accountID,
			Username:        username,
			DeviceID:        deviceID,
			DeviceToken:     proto.FormatDeviceToken(deviceID, deviceSecret),
			WrappedVaultKey: r.WrappedVaultKey,
			Vault:           vault,
			VaultVer:        vaultVer,
			DevicesRev:      devicesRev,
		}
		return nil
	})
	if err == nil && outcome != nil {
		return proto.AccountAuthResponse{}, outcome
	}
	return res, err
}

// --- HTTP handlers for email recovery ---

func mailLogMessage(err error) string {
	var me *MailError
	if errors.As(err, &me) {
		return me.ForLog()
	}
	return "send failed"
}

func (s *Server) getEmail(w http.ResponseWriter, r *http.Request) {
	email, err := s.Store.GetEmail(credential(r), s.now())
	s.reply(w, proto.EmailStatusResponse{Email: email, Enabled: s.Mailer != nil}, err)
}

func (s *Server) startAddEmail(w http.ResponseWriter, r *http.Request) {
	if s.Mailer == nil {
		s.reply(w, nil, refuse(proto.ErrEmailUnavailable))
		return
	}
	var req proto.EmailStartRequest
	if err := s.read(w, r, RequestBytes, &req); err != nil {
		s.reply(w, nil, err)
		return
	}
	bearer := credential(r)
	accountID, _, _, _, err := s.Store.WatchAccount(bearer)
	if err != nil {
		s.reply(w, nil, err)
		return
	}
	email := proto.NormalizeEmail(req.Email)
	if !proto.ValidEmail(email) {
		s.reply(w, nil, refuse(proto.ErrBadRequest))
		return
	}
	if s.over(r, "email-start-ip", EmailStartsPerHour, time.Hour, false) ||
		s.overKey("email-start-acc "+accountID, EmailStartsPerAccountPerHour, time.Hour, false) {
		s.reply(w, nil, refuse(proto.ErrLimited))
		return
	}
	code, err := randomEmailCode()
	if err != nil {
		s.reply(w, nil, err)
		return
	}
	codeID, err := s.Store.StartAddEmail(bearer, email, cryptokit.Hash(code), s.now())
	if err == nil || isCode(err, proto.ErrEmailTaken) {
		s.over(r, "email-start-ip", EmailStartsPerHour, time.Hour, true)
		s.overKey("email-start-acc "+accountID, EmailStartsPerAccountPerHour, time.Hour, true)
	}
	if err != nil {
		s.reply(w, nil, err)
		return
	}
	if err := s.Mailer.Send(r.Context(), addEmailMessage(email, code)); err != nil {
		_ = s.Store.DeleteEmailCode(codeID)
		log.Printf("email verification send failed: %s", mailLogMessage(err))
		s.reply(w, nil, refuse(proto.ErrEmailFailed))
		return
	}
	s.reply(w, struct{}{}, nil)
}

func (s *Server) confirmAddEmail(w http.ResponseWriter, r *http.Request) {
	if s.Mailer == nil {
		s.reply(w, nil, refuse(proto.ErrEmailUnavailable))
		return
	}
	var req proto.EmailConfirmRequest
	if err := s.read(w, r, RequestBytes, &req); err != nil {
		s.reply(w, nil, err)
		return
	}
	bearer := credential(r)
	_, deviceID, _, _ := proto.ParseBearer(bearer)
	if deviceID == "" {
		s.reply(w, nil, refuse(proto.ErrNotFound))
		return
	}
	if s.over(r, "email-confirm-ip", EmailConfirmsPerTenMinutes, 10*time.Minute, false) ||
		s.overKey("email-confirm-dev "+deviceID, EmailConfirmsPerDeviceTenMin, 10*time.Minute, false) {
		s.reply(w, nil, refuse(proto.ErrLimited))
		return
	}
	confirmed, err := s.Store.ConfirmAddEmail(bearer, req.Email, req.Code, req.VaultKey, s.now())
	if isCode(err, proto.ErrInvalidCode) {
		s.over(r, "email-confirm-ip", EmailConfirmsPerTenMinutes, 10*time.Minute, true)
		s.overKey("email-confirm-dev "+deviceID, EmailConfirmsPerDeviceTenMin, 10*time.Minute, true)
	}
	s.reply(w, proto.EmailConfirmResponse{Email: confirmed}, err)
}

func (s *Server) removeEmail(w http.ResponseWriter, r *http.Request) {
	err := s.Store.RemoveEmail(credential(r), s.now())
	s.reply(w, struct{}{}, err)
}

func (s *Server) startPasswordReset(w http.ResponseWriter, r *http.Request) {
	if s.Mailer == nil {
		s.reply(w, nil, refuse(proto.ErrEmailUnavailable))
		return
	}
	var req proto.ResetStartRequest
	if err := s.read(w, r, RequestBytes, &req); err != nil {
		s.reply(w, nil, err)
		return
	}
	id := strings.ToLower(strings.TrimSpace(req.Identifier))
	if id == "" || len(id) > 254 {
		s.reply(w, nil, refuse(proto.ErrBadRequest))
		return
	}
	if s.over(r, "reset-start-ip", ResetStartsPerTenMinutes, 10*time.Minute, false) ||
		s.overKey("reset-start-id "+id, ResetStartsPerIDPerTenMinutes, 10*time.Minute, false) {
		s.reply(w, nil, refuse(proto.ErrLimited))
		return
	}
	s.over(r, "reset-start-ip", ResetStartsPerTenMinutes, 10*time.Minute, true)
	s.overKey("reset-start-id "+id, ResetStartsPerIDPerTenMinutes, 10*time.Minute, true)
	code, err := randomEmailCode()
	if err != nil {
		s.reply(w, nil, err)
		return
	}
	codeID, toEmail, found, err := s.Store.StartPasswordReset(id, cryptokit.Hash(code), s.now())
	if err != nil {
		s.reply(w, nil, err)
		return
	}
	if found {
		// Send asynchronously so response timing and status are identical
		// whether or not the identifier exists or has a recovery email.
		s.dispatchResetEmail(codeID, resetPasswordMessage(toEmail, code))
	}
	s.reply(w, struct{}{}, nil)
}

func (s *Server) dispatchResetEmail(codeID string, msg Email) {
	s.mailMu.Lock()
	if s.mailClosed {
		s.mailMu.Unlock()
		_ = s.Store.DeleteEmailCode(codeID)
		return
	}
	if s.mailSem == nil {
		s.mailSem = make(chan struct{}, MaxConcurrentResetEmails)
	}
	if s.mailCtx == nil {
		s.mailCtx, s.mailCancel = context.WithCancel(context.Background())
	}
	select {
	case s.mailSem <- struct{}{}:
	default:
		s.mailMu.Unlock()
		_ = s.Store.DeleteEmailCode(codeID)
		log.Printf("password reset email dropped: send queue full")
		return
	}
	s.mailWG.Add(1)
	parentCtx := s.mailCtx
	mailer := s.Mailer
	s.mailMu.Unlock()

	go func() {
		defer s.mailWG.Done()
		defer func() { <-s.mailSem }()
		ctx, cancel := context.WithTimeout(parentCtx, 20*time.Second)
		defer cancel()
		if err := mailer.Send(ctx, msg); err != nil {
			_ = s.Store.DeleteEmailCode(codeID)
			log.Printf("password reset email send failed: %s", mailLogMessage(err))
		}
	}()
}

// stopMail stops accepting new async reset emails, gives in-flight sends up to
// grace to finish before cancelling their context, and waits for all send
// goroutines (including any cleanup writes) to exit.
func (s *Server) stopMail(grace time.Duration) {
	s.mailMu.Lock()
	s.mailClosed = true
	cancel := s.mailCancel
	s.mailMu.Unlock()

	if cancel == nil {
		s.mailWG.Wait()
		return
	}
	finished := make(chan struct{})
	go func() {
		s.mailWG.Wait()
		close(finished)
	}()
	if grace <= 0 {
		cancel()
		<-finished
		return
	}
	timer := time.NewTimer(grace)
	defer timer.Stop()
	select {
	case <-finished:
		cancel()
	case <-timer.C:
		cancel()
		<-finished
	}
}

func (s *Server) verifyPasswordReset(w http.ResponseWriter, r *http.Request) {
	if s.Mailer == nil {
		s.reply(w, nil, refuse(proto.ErrEmailUnavailable))
		return
	}
	var req proto.ResetVerifyRequest
	if err := s.read(w, r, RequestBytes, &req); err != nil {
		s.reply(w, nil, err)
		return
	}
	id := strings.ToLower(strings.TrimSpace(req.Identifier))
	if s.over(r, "reset-verify-ip", ResetVerifiesPerTenMinutes, 10*time.Minute, false) {
		s.reply(w, nil, refuse(proto.ErrLimited))
		return
	}
	if id != "" && len(id) <= 254 && s.overKey("reset-verify-id "+id, ResetVerifiesPerIDPerTenMinutes, 10*time.Minute, false) {
		s.reply(w, nil, refuse(proto.ErrLimited))
		return
	}
	res, err := s.Store.VerifyPasswordReset(id, req.Code, s.now())
	if isCode(err, proto.ErrNoMatch) {
		s.over(r, "reset-verify-ip", ResetVerifiesPerTenMinutes, 10*time.Minute, true)
		if id != "" && len(id) <= 254 {
			s.overKey("reset-verify-id "+id, ResetVerifiesPerIDPerTenMinutes, 10*time.Minute, true)
		}
	}
	s.reply(w, res, err)
}

func (s *Server) finishPasswordReset(w http.ResponseWriter, r *http.Request) {
	if s.Mailer == nil {
		s.reply(w, nil, refuse(proto.ErrEmailUnavailable))
		return
	}
	var req proto.ResetFinishRequest
	if err := s.read(w, r, RequestBytes, &req); err != nil {
		s.reply(w, nil, err)
		return
	}
	if s.over(r, "reset-finish-ip", ResetFinishesPerTenMinutes, 10*time.Minute, false) {
		s.reply(w, nil, refuse(proto.ErrLimited))
		return
	}
	res, err := s.Store.FinishPasswordReset(req, s.now())
	if isCode(err, proto.ErrNoMatch) {
		s.over(r, "reset-finish-ip", ResetFinishesPerTenMinutes, 10*time.Minute, true)
	}
	s.reply(w, res, err)
	if err == nil {
		s.hub.notifyAccount(res.AccountID, proto.AccountChange{DevicesRev: res.DevicesRev})
	}
}
