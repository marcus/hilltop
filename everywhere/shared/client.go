// Package shared connects the screens to the command on desktop and Android.
package shared

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"hash/fnv"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"sync"
	"time"

	command "github.com/marcus/hilltop/internal/meet/embed"
)

const DesktopID = "com.marcusvorwaller.hilltop"

var keepMu sync.Mutex

func Kept() json.RawMessage {
	if kept, err := os.ReadFile(keepsake()); err == nil && json.Valid(kept) {
		return kept
	}
	return nil
}

func profile() string {
	if dir := os.Getenv("HILLTOP_HOME"); dir != "" {
		return dir
	}
	home, _ := os.UserHomeDir()
	return filepath.Join(home, ".local", "share", "hilltop")
}

// Instance names the running copy for this profile. A test with a profile of
// its own never talks to the app someone is using.
func Instance() string {
	if os.Getenv("HILLTOP_HOME") == "" {
		return DesktopID
	}
	sum := fnv.New32a()
	sum.Write([]byte(profile()))
	return fmt.Sprintf("%s.p%x", DesktopID, sum.Sum32())
}

// What the app remembers between launches: unsent words, the open chat and the
// size of text. Everything else is in the profile.
func keepsake() string { return filepath.Join(profile(), "desktop.json") }

// Keep saves it. Only this person can read it, because drafts are private.
func Keep(kept string) error {
	if !json.Valid([]byte(kept)) {
		return errors.New("not JSON")
	}
	keepMu.Lock()
	defer keepMu.Unlock()
	if err := os.MkdirAll(profile(), 0700); err != nil {
		return err
	}
	f, err := os.CreateTemp(profile(), ".desktop-")
	if err != nil {
		return err
	}
	defer os.Remove(f.Name())
	_, err = f.WriteString(kept)
	if e := f.Close(); err == nil {
		err = e
	}
	if err == nil {
		err = os.Rename(f.Name(), keepsake())
	}
	return err
}

// Run is the command, with the arguments and input anyone else would give it.
func (h *Client) Run(args []string, input string) json.RawMessage {
	return answer(command.Run(append([]string{"--json"}, args...), input))
}

func answer(out []byte) json.RawMessage {
	if !json.Valid(out) {
		return json.RawMessage(`{"error":{"code":"unreadable","message":"Hilltop couldn’t finish that. Try again."}}`)
	}
	return out
}

// Listen passes on what happens in every chat, and starts again if it stops.
func Listen(ctx context.Context, send func(string, any)) {
	for pause := time.Second; ctx.Err() == nil; pause = min(pause*2, 30*time.Second) {
		ended := make(chan struct{})
		l := command.Listen([]string{"--json", "listen", "--until-eof", "--wake-me"}, func(line []byte) {
			pause = time.Second
			send("heard", string(line))
		}, func() { close(ended) })
		select {
		case <-ended:
		case <-ctx.Done():
		}
		l.Stop()
		select {
		case <-time.After(pause):
		case <-ctx.Done():
		}
	}
}

// Wait is Run for a command that waits for another device. The screens can
// cancel the call, and the command then stops.
func (h *Client) Wait(ctx context.Context, args []string, input string) json.RawMessage {
	return answer(command.RunUntil(ctx, append([]string{"--json"}, args...), input))
}

var wrapped = regexp.MustCompile(`^hilltop:/*(https?):/+`)

// LinkIn finds an invitation among the words Hilltop was started with. The
// join page wraps it in hilltop: so that this app gets it and not a browser.
// Some launchers tidy that into hilltop:///https:/ on the way.
func LinkIn(args []string) string {
	for _, a := range args {
		if a == "--" {
			break // only files after this
		}
		a = wrapped.ReplaceAllString(a, "$1://")
		if u, err := url.Parse(a); err == nil && (u.Scheme == "https" || u.Scheme == "http") && strings.Contains(u.Path, "/join") {
			return a
		}
	}
	return ""
}
