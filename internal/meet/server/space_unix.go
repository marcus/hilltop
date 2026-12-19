//go:build darwin || linux

package server

import "syscall"

// freeSpace is what an ordinary user can still write on a path's disk.
func freeSpace(path string) int64 {
	var st syscall.Statfs_t
	if syscall.Statfs(path, &st) != nil {
		return -1
	}
	return int64(st.Bavail) * int64(st.Bsize)
}
