package shared

import (
	"context"
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"
)

// Update is how far along a newer Hilltop is.
type Update struct {
	State   string `json:"state"` // off, idle, checking, downloading, ready, current or failed
	Version string `json:"version,omitempty"`
}

// Offer is a version someone can have.
type Offer struct {
	Version string `json:"version"`
	URL     string `json:"url"`
	SHA256  string `json:"sha256"`
}

var versions = regexp.MustCompile(`^\d+(\.\d+){2,3}$`)

// ReadOffer believes only what Hilltop's key has signed: which version it is,
// and what the download must be.
func ReadOffer(b []byte, key string) (Offer, error) {
	var said struct{ Signed, Signature string }
	var o Offer
	k, wrong := base64.StdEncoding.DecodeString(key)
	if err := json.Unmarshal(b, &said); err != nil || wrong != nil || len(k) != ed25519.PublicKeySize {
		return o, errors.New("not an offer")
	}
	signature, err := base64.StdEncoding.DecodeString(said.Signature)
	if err != nil || !ed25519.Verify(k, []byte(said.Signed), signature) {
		return o, errors.New("not signed by Hilltop")
	}
	if err := json.Unmarshal([]byte(said.Signed), &o); err != nil {
		return o, err
	}
	if u, err := url.Parse(o.URL); err != nil || u.Host == "" || !versions.MatchString(o.Version) || len(o.SHA256) != 2*sha256.Size {
		return o, errors.New("not an offer")
	}
	return o, nil
}

// Newer compares two versions number by number. 0.17.0.1 comes after 0.17.0.
func Newer(a, than string) bool {
	x, y := strings.Split(a, "."), strings.Split(than, ".")
	for i := range max(len(x), len(y)) {
		var p, q int
		if i < len(x) {
			p, _ = strconv.Atoi(x[i])
		}
		if i < len(y) {
			q, _ = strconv.Atoi(y[i])
		}
		if p != q {
			return p > q
		}
	}
	return false
}

// Updater checks a signed newest.json, downloads a newer package and verifies its SHA-256.
type Updater struct {
	Enabled  func() bool
	Version  func() string
	Key      func() string
	Newest   func() string
	Folder   func() string
	FileName func(version string) string
	Emit     func(Update)

	mu       sync.Mutex
	state    Update
	path     string
	checked  time.Time
	checking sync.Mutex
}

func (u *Updater) enabled() bool {
	return u.Enabled != nil && u.Enabled() && u.Key() != "" && u.Version() != ""
}

// State is how far along an update is now.
func (u *Updater) State() Update {
	u.mu.Lock()
	defer u.mu.Unlock()
	if !u.enabled() {
		return Update{State: "off"}
	}
	if u.state.State == "" {
		return Update{State: "idle"}
	}
	return u.state
}

func (u *Updater) set(state, version string) {
	u.mu.Lock()
	u.state = Update{State: state, Version: version}
	u.mu.Unlock()
	if u.Emit != nil {
		u.Emit(u.State())
	}
}

// SetFailed marks the current update as failed and drops any cached path.
func (u *Updater) SetFailed() {
	if !u.enabled() {
		return
	}
	u.mu.Lock()
	u.path = ""
	u.mu.Unlock()
	u.set("failed", "")
}

// Path returns the downloaded, verified package if it is still on disk.
func (u *Updater) Path() string {
	u.mu.Lock()
	p := u.path
	u.mu.Unlock()
	if p == "" {
		return ""
	}
	if _, err := os.Stat(p); err != nil {
		return ""
	}
	return p
}

// Take returns the downloaded package once and clears it so an installer cannot run twice.
func (u *Updater) Take() string {
	u.mu.Lock()
	p := u.path
	u.path = ""
	u.mu.Unlock()
	return p
}

// Clear forgets any downloaded package without changing the reported state.
func (u *Updater) Clear() {
	u.mu.Lock()
	u.path = ""
	u.mu.Unlock()
}

// KeepUpdated looks when Hilltop opens and then once a day.
func (u *Updater) KeepUpdated(ctx context.Context) {
	if !u.enabled() {
		return
	}
	for {
		u.CheckIfDue(ctx, 24*time.Hour)
		wait := 24 * time.Hour
		u.mu.Lock()
		if !u.checked.IsZero() {
			if left := time.Until(u.checked.Add(24 * time.Hour)); left > 0 {
				wait = left
			}
		}
		u.mu.Unlock()
		select {
		case <-ctx.Done():
			return
		case <-time.After(wait):
		}
	}
}

// CheckIfDue checks only when at least interval has passed since the last finished check.
func (u *Updater) CheckIfDue(ctx context.Context, interval time.Duration) {
	if !u.enabled() {
		return
	}
	u.mu.Lock()
	due := u.checked.IsZero() || time.Since(u.checked) >= interval
	u.mu.Unlock()
	if due {
		u.Check(ctx)
	}
}

// Check looks for a newer version and downloads it. One at a time.
func (u *Updater) Check(ctx context.Context) {
	if !u.enabled() || !u.checking.TryLock() {
		return
	}
	defer u.checking.Unlock()
	had := u.State()
	if had.State != "ready" { // one that waits stays offered while we look for another
		u.set("checking", "")
	}
	checkCtx, stop := context.WithTimeout(ctx, 30*time.Minute)
	defer stop()
	file, o, err := u.fetch(checkCtx, had)
	if ctx.Err() != nil {
		// Stopped while checking; leave the previous settled state so the next start tries again.
		if had.State != "ready" {
			u.set(had.State, had.Version)
		}
		return
	}
	u.mu.Lock()
	u.checked = time.Now()
	u.mu.Unlock()
	switch {
	case err != nil && had.State == "ready":
	case err != nil:
		u.set("failed", "")
	case file == "":
		u.mu.Lock()
		u.path = ""
		u.mu.Unlock()
		u.set("current", "")
	default:
		u.mu.Lock()
		u.path = file
		u.mu.Unlock()
		u.set("ready", o.Version)
	}
}

func (u *Updater) fetch(ctx context.Context, had Update) (string, Offer, error) {
	r, err := get(ctx, u.Newest())
	if err != nil {
		return "", Offer{}, err
	}
	b, err := io.ReadAll(io.LimitReader(r, 1<<16))
	r.Close()
	if err != nil {
		return "", Offer{}, err
	}
	o, err := ReadOffer(b, u.Key())
	folder := u.Folder()
	if err != nil || !Newer(o.Version, u.Version()) {
		if err == nil {
			os.RemoveAll(folder) // the one that brought this version
		}
		return "", o, err
	}
	to := filepath.Join(folder, u.FileName(o.Version))
	if SumOf(to) == o.SHA256 {
		return to, o, nil
	}
	if had.State != "ready" {
		u.set("downloading", o.Version)
	}
	os.RemoveAll(folder)
	if err := os.MkdirAll(folder, 0700); err != nil {
		return "", o, err
	}
	r, err = get(ctx, o.URL)
	if err != nil {
		return "", o, err
	}
	defer r.Close()
	f, err := os.Create(to + ".part")
	if err != nil {
		return "", o, err
	}
	_, err = io.Copy(f, io.LimitReader(r, 1<<30))
	if e := f.Close(); err == nil {
		err = e
	}
	if err == nil && SumOf(f.Name()) != o.SHA256 {
		err = errors.New("not what was signed")
	}
	if err == nil {
		err = os.Rename(f.Name(), to)
	}
	if err != nil {
		os.Remove(f.Name())
	}
	return to, o, err
}

func get(ctx context.Context, address string) (io.ReadCloser, error) {
	ask, err := http.NewRequestWithContext(ctx, "GET", address, nil)
	if err != nil {
		return nil, err
	}
	answer, err := http.DefaultClient.Do(ask)
	if err != nil {
		return nil, err
	}
	if answer.StatusCode != http.StatusOK {
		answer.Body.Close()
		return nil, errors.New(answer.Status)
	}
	return answer.Body, nil
}

// SumOf returns the lowercase hex SHA-256 of a file, or empty on error.
func SumOf(path string) string {
	f, err := os.Open(path)
	if err != nil {
		return ""
	}
	defer f.Close()
	sum := sha256.New()
	if _, err := io.Copy(sum, f); err != nil {
		return ""
	}
	return hex.EncodeToString(sum.Sum(nil))
}
