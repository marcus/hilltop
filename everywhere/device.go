package main

import (
	"context"
	"encoding/json"

	command "github.com/marcus/hilltop/internal/meet/embed"
)

// Device is how this computer is listed on your other devices.
type Device struct {
	Name string `json:"name"`
	Kind string `json:"kind"`
}

// Device says what this computer is called.
func (h *Hilltop) Device() Device {
	name := deviceName()
	if name == "" {
		name = "Computer"
	}
	return Device{Name: name, Kind: deviceKind}
}

// Wait is Run for a command that waits for another device. The screens can
// cancel the call, and the command then stops.
func (h *Hilltop) Wait(ctx context.Context, args []string, input string) json.RawMessage {
	return answer(command.RunUntil(ctx, append([]string{"--json"}, args...), input))
}
