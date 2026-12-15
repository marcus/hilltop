package storage

import (
	"context"
	"os"
	"syscall"
)

func observeDirectory(ctx context.Context, path string, changed, done func()) error {
	dir, err := os.Open(path)
	if err != nil {
		return err
	}
	r, w, err := os.Pipe()
	if err != nil {
		dir.Close()
		return err
	}
	k, err := syscall.Kqueue()
	cleanup := func() {
		dir.Close()
		r.Close()
		w.Close()
		if k >= 0 {
			syscall.Close(k)
		}
	}
	if err != nil {
		cleanup()
		return err
	}
	syscall.CloseOnExec(k)
	filters := []syscall.Kevent_t{
		{Ident: uint64(dir.Fd()), Filter: syscall.EVFILT_VNODE, Flags: syscall.EV_ADD | syscall.EV_CLEAR, Fflags: syscall.NOTE_WRITE | syscall.NOTE_DELETE | syscall.NOTE_RENAME},
		{Ident: uint64(r.Fd()), Filter: syscall.EVFILT_READ, Flags: syscall.EV_ADD},
	}
	if _, err = syscall.Kevent(k, filters, nil, nil); err != nil {
		cleanup()
		return err
	}
	go func() {
		defer done()
		defer cleanup()
		stop := context.AfterFunc(ctx, func() { w.Close() })
		defer stop()
		events := make([]syscall.Kevent_t, 1)
		for {
			n, err := syscall.Kevent(k, nil, events, nil)
			if err == syscall.EINTR {
				continue
			}
			if err != nil || n == 0 || events[0].Filter == syscall.EVFILT_READ || events[0].Fflags&(syscall.NOTE_DELETE|syscall.NOTE_RENAME) != 0 {
				return
			}
			changed()
		}
	}()
	return nil
}
