//go:build !linux || server

package main

func (h *Hilltop) Play(sound string) {}

func silenced() bool { return false }
