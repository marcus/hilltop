package main

import "github.com/marcus/hilltop/everywhere/shared"

var land = shared.Land
var outbox = shared.Outbox

// Place is somewhere in the window that files are dragged over or dropped on.
type Place struct {
	In    bool     `json:"in"`
	X     float64  `json:"x"`
	Y     float64  `json:"y"`
	Paths []string `json:"paths,omitempty"`
}

// PastedFiles gives the files on the clipboard. If there are none, and pictures
// is set, a picture that is there comes as a file.
func (h *Hilltop) PastedFiles(pictures bool) []string { return pastedFiles(pictures) }

// ChoosePicture opens it for one picture.
func (h *Hilltop) ChoosePicture() []string {
	ask := h.app.Dialog.OpenFile().SetTitle("Choose Picture").CanChooseFiles(true).AddFilter("Pictures", "*.jpg;*.jpeg;*.png;*.webp;*.gif")
	if all := h.app.Window.GetAll(); len(all) > 0 {
		ask.AttachToWindow(all[0])
	}
	if chosen, _ := ask.PromptForSingleSelection(); chosen != "" {
		return []string{chosen}
	}
	return nil
}

// Choose opens the file browser. Nothing chosen gives nothing.
func (h *Hilltop) Choose() []string {
	ask := h.app.Dialog.OpenFile().SetTitle("Attach Files").CanChooseFiles(true)
	if all := h.app.Window.GetAll(); len(all) > 0 {
		ask.AttachToWindow(all[0])
	}
	chosen, _ := ask.PromptForMultipleSelection()
	return chosen
}
