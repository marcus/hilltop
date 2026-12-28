package main

import (
	"context"
	"encoding/json"
	"errors"
	"net/url"
	"os"
	"sync"
	"sync/atomic"

	"github.com/marcus/hilltop/everywhere/look"
	"github.com/marcus/hilltop/everywhere/shared"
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

	shared.Client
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
	b.Kept = shared.Kept()
	h.appearance = appearanceIn(b.Kept)
	if !h.begun {
		h.begun = true
		ctx, stop := context.WithCancel(context.Background())
		h.stop = stop
		look.Watch(ctx, func(l look.Look) {
			h.recolor(l)
			h.send("look", l)
		})
		go shared.Listen(ctx, h.send)
		go h.keepUpdated(ctx)
		h.hands()
		prepareNotices()
	}
	return b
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

func instance() string { return shared.Instance() }

func (h *Hilltop) Keep(kept string) error {
	if !json.Valid([]byte(kept)) {
		return errors.New("not JSON")
	}
	if h.chose(appearanceIn([]byte(kept))) {
		h.recolor(look.Now())
	}
	return shared.Keep(kept)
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
