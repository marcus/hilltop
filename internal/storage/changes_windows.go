package storage

import (
	"context"
	"os"

	"golang.org/x/sys/windows"
)

func observeDirectory(ctx context.Context, path string, changed, done func()) error {
	watch, err := windows.FindFirstChangeNotification(path, false, windows.FILE_NOTIFY_CHANGE_FILE_NAME|windows.FILE_NOTIFY_CHANGE_LAST_WRITE)
	if err != nil {
		return err
	}
	over, err := windows.CreateEvent(nil, 1, 0, nil)
	if err != nil {
		windows.FindCloseChangeNotification(watch)
		return err
	}
	stop := context.AfterFunc(ctx, func() { windows.SetEvent(over) })
	go func() {
		defer done()
		defer func() {
			if stop() { // otherwise it is being set, or has been, and stays open
				windows.CloseHandle(over)
			}
			windows.FindCloseChangeNotification(watch)
		}()
		for {
			which, err := windows.WaitForMultipleObjects([]windows.Handle{over, watch}, false, windows.INFINITE)
			if err != nil || which != windows.WAIT_OBJECT_0+1 || windows.FindNextChangeNotification(watch) != nil {
				return
			}
			if _, err := os.Stat(path); err != nil {
				return
			}
			changed()
		}
	}()
	return nil
}
