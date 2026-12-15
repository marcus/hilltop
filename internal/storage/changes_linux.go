package storage

import (
	"context"
	"os"
	"syscall"
)

func observeDirectory(ctx context.Context, path string, changed, done func()) error {
	fd, err := syscall.InotifyInit1(syscall.IN_CLOEXEC | syscall.IN_NONBLOCK)
	if err != nil {
		return err
	}
	f := os.NewFile(uintptr(fd), "profile changes")
	if _, err = syscall.InotifyAddWatch(fd, path, syscall.IN_MOVED_TO|syscall.IN_DELETE|syscall.IN_DELETE_SELF|syscall.IN_MOVE_SELF); err != nil {
		f.Close()
		return err
	}
	go func() {
		defer done()
		defer f.Close()
		stop := context.AfterFunc(ctx, func() { f.Close() })
		defer stop()
		buffer := make([]byte, 16384)
		for {
			if _, e := f.Read(buffer); e != nil {
				return
			}
			if _, e := os.Stat(path); e != nil {
				return
			}
			changed()
		}
	}()
	return nil
}
