//go:build (!linux && !windows) || server

package main

import (
	"os"
	"path/filepath"

	"github.com/wailsapp/wails/v3/pkg/application"
)

// A page with no window opens and saves files, and takes what is chosen.

func takeAndGive(*Hilltop, *application.WebviewWindow) {}
func pastedFiles(pictures bool) []string               { return nil }
func copyFile(string, []byte) bool                     { return false }
func drag(name, small string, file func() string)      {}
func openWith(h *Hilltop, path string) error           { return h.app.Browser.OpenFile(path) }

func downloads() string {
	home, _ := os.UserHomeDir()
	return filepath.Join(home, "Downloads")
}
