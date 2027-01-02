package main

import (
	"runtime"
	"strings"

	"github.com/wailsapp/wails/v3/pkg/application"
	"github.com/wailsapp/wails/v3/pkg/services/notifications"
)

// Where a notification leads: a chat, or a thread in it. Seen is the last
// message it showed there, so words written in it can answer a question.
type place struct {
	Chat   string `json:"chat"`
	Thread string `json:"thread,omitempty"`
	Seen   string `json:"seen,omitempty"`
}

func (p place) data() map[string]any { return map[string]any{"thread": p.Thread, "seen": p.Seen} }

const reply = "reply"

// press is what someone did with a notification.
type press struct {
	place
	Text string `json:"text,omitempty"` // what they wrote in it, where there is a field for that
}

// notices sets up notifications. One that is pressed opens what it's about,
// with the keyboard in the message box there. Words written in one are sent,
// and the window stays where it is.
func (h *Hilltop) notices() *application.Service {
	h.posted = map[string]bool{}
	if !notifies {
		return nil
	}
	n := notifications.New()
	n.OnNotificationResponse(func(r notifications.NotificationResult) {
		if pressed := r.Response.ActionIdentifier; r.Error != nil || pressed != reply && pressed != notifications.DefaultActionIdentifier {
			return
		}
		thread, _ := r.Response.UserInfo["thread"].(string)
		seen, _ := r.Response.UserInfo["seen"].(string)
		p := press{place{r.Response.ID, thread, seen}, strings.TrimSpace(r.Response.UserText)}
		h.mu.Lock()
		if h.traySince.Load() != 0 {
			h.toTray()
		} // give an inline reply time to send
		h.presses = append(h.presses, p)
		h.mu.Unlock()
		h.send("pressed", nil)
		if p.Text == "" {
			h.come()
		}
	})
	s := application.NewService(n)
	return &s
}

// Pressed hands over what was pressed, once. On Windows that can be what
// started Hilltop, before there are screens to hear it.
func (h *Hilltop) Pressed() []press {
	h.mu.Lock()
	defer h.mu.Unlock()
	all := h.presses
	h.presses = nil
	return append([]press{}, all...)
}

// Notify shows a chat's latest words. A chat has at most one notification.
func (h *Hilltop) Notify(chat, thread, title, text, sound, seen string) error {
	if !notifies {
		return nil
	}
	h.mu.Lock()
	h.posted[chat] = true
	h.mu.Unlock()
	err := post(place{chat, thread, seen}, title, text)
	if err == nil && sound != "" && !silenced() {
		h.Play(sound)
	}
	return err
}

// Withdraw takes a chat's notification away once it has been read, here or on
// another device.
func (h *Hilltop) Withdraw(chat string) error {
	h.mu.Lock()
	had := h.posted[chat]
	delete(h.posted, chat)
	h.mu.Unlock()
	if !had && runtime.GOOS != "windows" { // there it can be from before the computer was restarted
		return nil
	}
	return takeAway(chat)
}

// withdrawAll is for quitting. Nobody would be there to answer a press.
func (h *Hilltop) withdrawAll() {
	h.mu.Lock()
	posted := h.posted
	h.posted = map[string]bool{}
	h.mu.Unlock()
	for chat := range posted {
		takeAway(chat)
	}
}
