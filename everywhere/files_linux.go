//go:build !server

package main

// #cgo pkg-config: gtk4
// #include <stdlib.h>
// #include "files_linux.h"
import "C"

import (
	"os"
	"os/exec"
	"path/filepath"
	"sync"
	"time"
	"unsafe"

	"github.com/wailsapp/wails/v3/pkg/application"
)

// The clipboard, dragging and other apps. files_linux.c talks to GTK, always on its own thread.

var (
	hands   *Hilltop
	pastes  = map[C.guint]chan []string{}
	offered = map[C.guint]func() string{}
	held    C.guint // what the pointer is on, until it is dragged away
	count   C.guint
	handsMu sync.Mutex
)

func takeAndGive(h *Hilltop, window *application.WebviewWindow) {
	hands = h
	application.InvokeSync(func() { C.files_take_and_give((*C.GtkWidget)(window.NativeWindow())) })
}

// Place is somewhere in the window that files are dragged over or dropped on.
type Place struct {
	In    bool     `json:"in"`
	X     float64  `json:"x"`
	Y     float64  `json:"y"`
	Paths []string `json:"paths,omitempty"`
}

var lastOver Place

//export filesOver
func filesOver(in C.int, x, y C.double) {
	p := Place{In: in != 0, X: float64(x), Y: float64(y)}
	if p.In && lastOver.In && abs(p.X-lastOver.X) < 4 && abs(p.Y-lastOver.Y) < 4 {
		return
	}
	lastOver = p
	hands.send("over", p)
}

func abs(x float64) float64 { return max(x, -x) }

//export filesCame
func filesCame(id C.guint, paths **C.char, n C.int, x, y C.double) {
	all := []string{}
	for _, p := range unsafe.Slice(paths, int(n)) {
		if path := C.GoString(p); path != "" {
			all = append(all, path)
		}
	}
	if id == 0 {
		lastOver = Place{}
		hands.send("dropped", Place{In: true, X: float64(x), Y: float64(y), Paths: all})
		return
	}
	handsMu.Lock()
	to := pastes[id]
	delete(pastes, id)
	handsMu.Unlock()
	if to != nil {
		to <- all
	}
}

//export landed
func landed(png unsafe.Pointer, n C.int) *C.char { return C.CString(land(C.GoBytes(png, n))) }

func pasted() []string {
	came := make(chan []string, 1)
	handsMu.Lock()
	count++
	id := count
	pastes[id] = came
	handsMu.Unlock()
	application.InvokeAsync(func() { C.files_paste(id) })
	select {
	case all := <-came:
		return all
	case <-time.After(30 * time.Second): // whoever has it doesn't answer
		handsMu.Lock()
		delete(pastes, id)
		handsMu.Unlock()
		return nil
	}
}

func copyFile(path string, png []byte) bool {
	application.InvokeSync(func() {
		p := C.CString(path)
		defer C.free(unsafe.Pointer(p))
		var first unsafe.Pointer
		if len(png) > 0 {
			first = unsafe.Pointer(&png[0])
		}
		C.files_copy(p, first, C.gsize(len(png)))
	})
	return true
}

func grip(name, small string, file func() string) {
	handsMu.Lock()
	id := C.guint(0)
	delete(offered, held)
	if file != nil {
		count++
		id = count
		offered[id] = sync.OnceValue(file) // whoever it's dropped on may ask twice
	}
	held = id
	handsMu.Unlock()
	application.InvokeAsync(func() {
		p, n := C.CString(small), C.CString(name)
		defer C.free(unsafe.Pointer(p))
		defer C.free(unsafe.Pointer(n))
		C.files_grip(id, p, n)
	})
}

//export fileLeaves
func fileLeaves() {
	handsMu.Lock()
	held = 0
	handsMu.Unlock()
	hands.send("leaves", nil)
}

//export fileWanted
func fileWanted(id C.guint, task unsafe.Pointer) {
	handsMu.Lock()
	file := offered[id]
	handsMu.Unlock()
	go func() {
		path := ""
		if file != nil {
			path = file()
		}
		application.InvokeAsync(func() {
			p := C.CString(path)
			defer C.free(unsafe.Pointer(p))
			C.files_dropped_here(C.gpointer(task), p)
		})
	}()
}

func open(_ *Hilltop, path string) error {
	c := exec.Command("xdg-open", path)
	if err := c.Start(); err != nil {
		return err
	}
	// Some of them stay until what they opened is closed.
	ended := make(chan error, 1)
	go func() { ended <- c.Wait() }()
	select {
	case err := <-ended:
		return err
	case <-time.After(3 * time.Second):
		return nil
	}
}

func downloads() string {
	home, _ := os.UserHomeDir()
	C.g_reload_user_special_dirs_cache()
	if dir := C.g_get_user_special_dir(C.G_USER_DIRECTORY_DOWNLOAD); dir != nil && C.GoString(dir) != home {
		return C.GoString(dir)
	}
	return filepath.Join(home, "Downloads")
}
