package main

import (
	"os"
	"regexp"
	"strings"
)

const deviceKind = "linux"

var pretty = regexp.MustCompile(`(?m)^PRETTY_HOSTNAME="?([^"\n]*)"?$`)

// deviceName is the name its owner gave it, as in "Sam's Laptop", or else the
// one it has on the network.
func deviceName() string {
	if info, err := os.ReadFile("/etc/machine-info"); err == nil {
		if m := pretty.FindSubmatch(info); m != nil && len(m[1]) > 0 {
			return string(m[1])
		}
	}
	host, _ := os.Hostname()
	name, _, _ := strings.Cut(host, ".")
	return name
}
