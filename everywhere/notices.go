package main

import (
	"regexp"
	"strings"
	"sync"

	"github.com/wailsapp/wails/v3/pkg/application"
	"github.com/wailsapp/wails/v3/pkg/services/notifications"
)

// Where a notification leads: a chat, or a thread in it.
type place struct {
	Chat   string `json:"chat"`
	Thread string `json:"thread,omitempty"`
}

const reply = "reply"

// Where the package puts it. Wails names no icon, and Omarchy may then show an H.
const installedIcon = "/usr/share/icons/hicolor/512x512/apps/" + appID + ".png"

// Set once the service is running, because it starts with what it had last time.
var offerReply = sync.OnceFunc(func() {
	notifications.New().RegisterNotificationCategory(notifications.NotificationCategory{ID: reply, Actions: []notifications.NotificationAction{{ID: reply, Title: "Reply"}}})
})

// notices sets up notifications. One that is pressed opens what it's about,
// with the keyboard in the message box there. Reply is the same with a name on
// it: the notification services on Linux have no field to write in.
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
		h.send("open", place{r.Response.ID, thread})
		h.come()
	})
	s := application.NewService(n)
	return &s
}

// Notify shows a chat's latest words. A chat has at most one notification.
func (h *Hilltop) Notify(chat, thread, title, text, sound string) error {
	if !notifies {
		return nil
	}
	offerReply()
	h.mu.Lock()
	h.posted[chat] = true
	h.mu.Unlock()
	err := notifications.New().SendNotificationWithActions(notifications.NotificationOptions{
		ID: chat, Title: title, Body: plain(text), CategoryID: reply, Data: map[string]any{"thread": thread},
		Attachments: []notifications.NotificationAttachment{{ID: "icon", Path: installedIcon}},
	})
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

// withdrawAll is for quitting. Nobody would be there to answer a press.
func (h *Hilltop) withdrawAll() {
	h.mu.Lock()
	posted := h.posted
	h.posted = map[string]bool{}
	h.mu.Unlock()
	for chat := range posted {
		notifications.New().RemoveNotification(chat)
	}
}

var (
	markup = regexp.MustCompile(`<[/a-zA-Z]|&#?\w+;`)
	escape = strings.NewReplacer("&", "&amp;", "<", "&lt;", ">", "&gt;")
)

// plain is what people wrote, for a service that reads the body as markup.
// Escaping alone doesn't do on Omarchy. Its service takes escapes off up to
// three times and then lets bold and links through, so a link could say one
// address and open another. A joiner, which has no width, keeps them words.
func plain(text string) string {
	return escape.Replace(markup.ReplaceAllStringFunc(text, func(m string) string { return m[:1] + "\u2060" + m[1:] }))
}
