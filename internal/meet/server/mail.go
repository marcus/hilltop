package server

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/json"
	"fmt"
	"html"
	"io"
	"math/big"
	"net/http"
	"net/url"
	"os"
	"strings"
	"sync"
	"time"

	"github.com/marcus/hilltop/internal/meet/proto"
)

// Email is one outgoing transactional message.
type Email struct {
	To      string
	Subject string
	Text    string
	HTML    string
}

// MailError reports a delivery failure without ever containing the API token,
// verification codes, or the recipient's address.
type MailError struct {
	Status  int
	Message string
}

func (e *MailError) Error() string {
	if e.Status > 0 {
		return fmt.Sprintf("%s (HTTP %d)", e.Message, e.Status)
	}
	return e.Message
}

// ForLog returns a short, safe summary for server logs.
func (e *MailError) ForLog() string {
	if e.Status > 0 {
		return fmt.Sprintf("refused (HTTP %d)", e.Status)
	}
	return e.Message
}

// Mailer sends transactional verification and password-reset emails.
type Mailer interface {
	Send(ctx context.Context, msg Email) error
	Describe() string
}

const (
	CloudflareAPI = "https://api.cloudflare.com/client/v4"

	EnvCloudflareAccountID  = "CLOUDFLARE_ACCOUNT_ID"
	EnvCloudflareEmailToken = "CLOUDFLARE_EMAIL_API_TOKEN"
	EnvCloudflareEmailFrom  = "CLOUDFLARE_EMAIL_FROM"
	EnvEmailFromName        = "HILLTOP_EMAIL_FROM_NAME"
	EnvEmailReplyTo         = "HILLTOP_EMAIL_REPLY_TO"
)

// CloudflareMailer sends email via Cloudflare's Email Sending REST API.
// `reply_to` is always sent as a plain string; Cloudflare refuses an object.
type CloudflareMailer struct {
	accountID string
	token     string
	from      string
	fromName  string
	replyTo   string
	baseURL   string
	http      *http.Client
}

// NewCloudflareMailer constructs a CloudflareMailer targeting the production
// Cloudflare API. Use WithBaseURL in tests.
func NewCloudflareMailer(accountID, token, from, fromName, replyTo string) *CloudflareMailer {
	if strings.TrimSpace(fromName) == "" {
		fromName = "Hilltop"
	}
	return &CloudflareMailer{
		accountID: strings.TrimSpace(accountID),
		token:     strings.TrimSpace(token),
		from:      strings.TrimSpace(from),
		fromName:  strings.TrimSpace(fromName),
		replyTo:   strings.TrimSpace(replyTo),
		baseURL:   CloudflareAPI,
		http:      &http.Client{Timeout: 20 * time.Second},
	}
}

// WithBaseURL overrides the API base URL (used in tests).
func (m *CloudflareMailer) WithBaseURL(baseURL string) *CloudflareMailer {
	m.baseURL = strings.TrimRight(strings.TrimSpace(baseURL), "/")
	return m
}

// CloudflareMailerFromEnv reads Cloudflare email settings from the environment.
// If none of the three required variables are set, it returns (nil, nil) so email
// recovery stays disabled cleanly. If only some are set, it returns an error
// naming the missing variables (never logging the token).
func CloudflareMailerFromEnv() (*CloudflareMailer, error) {
	get := func(k string) string {
		return strings.TrimSpace(os.Getenv(k))
	}
	account := get(EnvCloudflareAccountID)
	token := get(EnvCloudflareEmailToken)
	from := get(EnvCloudflareEmailFrom)
	if account == "" && token == "" && from == "" {
		return nil, nil
	}
	var missing []string
	if account == "" {
		missing = append(missing, EnvCloudflareAccountID)
	}
	if token == "" {
		missing = append(missing, EnvCloudflareEmailToken)
	}
	if from == "" {
		missing = append(missing, EnvCloudflareEmailFrom)
	}
	if len(missing) > 0 {
		return nil, fmt.Errorf("email is half set up: %s missing", strings.Join(missing, ", "))
	}
	from = proto.NormalizeEmail(from)
	if !proto.ValidEmail(from) {
		return nil, fmt.Errorf("invalid %s", EnvCloudflareEmailFrom)
	}
	name := get(EnvEmailFromName)
	if name == "" {
		name = "Hilltop"
	}
	replyTo := proto.NormalizeEmail(get(EnvEmailReplyTo))
	if replyTo != "" && !proto.ValidEmail(replyTo) {
		return nil, fmt.Errorf("invalid %s", EnvEmailReplyTo)
	}
	return NewCloudflareMailer(account, token, from, name, replyTo), nil
}

type cfAddress struct {
	Address string `json:"address"`
	Name    string `json:"name"`
}

type cfSendBody struct {
	From    cfAddress `json:"from"`
	To      []string  `json:"to"`
	Subject string    `json:"subject"`
	Text    string    `json:"text"`
	HTML    string    `json:"html"`
	ReplyTo string    `json:"reply_to,omitempty"`
}

func (m *CloudflareMailer) body(msg Email) cfSendBody {
	return cfSendBody{
		From:    cfAddress{Address: m.from, Name: m.fromName},
		To:      []string{msg.To},
		Subject: msg.Subject,
		Text:    msg.Text,
		HTML:    msg.HTML,
		ReplyTo: m.replyTo,
	}
}

func (m *CloudflareMailer) Send(ctx context.Context, msg Email) error {
	payload, err := json.Marshal(m.body(msg))
	if err != nil {
		return &MailError{Message: "cloudflare email: could not encode request"}
	}
	endpoint := fmt.Sprintf("%s/accounts/%s/email/sending/send", m.baseURL, url.PathEscape(m.accountID))
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, endpoint, bytes.NewReader(payload))
	if err != nil {
		return &MailError{Message: "cloudflare email: invalid request"}
	}
	req.Header.Set("Authorization", "Bearer "+m.token)
	req.Header.Set("Content-Type", "application/json")
	client := m.http
	if client == nil {
		client = &http.Client{Timeout: 20 * time.Second}
	}
	resp, err := client.Do(req)
	if err != nil {
		return &MailError{Message: "cloudflare email: request failed"}
	}
	defer resp.Body.Close()
	raw, _ := io.ReadAll(io.LimitReader(resp.Body, 64<<10))
	var envelope struct {
		Success bool `json:"success"`
		Errors  []struct {
			Message string `json:"message"`
		} `json:"errors"`
	}
	_ = json.Unmarshal(raw, &envelope)
	safeErr := func(fallback string) string {
		if len(envelope.Errors) > 0 {
			em := strings.TrimSpace(envelope.Errors[0].Message)
			if em != "" &&
				!strings.Contains(em, m.token) &&
				(msg.To == "" || !strings.Contains(strings.ToLower(em), strings.ToLower(msg.To))) {
				return em
			}
		}
		return fallback
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return &MailError{Status: resp.StatusCode, Message: safeErr("cloudflare email: refused")}
	}
	if !envelope.Success {
		return &MailError{Status: resp.StatusCode, Message: safeErr("cloudflare email: success was not true")}
	}
	return nil
}

func (m *CloudflareMailer) Describe() string {
	return fmt.Sprintf("cloudflare, from %s <%s>", m.fromName, m.from)
}

// RecordingMailer stores every sent email in memory for tests.
type RecordingMailer struct {
	mu   sync.Mutex
	sent []Email
	ch   chan struct{}
}

// NewRecordingMailer returns an initialized RecordingMailer.
func NewRecordingMailer() *RecordingMailer {
	return &RecordingMailer{ch: make(chan struct{})}
}

func (m *RecordingMailer) Send(_ context.Context, msg Email) error {
	m.mu.Lock()
	m.sent = append(m.sent, msg)
	if m.ch != nil {
		close(m.ch)
	}
	m.ch = make(chan struct{})
	m.mu.Unlock()
	return nil
}

func (m *RecordingMailer) Describe() string { return "recording (tests)" }

// Sent returns a copy of all recorded emails.
func (m *RecordingMailer) Sent() []Email {
	m.mu.Lock()
	defer m.mu.Unlock()
	out := make([]Email, len(m.sent))
	copy(out, m.sent)
	return out
}

// WaitFor waits until at least n emails have been recorded or timeout passes.
func (m *RecordingMailer) WaitFor(n int, timeout time.Duration) []Email {
	deadline := time.NewTimer(timeout)
	defer deadline.Stop()
	for {
		m.mu.Lock()
		if len(m.sent) >= n {
			out := make([]Email, len(m.sent))
			copy(out, m.sent)
			m.mu.Unlock()
			return out
		}
		ch := m.ch
		if ch == nil {
			ch = make(chan struct{})
			m.ch = ch
		}
		m.mu.Unlock()
		select {
		case <-ch:
		case <-deadline.C:
			return m.Sent()
		}
	}
}

func randomEmailCode() (string, error) {
	n, err := rand.Int(rand.Reader, big.NewInt(1_000_000))
	if err != nil {
		return "", err
	}
	return fmt.Sprintf("%06d", n.Int64()), nil
}

func addEmailMessage(to, code string) Email {
	subject := "Your Hilltop verification code: " + code
	text := fmt.Sprintf("Your Hilltop verification code is:\n\n%s\n\nIt expires in 10 minutes.\n\nIf you did not ask for this, you can ignore this email.", code)
	htmlBody := fmt.Sprintf(
		"<p>Your Hilltop verification code is:</p><p style=\"font-size:24px;font-weight:600;letter-spacing:4px\">%s</p><p>It expires in 10 minutes.</p><p>If you did not ask for this, you can ignore this email.</p>",
		html.EscapeString(code),
	)
	return Email{To: to, Subject: subject, Text: text, HTML: htmlBody}
}

func resetPasswordMessage(to, code string) Email {
	subject := "Your Hilltop password reset code: " + code
	text := fmt.Sprintf("Your Hilltop password reset code is:\n\n%s\n\nIt expires in 10 minutes.\n\nIf you did not ask for this, you can ignore this email.", code)
	htmlBody := fmt.Sprintf(
		"<p>Your Hilltop password reset code is:</p><p style=\"font-size:24px;font-weight:600;letter-spacing:4px\">%s</p><p>It expires in 10 minutes.</p><p>If you did not ask for this, you can ignore this email.</p>",
		html.EscapeString(code),
	)
	return Email{To: to, Subject: subject, Text: text, HTML: htmlBody}
}
