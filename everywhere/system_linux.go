//go:build !server

package main

// #cgo pkg-config: gtk4
// #include <gtk/gtk.h>
// extern void frontChanged(GtkWindow*);
// static void changed(GObject* window, GParamSpec* what, gpointer nothing) { frontChanged(GTK_WINDOW(window)); }
// static void watch_front(void* window) { g_signal_connect(window, "notify::is-active", G_CALLBACK(changed), NULL); }
import "C"

import (
	"sync"

	"github.com/wailsapp/wails/v3/pkg/application"
)

const notifies = true

// Omarchy can put a title bar over a window. Wails gives a window without a
// frame no title, and GTK then shows the name of the application.
func init() { C.g_set_application_name(C.CString("Hilltop")) }

var fronts = make(chan bool, 16)

//export frontChanged
func frontChanged(window *C.GtkWindow) {
	select {
	case fronts <- C.gtk_window_is_active(window) != 0:
	default:
	}
}

var watching sync.Once

// inFront says whether the window has the keyboard, and tells of each change
// from then on. Wails has events for that, but on Linux the first one comes
// before anyone has seen the window.
func inFront(window *application.WebviewWindow, tell func(bool)) bool {
	watching.Do(func() {
		application.InvokeSync(func() { C.watch_front(window.NativeWindow()) })
		go func() {
			for front := range fronts {
				tell(front)
			}
		}()
	})
	return window.IsFocused()
}

// tray keeps Hilltop in the bar while its window is closed.
func (h *Hilltop) tray(come func()) {
	menu := h.app.NewMenu()
	menu.Add("Open Hilltop").OnClick(func(*application.Context) { come() })
	menu.AddSeparator()
	menu.Add("Quit Hilltop").OnClick(func(*application.Context) { h.leaving.Store(true); h.app.Quit() })
	t := h.app.SystemTray.New()
	t.SetIcon(icon).SetMenu(menu).OnClick(come)
	t.SetLabel("Hilltop")
}
