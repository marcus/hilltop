// Hilltop for Linux and Windows. The windows, the bar and the
// notifications are here. The screens are in ui, and every rule about chats is
// in the command that the Mac and iPhone apps use too.
package main

import (
	"embed"
	"encoding/json"
	"fmt"
	"io/fs"
	"log"
	"os"
	"path/filepath"
	"runtime"
	"slices"

	"github.com/marcus/hilltop/everywhere/look"
	"github.com/marcus/hilltop/everywhere/shared"
	"github.com/wailsapp/wails/v3/pkg/application"
	"github.com/wailsapp/wails/v3/pkg/events"
)

//go:embed all:ui/dist
var built embed.FS

//go:embed icon.png
var icon []byte

// The same on every system, and the name of the .desktop file on Linux.
const appID = shared.DesktopID

// What it is started with at login, to listen from the bar without a window.
const inBar = "--in-bar"

// What Windows adds when it starts Hilltop because a notification was pressed.
// The window comes when we hear which.
const byWindows = "-Embedding"

// Said by the installer to the copy that is running, before it puts in another.
const leave = "--quit"

// The package says which version it is.
var version string

// Only in a build that measures.
var measure func(*application.App, *application.WebviewWindow)

func main() {
	if byInstaller(os.Args[1:]) {
		return
	}
	ui, err := fs.Sub(built, "ui/dist")
	if err != nil {
		log.Fatal(err)
	}
	here, _ := os.Getwd()
	h := &Hilltop{link: linkIn(os.Args[1:]), given: filesIn(os.Args[1:], here)}
	hidden := staysInBar(os.Args[1:], h.given) || slices.Contains(os.Args[1:], byWindows)
	h.Client = shared.Client{Emit: h.send, Downloads: downloads, CopyPath: copyFile, DragOut: drag, OpenPath: func(path string) error { return openWith(h, path) }}
	kept := shared.Kept()
	h.appearance = appearanceIn(kept)
	now := look.Now()
	var window *application.WebviewWindow
	come := func() {
		h.traySince.Store(0)
		window.Show()
		if runtime.GOOS != "windows" || window.IsMinimised() { // there it would also undo a window that fills the screen
			window.Restore()
		}
		window.Focus()
	}
	services := []application.Service{application.NewService(h)}
	if s := h.notices(); s != nil {
		services = append(services, *s)
	}
	app := application.New(application.Options{
		Name: "Hilltop", Description: "Chat with people and agents", Icon: icon, Services: services,
		Assets: application.AssetOptions{Handler: shared.Pictures(&h.Client, application.BundledAssetFileServer(ui)), DisableLogging: true},
		Linux:  application.LinuxOptions{ApplicationID: appID, DisableQuitOnLastWindowClosed: true},
		Windows: application.WindowsOptions{
			DisableQuitOnLastWindowClosed: true, WebviewUserDataPath: filepath.Join(filepath.Dir(outbox()), "webview"),
		},
		SingleInstance: &application.SingleInstanceOptions{UniqueID: instance(), OnSecondInstanceLaunch: func(second application.SecondInstanceData) {
			// Opened again, from the launcher, by a link or with files. The first word is Hilltop itself.
			args := second.Args[min(1, len(second.Args)):]
			if slices.Contains(args, leave) {
				h.dontInstall() // someone is
				h.Quit()
				return
			}
			if link := linkIn(args); link != "" {
				h.send("link", link)
			}
			files := filesIn(args, second.WorkingDir)
			if len(files) > 0 {
				h.give(files)
			}
			if !staysInBar(args, files) {
				come()
			}
		}},
	})
	if slices.Contains(os.Args[1:], leave) {
		return // none was running
	}
	h.app, h.come = app, come
	window = app.Window.NewWithOptions(application.WebviewWindowOptions{
		Title: "Hilltop", Width: 980, Height: 680, MinWidth: 320, MinHeight: 320, URL: "/", BackgroundColour: h.behind(now),
		Hidden: hidden,
		// A tile has no title bar. Hyprland moves and closes it.
		Frameless: now.Theme != "", DefaultContextMenuDisabled: true, EnableFileDrop: runtime.GOOS == "windows",
		Linux: application.LinuxWindow{Icon: icon},
	})
	h.visible = window.IsVisible
	h.away = func() {
		window.Hide()
		h.toTray()
	}
	if hidden {
		h.toTray()
	}
	// It goes on listening from the bar.
	window.RegisterHook(events.Common.WindowClosing, func(e *application.WindowEvent) {
		if !h.leaving.Load() {
			h.away()
			e.Cancel()
		}
	})
	// What arrives while it's behind another window, or on a workspace nobody is on, isn't read yet.
	h.inFront = func() bool { return inFront(window, func(front bool) { h.send("front", front) }) }
	h.hands = func() { takeAndGive(h, window) }
	h.recolor = func(l look.Look) {
		page := h.behind(l)
		window.SetBackgroundColour(page)
		dress(window, page.Red < 128)
	}
	app.Event.OnApplicationEvent(events.Common.ThemeChanged, func(*application.ApplicationEvent) { h.recolor(look.Now()) })
	h.tray(come)
	if measure != nil {
		measure(app, window)
	}
	if err := app.Run(); err != nil {
		log.Fatal(err)
	}
}

//go:embed ui/src/from-apps/clear-day.json
var clearDay []byte

// behind is what shows before the first picture is drawn.
func (h *Hilltop) behind(l look.Look) application.RGBA {
	h.mu.Lock()
	appearance := h.appearance
	h.mu.Unlock()
	page := l.Colors["page"]
	if chosen := appearance == "light" || appearance == "dark"; chosen || page == "" {
		if !chosen {
			appearance = "light"
			if systemDark() {
				appearance = "dark"
			}
		}
		var own map[string]map[string]string
		json.Unmarshal(clearDay, &own)
		page = own[appearance]["page"]
	}
	var r, g, b uint8
	fmt.Sscanf(page, "#%02x%02x%02x", &r, &g, &b)
	return application.NewRGB(r, g, b)
}

func linkIn(args []string) string { return shared.LinkIn(args) }
