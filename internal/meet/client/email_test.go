package client

import (
	"context"
	"errors"
	"regexp"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/meet/proto"
	"github.com/marcus/hilltop/internal/meet/server"
)

var emailSixDigitRE = regexp.MustCompile(`\b(\d{6})\b`)

func TestEmailRecoveryAndChatMergeEndToEnd(t *testing.T) {
	ts, srv := newAccountServer(t)
	mailer := server.NewRecordingMailer()
	srv.Mailer = mailer
	ctx := context.Background()

	// Device 1 creates an account, starts a chat, and posts a message.
	d1 := newClientAt(t, ts.URL)
	if _, err := d1.CreateAccount(ctx, CreateAccountOptions{
		Username: "robin", Password: "old-password", Server: ts.URL, DeviceName: "Mac", DeviceKind: "mac", KDF: &fastKDF,
	}); err != nil {
		t.Fatal(err)
	}
	ch, err := d1.Start(ctx, "Recovery Room", "Robin", "", ts.URL)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := d1.Send(ctx, ch.ID, "", "Before reset", ""); err != nil {
		t.Fatal(err)
	}
	if _, err := d1.SyncVault(ctx); err != nil {
		t.Fatal(err)
	}

	// Verify email status before adding.
	st, err := d1.EmailStatus(ctx)
	if err != nil || !st.Enabled || st.Email != "" {
		t.Fatalf("unexpected initial email status: %+v %v", st, err)
	}

	// Add and confirm recovery email.
	if err := d1.StartAddEmail(ctx, "Robin@Example.org"); err != nil {
		t.Fatal(err)
	}
	sent := mailer.WaitFor(1, time.Second)
	if len(sent) != 1 {
		t.Fatalf("expected 1 email, got %d", len(sent))
	}
	code := emailSixDigitRE.FindString(sent[0].Text)
	if code == "" {
		t.Fatalf("missing code in %q", sent[0].Text)
	}
	st, err = d1.ConfirmAddEmail(ctx, "robin@example.org", code)
	if err != nil || st.Email != "robin@example.org" {
		t.Fatalf("ConfirmAddEmail failed: %+v %v", st, err)
	}

	// Device 2 already has a local chat on the same server before resetting password.
	d2 := newClientAt(t, ts.URL)
	localCh, err := d2.Start(ctx, "Phone Notes", "Robin", "", ts.URL)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := d2.Send(ctx, localCh.ID, "", "Local before reset", ""); err != nil {
		t.Fatal(err)
	}

	// Request password reset by email.
	if err := d2.StartPasswordReset(ctx, ts.URL, "robin@example.org"); err != nil {
		t.Fatal(err)
	}
	sent = mailer.WaitFor(2, time.Second)
	if len(sent) != 2 {
		t.Fatalf("expected 2 emails, got %d", len(sent))
	}
	resetCode := emailSixDigitRE.FindString(sent[1].Text)
	if resetCode == "" {
		t.Fatalf("missing reset code in %q", sent[1].Text)
	}

	// Complete password reset on Device 2 and merge existing local chat.
	res, err := d2.CompletePasswordReset(ctx, ResetPasswordOptions{
		Server:      ts.URL,
		Identifier:  "robin@example.org",
		Code:        resetCode,
		NewPassword: "brand-new-password",
		DeviceName:  "iPhone",
		DeviceKind:  "iphone",
		KDF:         &fastKDF,
	})
	if err != nil {
		t.Fatalf("CompletePasswordReset failed: %v", err)
	}
	if res.AddedChats != 1 || res.ClaimedChats != 1 || res.Account.Username != "robin" {
		t.Fatalf("unexpected reset merge result: %+v", res)
	}

	// Recovered chat and its encrypted message are readable on Device 2.
	msgs, err := d2.MessagesAs(ch.ID, "", 0, 20, "")
	if err != nil {
		t.Fatal(err)
	}
	found := false
	for _, m := range msgs {
		if m.Text == "Before reset" {
			found = true
		}
	}
	if !found {
		t.Fatalf("recovered chat missing message: %+v", msgs)
	}

	// Device 1 sees Device 2's merged chat after vault sync.
	if _, err := d1.SyncVault(ctx); err != nil {
		t.Fatal(err)
	}
	if _, err := d1.Chat(localCh.ID); err != nil {
		t.Fatalf("expected Device 1 to receive merged chat: %v", err)
	}

	// Old password no longer works; new password does.
	d3 := newClientAt(t, ts.URL)
	_, err = d3.SignIn(ctx, SignInOptions{Username: "robin", Password: "old-password", Server: ts.URL})
	var ce *Error
	if !errors.As(err, &ce) || ce.Code != proto.ErrNoMatch {
		t.Fatalf("expected old password rejected with no_match, got %v", err)
	}
	if _, err := d3.SignIn(ctx, SignInOptions{Username: "robin", Password: "brand-new-password", Server: ts.URL, DeviceName: "Linux", DeviceKind: "linux"}); err != nil {
		t.Fatalf("expected new password sign-in to succeed, got %v", err)
	}

	// Removing email clears status and stops future reset emails.
	if err := d2.RemoveEmail(ctx); err != nil {
		t.Fatal(err)
	}
	st, err = d2.EmailStatus(ctx)
	if err != nil || st.Email != "" {
		t.Fatalf("expected empty email after RemoveEmail, got %+v %v", st, err)
	}
	if err := d2.StartPasswordReset(ctx, ts.URL, "robin"); err != nil {
		t.Fatalf("reset/start after removal should still return nil: %v", err)
	}
	time.Sleep(50 * time.Millisecond)
	if got := len(mailer.Sent()); got != 2 {
		t.Fatalf("expected no email after removing recovery email, got %d", got)
	}
}

func TestAServerWithoutEmailSaysSo(t *testing.T) {
	ts, _ := newAccountServer(t)
	c := newClientAt(t, ts.URL)
	want := "This server does not have email recovery enabled."
	if err := c.StartPasswordReset(ctx, "", "robin"); err == nil || err.Error() != want {
		t.Fatalf("resetting a password: %v", err)
	}
}
