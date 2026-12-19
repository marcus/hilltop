//go:build !darwin

package client

func quarantine(string) string { return "" }
