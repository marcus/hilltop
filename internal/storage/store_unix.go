//go:build !windows

package storage

import (
	"errors"
	"io/fs"
	"os"
	"syscall"
)

// So that a pipe in place of a file is refused instead of waited for.
const nonblock = syscall.O_NONBLOCK

// private says that nobody else on this computer may open it.
func private(st fs.FileInfo) bool { return st.Mode().Perm()&0077 == 0 }

// openReal opens the file itself and never one that a link at this path leads to.
func openReal(path string, flag int, perm fs.FileMode) (*os.File, error) {
	return os.OpenFile(path, flag|syscall.O_NOFOLLOW, perm)
}

// lock takes the file for this process or fails at once.
func lock(f *os.File) error { return syscall.Flock(int(f.Fd()), syscall.LOCK_EX|syscall.LOCK_NB) }
func unlock(f *os.File)     { syscall.Flock(int(f.Fd()), syscall.LOCK_UN) }

// syncDir makes a rename in the folder last through a power cut.
func syncDir(path string) error {
	d, err := os.Open(path)
	if err != nil {
		return errors.New("cannot open state directory for sync")
	}
	defer d.Close()
	if err := d.Sync(); err != nil {
		return errors.New("cannot sync state directory")
	}
	return nil
}
