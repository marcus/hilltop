package main

import (
	"context"
	"os/exec"
	"path/filepath"
	"runtime"
	"time"

	"github.com/marcus/hilltop/everywhere/shared"
)

// On Windows no package manager brings a newer Hilltop, so Hilltop fetches the
// installer itself. The same as AppUpdate.swift, without its place to be wrong.

// The build says whose signature a newer version must have. Without one, as in
// a build from source, there is nothing to update from.
var updateKey string

// Where the newest version is said. A GitHub release that stays.
var newest = "https://github.com/marcus/hilltop/releases/download/windows/newest.json"

// Update is how far along a newer Hilltop is.
type Update = shared.Update

func readOffer(b []byte, key string) (shared.Offer, error) { return shared.ReadOffer(b, key) }
func newer(a, than string) bool                            { return shared.Newer(a, than) }

func (h *Hilltop) updater() *shared.Updater {
	h.updateOnce.Do(func() {
		h.upd = &shared.Updater{
			Enabled:  func() bool { return runtime.GOOS == "windows" },
			Version:  func() string { return version },
			Key:      func() string { return updateKey },
			Newest:   func() string { return newest },
			Folder:   func() string { return filepath.Join(filepath.Dir(outbox()), "update") },
			FileName: func(v string) string { return "Hilltop-Setup-" + v + ".exe" },
			Emit:     func(u Update) { h.send("update", u) },
		}
	})
	return h.upd
}

// Updating is how far it is now.
func (h *Hilltop) Updating() Update { return h.updater().State() }

// keepUpdated looks when Hilltop opens and then once a day.
func (h *Hilltop) keepUpdated(ctx context.Context) {
	if h.Updating().State == "off" {
		return
	}
	go h.updater().KeepUpdated(ctx)
	tick := time.NewTicker(time.Minute)
	defer tick.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-tick.C:
			if since := h.traySince.Load(); h.canRestart(since) {
				h.send("trayUpdate", since)
			}
		}
	}
}

func (h *Hilltop) toTray() { h.traySince.Store(time.Now().UnixMilli()) }

// The screens have to save first. A return to the window, even briefly,
// invalidates their answer. A minimised window is still visible to Windows.
func (h *Hilltop) canRestart(since int64) bool {
	return h.stillInTray(since) && h.Updating().State == "ready"
}

func (h *Hilltop) stillInTray(since int64) bool {
	return since > 0 && time.Since(time.UnixMilli(since)) >= time.Minute &&
		!h.leaving.Load() && !h.visible() && h.traySince.Load() == since
}

func (h *Hilltop) UpdateInTray(since int64) {
	if h.canRestart(since) {
		h.restart("/TRAY")
	}
}

// CheckForUpdate looks for a newer version and gets it. One at a time.
func (h *Hilltop) CheckForUpdate() { h.updater().Check(context.Background()) }

// RestartToUpdate puts the newer one in and opens it.
func (h *Hilltop) RestartToUpdate() { h.restart("/OPEN") }

func (h *Hilltop) restart(mode string) {
	if h.install(mode) {
		h.Quit()
	} else if !h.leaving.Load() { // something took the installer away
		h.updater().SetFailed()
		h.CheckForUpdate()
	}
}

func (h *Hilltop) dontInstall() { h.updater().Clear() }

// install starts the installer, which waits until Hilltop is gone. It runs once.
func (h *Hilltop) install(also ...string) bool {
	installer := h.updater().Take()
	return installer != "" && exec.Command(installer, append([]string{"/S"}, also...)...).Start() == nil
}
