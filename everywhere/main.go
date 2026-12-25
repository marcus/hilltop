// Hilltop for Omarchy, and later for Windows. The windows, the bar and the
// notifications are here. The screens are in ui, and every rule about chats is
// in the command that the Mac and iPhone apps use too.
package main

import (
	"embed"
	"io/fs"
	"log"
	"net/url"
	"os"
	"regexp"
	"strings"

	"github.com/marcus/hilltop/everywhere/look"
	"github.com/wailsapp/wails/v3/pkg/application"
	"github.com/wailsapp/wails/v3/pkg/events"
)

//go:embed all:ui/dist
var built embed.FS

//go:embed icon.png
var icon []byte

// The same on every system, and the name of the .desktop file on Linux.
const appID = "com.marcusvorwaller.hilltop"

// Only in a build that measures.
var measure func(*application.App, *application.WebviewWindow)

func main() {
	ui, err := fs.Sub(built, "ui/dist")
	if err != nil {
		log.Fatal(err)
	}
	h := &Hilltop{link: linkIn(os.Args[1:])}
	now := look.Now()
	var window *application.WebviewWindow
	come := func() { window.Show(); window.Restore(); window.Focus() }
	services := []application.Service{application.NewService(h)}
	if s := h.notices(); s != nil {
		services = append(services, *s)
	}
	app := application.New(application.Options{
		Name: "Hilltop", Description: "Chat with people and agents", Icon: icon, Services: services,
		Assets: application.AssetOptions{Handler: h.album.serve(application.BundledAssetFileServer(ui)), DisableLogging: true},
		Linux:  application.LinuxOptions{ApplicationID: appID, DisableQuitOnLastWindowClosed: true},
		SingleInstance: &application.SingleInstanceOptions{UniqueID: h.instance(), OnSecondInstanceLaunch: func(second application.SecondInstanceData) {
			// Opened again, from the launcher or by a link.
			if link := linkIn(second.Args); link != "" {
				h.send("link", link)
			}
			come()
		}},
	})
	h.app, h.come = app, come
	window = app.Window.NewWithOptions(application.WebviewWindowOptions{
		Title: "Hilltop", Width: 980, Height: 680, MinWidth: 320, MinHeight: 320, URL: "/", BackgroundColour: behind(now),
		// A tile has no title bar. Hyprland moves and closes it.
		Frameless: now.Theme != "", DefaultContextMenuDisabled: true,
		Linux: application.LinuxWindow{Icon: icon},
	})
	// It goes on listening from the bar.
	window.RegisterHook(events.Common.WindowClosing, func(e *application.WindowEvent) {
		if !h.leaving.Load() {
			window.Hide()
			e.Cancel()
		}
	})
	// What arrives while it's behind another window, or on a workspace nobody is on, isn't read yet.
	h.inFront = func() bool { return inFront(window, func(front bool) { h.send("front", front) }) }
	h.hands = func() { takeAndGive(h, window) }
	h.recolor = func(l look.Look) { window.SetBackgroundColour(behind(l)) }
	h.tray(come)
	if measure != nil {
		measure(app, window)
	}
	if err := app.Run(); err != nil {
		log.Fatal(err)
	}
}

// behind is what shows before the first picture is drawn.
func behind(l look.Look) application.RGBA {
	var r, g, b uint8
	if page := l.Colors["page"]; len(page) == 7 {
		hex := func(s string) uint8 {
			const digits = "0123456789abcdef"
			return uint8(strings.IndexByte(digits, s[0])<<4 | strings.IndexByte(digits, s[1]))
		}
		r, g, b = hex(page[1:]), hex(page[3:]), hex(page[5:])
	} else {
		r, g, b = 255, 255, 255
	}
	return application.NewRGB(r, g, b)
}

var wrapped = regexp.MustCompile(`^hilltop:/*(https?):/+`)

// linkIn finds an invitation among the words Hilltop was started with. The
// join page wraps it in hilltop: so that this app gets it and not a browser.
// Some launchers tidy that into hilltop:///https:/ on the way.
func linkIn(args []string) string {
	for _, a := range args {
		a = wrapped.ReplaceAllString(a, "$1://")
		if u, err := url.Parse(a); err == nil && (u.Scheme == "https" || u.Scheme == "http") && strings.Contains(u.Path, "/join") {
			return a
		}
	}
	return ""
}
