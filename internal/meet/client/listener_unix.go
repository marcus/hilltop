//go:build unix

package client

import (
	"io"
	"os"
	"path/filepath"
	"syscall"
)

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
	if syscall.Flock(int(f.Fd()), syscall.LOCK_SH) != nil {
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
	switch err := syscall.Flock(int(f.Fd()), syscall.LOCK_EX|syscall.LOCK_NB); err {
	case nil:
		b, _ := io.ReadAll(io.LimitReader(f, 32))
		return false, string(b), true
	case syscall.EWOULDBLOCK:
		return true, "", true
	}
	return
}
