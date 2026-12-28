package main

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
