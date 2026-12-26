//go:build !darwin

package client

// copyFile makes a new file with what is in another, and never writes over
// one. Linux shares what is on the disk where it can.
func copyFile(to, from string) error { return copyBytes(to, from) }
