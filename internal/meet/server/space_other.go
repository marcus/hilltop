//go:build !darwin && !linux

package server

func freeSpace(string) int64 { return -1 }
