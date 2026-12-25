package server

import "golang.org/x/sys/windows"

func freeSpace(path string) int64 {
	var free uint64
	if at, err := windows.UTF16PtrFromString(path); err != nil || windows.GetDiskFreeSpaceEx(at, &free, nil, nil) != nil {
		return -1
	}
	return int64(free)
}
