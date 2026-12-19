package client

import "golang.org/x/sys/unix"

func quarantine(path string) string {
	b := make([]byte, 200)
	n, err := unix.Getxattr(path, "com.apple.quarantine", b)
	if err != nil {
		return ""
	}
	return string(b[:n])
}
