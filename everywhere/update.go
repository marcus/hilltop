package main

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
	"os/exec"
	"path/filepath"
	"regexp"
	"runtime"
	"strconv"
	"strings"
	"time"
)

// On Windows no package manager brings a newer Hilltop, so Hilltop fetches the
// installer itself. The same as AppUpdate.swift, without its place to be wrong.

// The build says whose signature a newer version must have. Without one, as in
// a build from source, there is nothing to update from.
var updateKey string

// Where the newest version is said. A GitHub release that stays.
var newest = "https://github.com/marcus/hilltop/releases/download/windows/newest.json"

// Update is how far along a newer Hilltop is.
type Update struct {
	State   string `json:"state"` // off, idle, checking, downloading, ready, current or failed
	Version string `json:"version,omitempty"`
}

// offer is a version someone can have.
type offer struct {
	Version string `json:"version"`
	URL     string `json:"url"`
	SHA256  string `json:"sha256"`
}

var versions = regexp.MustCompile(`^\d+(\.\d+){2,3}$`)

// readOffer believes only what Hilltop's key has signed: which version it is,
// and what the installer must be.
func readOffer(b []byte, key string) (offer, error) {
	var said struct{ Signed, Signature string }
	var o offer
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

// newer compares two versions number by number. 0.17.0.1 comes after 0.17.0.
func newer(a, than string) bool {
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

func updates() bool { return runtime.GOOS == "windows" && updateKey != "" && version != "" }

// Updating is how far it is now.
func (h *Hilltop) Updating() Update {
	h.mu.Lock()
	defer h.mu.Unlock()
	if !updates() {
		return Update{State: "off"}
	}
	if h.update.State == "" {
		return Update{State: "idle"}
	}
	return h.update
}

func (h *Hilltop) updating(state, version string) {
	h.mu.Lock()
	h.update = Update{state, version}
	h.mu.Unlock()
	h.send("update", h.Updating())
}

// keepUpdated looks when Hilltop opens and then once a day.
func (h *Hilltop) keepUpdated(ctx context.Context) {
	if !updates() {
		return
	}
	for {
		h.CheckForUpdate()
		select {
		case <-ctx.Done():
			return
		case <-time.After(24 * time.Hour):
		}
	}
}

// CheckForUpdate looks for a newer version and gets it. One at a time.
func (h *Hilltop) CheckForUpdate() {
	if !updates() || !h.checking.TryLock() {
		return
	}
	defer h.checking.Unlock()
	had := h.Updating()
	if had.State != "ready" { // one that waits stays offered while we look for another
		h.updating("checking", "")
	}
	ctx, stop := context.WithTimeout(context.Background(), 30*time.Minute)
	defer stop()
	installer, o, err := h.getUpdate(ctx, had)
	switch {
	case err != nil && had.State == "ready":
	case err != nil:
		h.updating("failed", "")
	case installer == "":
		h.updating("current", "")
	default:
		h.mu.Lock()
		h.installer = installer
		h.mu.Unlock()
		h.updating("ready", o.Version)
	}
}

// getUpdate gives an installer that is newer and exactly the one that was signed, or nothing.
func (h *Hilltop) getUpdate(ctx context.Context, had Update) (string, offer, error) {
	r, err := get(ctx, newest)
	if err != nil {
		return "", offer{}, err
	}
	b, err := io.ReadAll(io.LimitReader(r, 1<<16))
	r.Close()
	if err != nil {
		return "", offer{}, err
	}
	o, err := readOffer(b, updateKey)
	folder := filepath.Join(filepath.Dir(outbox()), "update")
	if err != nil || !newer(o.Version, version) {
		os.RemoveAll(folder) // the one that brought this version
		return "", o, err
	}
	to := filepath.Join(folder, "Hilltop-Setup-"+o.Version+".exe")
	if sumOf(to) == o.SHA256 {
		return to, o, nil
	}
	if had.State != "ready" {
		h.updating("downloading", o.Version)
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
	if err == nil && sumOf(f.Name()) != o.SHA256 {
		err = errors.New("not what was signed")
	}
	if err == nil {
		err = os.Rename(f.Name(), to)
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

func sumOf(path string) string {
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

// RestartToUpdate puts the newer one in and opens it.
func (h *Hilltop) RestartToUpdate() {
	if h.install("/OPEN") {
		h.Quit()
	} else if !h.leaving.Load() { // something took the installer away
		h.updating("failed", "")
		h.CheckForUpdate()
	}
}

func (h *Hilltop) dontInstall() {
	h.mu.Lock()
	h.installer = ""
	h.mu.Unlock()
}

// install starts the installer, which waits until Hilltop is gone. It runs once.
func (h *Hilltop) install(also ...string) bool {
	h.mu.Lock()
	installer := h.installer
	h.installer = ""
	h.mu.Unlock()
	return installer != "" && exec.Command(installer, append([]string{"/S"}, also...)...).Start() == nil
}
