package client

import (
	"io"
	"os"
	"path/filepath"

	"golang.org/x/sys/windows"
)

// Windows keeps everyone else from reading what is locked, so the lock is on a
// byte far past the end, and what a listener leaves in its file can be read.
func pastEnd() *windows.Overlapped { return &windows.Overlapped{OffsetHigh: 1} }

// holdListener opens a listener's file and holds it until it is closed. Several
// can hold it at once.
func holdListener(path string) *os.File {
	if path == "" || os.MkdirAll(filepath.Dir(path), 0700) != nil {
		return nil
	}
	f, err := os.OpenFile(path, os.O_RDWR|os.O_CREATE, 0600)
	if err != nil {
		return nil
	}
	if windows.LockFileEx(windows.Handle(f.Fd()), 0, 0, 1, 0, pastEnd()) != nil {
		f.Close()
		return nil
	}
	return f
}

// askListener says whether anyone holds a listener's file, and what the last one
// left in it.
func askListener(path string) (held bool, left string, known bool) {
	f, err := os.Open(path)
	if err != nil {
		return
	}
	defer f.Close()
	at := windows.Handle(f.Fd())
	switch err := windows.LockFileEx(at, windows.LOCKFILE_EXCLUSIVE_LOCK|windows.LOCKFILE_FAIL_IMMEDIATELY, 0, 1, 0, pastEnd()); err {
	case nil:
		// Closing lets go of it too, but not always at once.
		defer windows.UnlockFileEx(at, 0, 1, 0, pastEnd())
		b, _ := io.ReadAll(io.LimitReader(f, 32))
		return false, string(b), true
	case windows.ERROR_LOCK_VIOLATION:
		return true, "", true
	}
	return
}
