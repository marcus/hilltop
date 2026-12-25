//go:build (!linux && !windows) || server

package main

func (h *Hilltop) Play(sound string) {}

func silenced() bool { return false }
