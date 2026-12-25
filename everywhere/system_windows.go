//go:build !server

package main

import (
	"sync"

	"github.com/wailsapp/wails/v3/pkg/application"
	"github.com/wailsapp/wails/v3/pkg/events"
	"github.com/wailsapp/wails/v3/pkg/w32"
	"golang.org/x/sys/windows"
)

// Only the program someone just started may bring a window forward. When
// Hilltop is running already, the new one lets that one do it.
func init() {
	windows.NewLazySystemDLL("user32.dll").NewProc("AllowSetForegroundWindow").Call(0xffffffff) // any program
}

const notifies = true

var watching sync.Once

// inFront says whether the window has the keyboard, and tells of each change
// from then on.
func inFront(window *application.WebviewWindow, tell func(bool)) bool {
	watching.Do(func() {
		for event, front := range map[events.WindowEventType]bool{events.Windows.WindowActive: true, events.Windows.WindowClickActive: true, events.Windows.WindowInactive: false} {
			window.OnWindowEvent(event, func(*application.WindowEvent) { tell(front) })
		}
	})
	return window.IsFocused()
}

// tray keeps Hilltop beside the clock while its window is closed.
func (h *Hilltop) tray(come func()) {
	menu := h.app.NewMenu()
	menu.Add("Open Hilltop").OnClick(func(*application.Context) { come() })
	menu.AddSeparator()
	menu.Add("Quit Hilltop").OnClick(func(*application.Context) { h.Quit() })
	t := h.app.SystemTray.New()
	t.SetIcon(icon).SetMenu(menu).OnClick(come)
	t.SetTooltip("Hilltop")
}

func systemDark() bool { return w32.IsCurrentlyDarkMode() }

// dress gives the title bar the side the page is on, which can be another one
// than the system's.
func dress(window *application.WebviewWindow, dark bool) {
	application.InvokeAsync(func() {
		if at := window.NativeWindow(); at != nil {
			w32.SetTheme(uintptr(at), dark)
		}
	})
}
