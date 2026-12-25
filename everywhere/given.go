package main

import (
	"net/url"
	"os"
	"path/filepath"
	"slices"
	"strings"
)

// Files from another program, such as Open With in a file manager. They come
// the way an invitation does, among the words Hilltop is started with, also
// when it is running already. The screens ask which chat they are for.

// filesIn finds them. A file manager gives a whole path or a file: address, so
// a file can have any name and is still a file. Anything else is one only if it
// can't be an invitation or an option. After -- everything is a file.
func filesIn(args []string, from string) []string {
	files, all := []string{}, false
	for _, a := range args {
		path := a
		switch scheme, _, _ := strings.Cut(strings.ToLower(a), ":"); {
		case a == "--" && !all:
			all = true
			continue
		case a == "":
			continue
		case scheme == "file" && len(a) > len("file"):
			if u, err := url.Parse(a); err == nil && u.Path != "" {
				path = u.Path
			}
		case filepath.IsAbs(a):
		case !all && (a == inBar || scheme == "hilltop" || scheme == "http" || scheme == "https"):
			continue
		default:
			path = filepath.Join(from, a)
			if _, err := os.Stat(path); err != nil && !all && a[0] == '-' {
				continue // an option of a program around it
			}
		}
		files = append(files, path)
	}
	return files
}

// give keeps files until the screens take them. They may not be there yet.
func (h *Hilltop) give(files []string) {
	h.mu.Lock()
	h.given = append(h.given, files...)
	h.mu.Unlock()
	h.send("given", nil)
}

// Given hands over what came from other programs, once.
func (h *Hilltop) Given() []string {
	h.mu.Lock()
	defer h.mu.Unlock()
	files := h.given
	h.given = nil
	return append([]string{}, files...)
}

// staysInBar is true when it was started at login, with nothing to show.
func staysInBar(args []string, files []string) bool {
	return slices.Contains(args, inBar) && len(files) == 0
}
