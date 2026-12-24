//go:build !server

package main

import "github.com/wailsapp/wails/v3/pkg/application"

const notifies = true

// tray keeps Hilltop in the bar while its window is closed.
func (h *Hilltop) tray(come func()) {
	menu := h.app.NewMenu()
	menu.Add("Open Hilltop").OnClick(func(*application.Context) { come() })
	menu.AddSeparator()
	menu.Add("Quit Hilltop").OnClick(func(*application.Context) { h.leaving.Store(true); h.app.Quit() })
	t := h.app.SystemTray.New()
	t.SetIcon(icon).SetMenu(menu).OnClick(come)
	t.SetTooltip("Hilltop")
}
