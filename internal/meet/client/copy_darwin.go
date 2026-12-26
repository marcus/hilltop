package client

import (
	"os"

	"golang.org/x/sys/unix"
)

// copyFile makes a new file with what is in another, and never writes over
// one. On a Mac's own disks it takes no time and no room until either changes.
func copyFile(to, from string) error {
	switch err := unix.Clonefile(from, to, 0); err {
	case nil:
		// It came with everything about the original, such as being locked.
		unix.Chflags(to, 0)
		return os.Chmod(to, 0600)
	case unix.EEXIST:
		return os.ErrExist
	}
	return copyBytes(to, from)
}
