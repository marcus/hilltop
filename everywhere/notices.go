package main

import (
	"html"

	"github.com/wailsapp/wails/v3/pkg/application"
	"github.com/wailsapp/wails/v3/pkg/services/notifications"
)

// notices sets up notifications. One that is pressed opens its chat.
func (h *Hilltop) notices() *application.Service {
	h.posted = map[string]bool{}
	if !notifies {
		return nil
	}
	n := notifications.New()
	n.OnNotificationResponse(func(r notifications.NotificationResult) {
		if r.Error != nil || r.Response.ActionIdentifier != notifications.DefaultActionIdentifier {
			return
		}
		h.come()
		h.send("open", r.Response.ID)
	})
	s := application.NewService(n)
	return &s
}

// Notify shows a chat's latest words. A chat has at most one notification.
func (h *Hilltop) Notify(chat, title, text, sound string) error {
	if !notifies {
		return nil
	}
	h.mu.Lock()
	h.posted[chat] = true
	h.mu.Unlock()
	// The server reads the body as markup. What people write is only words.
	err := notifications.New().SendNotification(notifications.NotificationOptions{ID: chat, Title: title, Body: html.EscapeString(text)})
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
	if !had {
		return nil
	}
	return notifications.New().RemoveNotification(chat)
}
