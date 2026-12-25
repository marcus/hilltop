package look

import (
	"context"
	"os"
	"syscall"
)

// observe says when something in the folder was replaced or written, or came or
// went in one of the others, which may not be there. A theme is changed by
// moving a whole new folder into place.
func observe(ctx context.Context, dir string, others ...string) (<-chan struct{}, error) {
	fd, err := syscall.InotifyInit1(syscall.IN_CLOEXEC | syscall.IN_NONBLOCK)
	if err != nil {
		return nil, err
	}
	f := os.NewFile(uintptr(fd), "theme changes")
	if _, err := syscall.InotifyAddWatch(fd, dir, syscall.IN_MOVED_TO|syscall.IN_CLOSE_WRITE); err != nil {
		f.Close()
		return nil, err
	}
	for _, o := range others {
		syscall.InotifyAddWatch(fd, o, syscall.IN_MOVED_TO|syscall.IN_CLOSE_WRITE|syscall.IN_DELETE)
	}
	context.AfterFunc(ctx, func() { f.Close() })
	stirred := make(chan struct{}, 1)
	go func() {
		defer close(stirred)
		buffer := make([]byte, 16384)
		for {
			if _, err := f.Read(buffer); err != nil {
				return
			}
			select {
			case stirred <- struct{}{}:
			default:
			}
		}
	}()
	return stirred, nil
}
