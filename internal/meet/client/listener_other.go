//go:build !unix

package client

import "os"

// Nothing here can say whether an agent has a listener.
func holdListener(string) *os.File { return nil }

func askListener(string) (held bool, left string, known bool) { return }
