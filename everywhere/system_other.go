//go:build (!linux && !windows) || server

package main

import "github.com/wailsapp/wails/v3/pkg/application"

// Hilltop is for Linux and Windows here. Elsewhere this is a window to work on the screens in.
const notifies = false

func (h *Hilltop) tray(func()) { h.leaving.Store(true) }

func inFront(*application.WebviewWindow, func(bool)) bool { return true }

func post(chat, thread, title, text string) error { return nil }
func takeAway(chat string) error                  { return nil }
func prepareNotices()                             {}

func systemDark() bool                       { return false }
func dress(*application.WebviewWindow, bool) {}

func byInstaller([]string) bool { return false }
