//go:build !server

package main

// #cgo pkg-config: gtk4
// #include <gtk/gtk.h>
// extern void frontChanged(GtkWindow*);
// static void changed(GObject* window, GParamSpec* what, gpointer nothing) { frontChanged(GTK_WINDOW(window)); }
// // WebKit has a text view out of sight that tells it what keys mean. For the
// // Menu key it would open a menu of its own, over the one the page opens.
// static void no_menu_of_its_own(GtkWidget* in) {
//   if (GTK_IS_TEXT_VIEW(in)) gtk_widget_action_set_enabled(in, "menu.popup", FALSE);
//   for (GtkWidget* w = gtk_widget_get_first_child(in); w; w = gtk_widget_get_next_sibling(w)) no_menu_of_its_own(w);
// }
// static void watch_front(void* window) { g_signal_connect(window, "notify::is-active", G_CALLBACK(changed), NULL); no_menu_of_its_own(GTK_WIDGET(window)); }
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
	menu.Add("Quit Hilltop").OnClick(func(*application.Context) { h.Quit() })
	t := h.app.SystemTray.New()
	t.SetIcon(icon).SetMenu(menu).OnClick(come)
	t.SetLabel("Hilltop")
}

// Hyprland draws no title bar, and GTK draws the one elsewhere.
func dress(*application.WebviewWindow, bool) {}
func systemDark() bool                       { return false }

func byInstaller([]string) bool { return false }
