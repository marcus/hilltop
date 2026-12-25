package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"hash/fnv"
	"net/url"
	"os"
	"path/filepath"
	"sync"
	"sync/atomic"
	"time"

	"github.com/marcus/hilltop/everywhere/look"
	command "github.com/marcus/hilltop/internal/meet/embed"
	"github.com/wailsapp/wails/v3/pkg/application"
)

// Hilltop is everything the screens can ask for.
type Hilltop struct {
	app     *application.App
	come    func()
	inFront func() bool
	recolor func(look.Look)
	hands   func() // lets files be dragged in and out
	leaving atomic.Bool

	mu     sync.Mutex
	link   string // an invitation it was opened with, until the screens take it
	posted map[string]bool
	stop   context.CancelFunc
	begun  bool

	album  album
	taking map[string]context.CancelFunc // files on their way into a message box
	// Goes up when someone signs out. What was asked for before that isn't wanted.
	turn    atomic.Int64
	handing sync.Mutex // held while a copy is made for another app
}

// Beginning is what the screens need before they can show anything.
type Beginning struct {
	Look look.Look       `json:"look"`
	Kept json.RawMessage `json:"kept"`
	Link string          `json:"link"`
	// Whether the window has the keyboard. WebKitGTK says so of a window nobody has seen yet.
	Front bool `json:"front"`
}

// Begin is called once each time the page loads.
func (h *Hilltop) Begin() Beginning {
	front := h.inFront()
	h.mu.Lock()
	defer h.mu.Unlock()
	b := Beginning{Look: look.Now(), Link: h.link, Front: front}
	h.link = ""
	if kept, err := os.ReadFile(h.keepsake()); err == nil && json.Valid(kept) {
		b.Kept = kept
	}
	if !h.begun {
		h.begun = true
		ctx, stop := context.WithCancel(context.Background())
		h.stop = stop
		look.Watch(ctx, func(l look.Look) {
			h.recolor(l)
			h.send("look", l)
		})
		go h.listen(ctx)
		h.hands()
	}
	return b
}

// Run is the command, with the arguments and input anyone else would give it.
func (h *Hilltop) Run(args []string, input string) json.RawMessage {
	return answer(command.Run(append([]string{"--json"}, args...), input))
}

func answer(out []byte) json.RawMessage {
	if !json.Valid(out) {
		return json.RawMessage(`{"error":{"code":"unreadable","message":"Hilltop couldn’t finish that. Try again."}}`)
	}
	return out
}

// listen passes on what happens in every chat, and starts again if it stops.
func (h *Hilltop) listen(ctx context.Context) {
	for pause := time.Second; ctx.Err() == nil; pause = min(pause*2, 30*time.Second) {
		ended := make(chan struct{})
		l := command.Listen([]string{"--json", "listen", "--until-eof", "--wake-me"}, func(line []byte) {
			pause = time.Second
			h.send("heard", string(line))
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

func (h *Hilltop) send(what string, data any) { h.app.Event.Emit(what, data) }

// Open opens an ordinary web or mail address. Anything else could start
// something on this computer.
func (h *Hilltop) Open(address string) error {
	u, err := url.Parse(address)
	if err != nil || !(u.Scheme == "mailto" || (u.Scheme == "https" || u.Scheme == "http") && u.Host != "") {
		return errors.New("not a web address")
	}
	return h.app.Browser.OpenURL(u.String())
}

// Copy puts words on the clipboard.
func (h *Hilltop) Copy(text string) bool { return h.app.Clipboard.SetText(text) }

func profile() string {
	if dir := os.Getenv("HILLTOP_HOME"); dir != "" {
		return dir
	}
	home, _ := os.UserHomeDir()
	return filepath.Join(home, ".local", "share", "hilltop")
}

// instance names the running copy for this profile. A test with a profile of
// its own never talks to the app someone is using.
func instance() string {
	if os.Getenv("HILLTOP_HOME") == "" {
		return appID
	}
	sum := fnv.New32a()
	sum.Write([]byte(profile()))
	return fmt.Sprintf("%s.p%x", appID, sum.Sum32())
}

// What the app remembers between launches: unsent words, the open chat and the
// size of text. Everything else is in the profile.
func (h *Hilltop) keepsake() string { return filepath.Join(profile(), "desktop.json") }

// Keep saves it. Only this person can read it, because drafts are private.
func (h *Hilltop) Keep(kept string) error {
	if !json.Valid([]byte(kept)) {
		return errors.New("not JSON")
	}
	h.mu.Lock()
	defer h.mu.Unlock()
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
		err = os.Rename(f.Name(), h.keepsake())
	}
	return err
}

// Quit ends the app, which also takes it out of the bar.
func (h *Hilltop) Quit() {
	h.leaving.Store(true)
	h.app.Quit()
}

// ServiceShutdown lets go of the profile before the app ends.
func (h *Hilltop) ServiceShutdown() error {
	if h.stop != nil {
		h.stop()
	}
	return nil
}
