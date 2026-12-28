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
	away    func()
	inFront func() bool
	recolor func(look.Look)
	hands   func() // lets files be dragged in and out
	leaving atomic.Bool

	mu        sync.Mutex
	link      string   // an invitation it was opened with, until the screens take it
	given     []string // and files, the same way
	update    Update   // how far along a newer Hilltop is
	installer string   // which puts it in
	posted    map[string]bool
	presses   []press // notifications, until the screens ask
	stop      context.CancelFunc
	hush      context.CancelFunc // stops the sound that is playing
	playing   []byte             // the sound itself, where the system reads it from here
	begun     bool
	// Light, dark or whichever the system is using, as chosen in Settings.
	appearance string

	album  album
	stage  stage
	taking map[string]context.CancelFunc // files on their way into a message box
	// Goes up when someone signs out. What was asked for before that isn't wanted.
	turn     atomic.Int64
	handing  sync.Mutex // held while a copy is made for another app
	marking  sync.Mutex // held while marks are written down or drawn
	checking sync.Mutex // held while we look for a newer Hilltop
}

// Beginning is what the screens need before they can show anything.
type Beginning struct {
	Look look.Look       `json:"look"`
	Kept json.RawMessage `json:"kept"`
	Link string          `json:"link"`
	// Whether the window has the keyboard. WebKitGTK says so of a window nobody has seen yet.
	Front bool `json:"front"`
	// Empty in a copy that was built from source.
	Version string `json:"version"`
	Update  Update `json:"update"`
	// The package was downloaded by hand, so nothing on this computer looks for a newer one.
	ByHand bool `json:"byHand"`
}

// byHand is true on Debian and Ubuntu, where Hilltop comes as a file. On Arch
// it comes from Hilltop's own repository and updates with the system.
func byHand() bool {
	_, err := os.Stat("/var/lib/dpkg/info/hilltop.list")
	return err == nil
}

// Begin is called once each time the page loads.
func (h *Hilltop) Begin() Beginning {
	front, update := h.inFront(), h.Updating()
	h.mu.Lock()
	defer h.mu.Unlock()
	b := Beginning{Look: look.Now(), Link: h.link, Front: front, Version: version, Update: update, ByHand: byHand()}
	h.link = ""
	if kept, err := os.ReadFile(h.keepsake()); err == nil && json.Valid(kept) {
		b.Kept = kept
	}
	h.appearance = appearanceIn(b.Kept)
	if !h.begun {
		h.begun = true
		ctx, stop := context.WithCancel(context.Background())
		h.stop = stop
		look.Watch(ctx, func(l look.Look) {
			h.recolor(l)
			h.send("look", l)
		})
		go h.listen(ctx)
		go h.keepUpdated(ctx)
		h.hands()
		prepareNotices()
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

// Pasted is the words on the clipboard.
func (h *Hilltop) Pasted() string {
	text, _ := h.app.Clipboard.Text()
	return text
}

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
	if h.chose(appearanceIn([]byte(kept))) {
		h.recolor(look.Now())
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

func appearanceIn(kept []byte) string {
	var k struct{ Appearance string }
	json.Unmarshal(kept, &k)
	return k.Appearance
}

func (h *Hilltop) chose(appearance string) (changed bool) {
	h.mu.Lock()
	defer h.mu.Unlock()
	changed = h.appearance != appearance
	h.appearance = appearance
	return changed
}

// AtLogin says whether Hilltop opens when this person logs in, or nothing
// where it can't.
func (h *Hilltop) AtLogin() *bool {
	on, err := h.app.Autostart.IsEnabled()
	if err != nil {
		return nil
	}
	return &on
}

// OpenAtLogin adds it to what opens at login, or takes it out. It opens in the
// bar, without a window.
func (h *Hilltop) OpenAtLogin(on bool) error {
	if !on {
		return h.app.Autostart.Disable()
	}
	return h.app.Autostart.EnableWithOptions(application.AutostartOptions{Identifier: instance(), Arguments: []string{inBar}})
}

// Close puts the window away. Hilltop goes on listening, as when the system
// closes it.
func (h *Hilltop) Close() { h.away() }

// Quit ends the app, which also takes it out of the bar.
func (h *Hilltop) Quit() {
	h.leaving.Store(true)
	h.withdrawAll()
	h.install() // a newer one that waits goes in now
	h.app.Quit()
}

// ServiceShutdown lets go of the profile before the app ends.
func (h *Hilltop) ServiceShutdown() error {
	if h.stop != nil {
		h.stop()
	}
	return nil
}
