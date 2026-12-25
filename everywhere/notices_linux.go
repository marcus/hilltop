//go:build !server

package main

import (
	"regexp"
	"strings"
	"sync"

	"github.com/wailsapp/wails/v3/pkg/services/notifications"
)

// Where the package puts it. Wails names no icon, and Omarchy may then show an H.
const installedIcon = "/usr/share/icons/hicolor/512x512/apps/" + appID + ".png"

// Set once the service is running, because it starts with what it had last time.
var offerReply = sync.OnceFunc(func() {
	notifications.New().RegisterNotificationCategory(notifications.NotificationCategory{ID: reply, Actions: []notifications.NotificationAction{{ID: reply, Title: "Reply"}}})
})

// post offers Reply, which opens the chat: the notification services on Linux
// have no field to write in.
func post(chat, thread, title, text string) error {
	offerReply()
	return notifications.New().SendNotificationWithActions(notifications.NotificationOptions{
		ID: chat, Title: title, Body: plain(text), CategoryID: reply, Data: map[string]any{"thread": thread},
		Attachments: []notifications.NotificationAttachment{{ID: "icon", Path: installedIcon}},
	})
}

func takeAway(chat string) error { return notifications.New().RemoveNotification(chat) }

func prepareNotices() {}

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
