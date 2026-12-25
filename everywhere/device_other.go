//go:build !linux

package main

import (
	"os"
	"runtime"
	"strings"
)

var deviceKind = map[string]string{"windows": "windows", "darwin": "mac"}[runtime.GOOS]

func deviceName() string {
	host, _ := os.Hostname()
	name, _, _ := strings.Cut(host, ".")
	return name
}
