//go:build !server

package main

import (
	"bytes"
	"encoding/base64"
	"encoding/json"
	"encoding/xml"
	"os"
	"path/filepath"
	"sync"
	"unsafe"

	"github.com/wailsapp/wails/v3/pkg/services/notifications"
	"golang.org/x/sys/windows"
	"golang.org/x/sys/windows/registry"
)

// Wails hears what is pressed. Showing and taking away are here, because it
// can't show most emoji (its issue 6637) and can't take a notification away.

const (
	noticeApp   = "Hilltop" // Wails registers it by the name of the app
	noticeGroup = "chats"
	manager     = "Windows.UI.Notifications.ToastNotificationManager"
)

func guid(text string) *windows.GUID {
	g, err := windows.GUIDFromString("{" + text + "}")
	if err != nil {
		panic(err)
	}
	return &g
}

var (
	xmlDocument      = guid("f7f3a506-1e87-42d6-bcfb-b8c809fa5494")
	xmlLoads         = guid("6cd0e74e-ee65-4489-9ebf-ca43e87ba637")
	makesNotices     = guid("04124b20-82c6-4229-b109-fd9ed4662b53")
	hasTag           = guid("9dfb9fd1-143a-490e-90bf-b9fba7132de7")
	managerShows     = guid("50ac103f-d235-4598-bbef-98fe4d1a3ad4")
	managerRemembers = guid("7ab93c52-0e48-4750-ba9d-1a4113981847")
	managerDefault   = guid("d6f5f569-d40d-407c-8989-88cab42cfd14")
	knowsMode        = guid("3efcb176-6cc1-56dc-973b-251f7aacb1c5")
)

var ready = sync.OnceFunc(func() {
	var cookie uintptr
	keepApartment.Call(uintptr(unsafe.Pointer(&cookie)))
})

func factory(class string, side *windows.GUID) (*com, error) {
	ready()
	name := words(class)
	defer deleteString.Call(name)
	var out *com
	r, _, _ := getFactory.Call(name, uintptr(unsafe.Pointer(side)), uintptr(unsafe.Pointer(&out)))
	return out, failed(r)
}

// prepareNotices gives them Hilltop's icon. Pressing one while Hilltop isn't
// running starts it, with no words that could be taken for a file.
func prepareNotices() {
	picture := filepath.Join(filepath.Dir(outbox()), "icon.png")
	if os.MkdirAll(filepath.Dir(picture), 0700) != nil || os.WriteFile(picture, icon, 0600) != nil {
		return
	}
	app, err := registry.OpenKey(registry.CURRENT_USER, `Software\Classes\AppUserModelId\`+noticeApp, registry.QUERY_VALUE|registry.SET_VALUE)
	if err != nil {
		return
	}
	defer app.Close()
	app.SetStringValue("IconUri", picture)
	class, _, err := app.GetStringValue("CustomActivator")
	exe, wrong := os.Executable()
	if err != nil || wrong != nil {
		return
	}
	if start, err := registry.OpenKey(registry.CURRENT_USER, `Software\Classes\CLSID\`+class+`\LocalServer32`, registry.SET_VALUE); err == nil {
		start.SetStringValue("", `"`+exe+`"`)
		start.Close()
	}
}

type toast struct {
	XMLName  xml.Name `xml:"toast"`
	Launch   string   `xml:"launch,attr"`
	Template string   `xml:"-"`
	Binding  struct {
		Template string   `xml:"template,attr"`
		Text     []string `xml:"text"`
	} `xml:"visual>binding"`
	Input struct {
		ID    string `xml:"id,attr"`
		Type  string `xml:"type,attr"`
		Holds string `xml:"placeHolderContent,attr"`
	} `xml:"actions>input"`
	Action struct {
		Content   string `xml:"content,attr"`
		Arguments string `xml:"arguments,attr"`
		Kind      string `xml:"activationType,attr"`
		Input     string `xml:"hint-inputId,attr"`
	} `xml:"actions>action"`
	Audio struct {
		Silent bool `xml:"silent,attr"`
	} `xml:"audio"`
}

// pressing is what Wails wants to read when it's pressed.
func pressing(action, chat, thread string) string {
	b, _ := json.Marshal(notifications.NotificationPayload{Action: action, Options: notifications.NotificationOptions{ID: chat, Title: noticeApp, Data: map[string]any{"thread": thread}}})
	return base64.StdEncoding.EncodeToString(b)
}

func post(chat, thread, title, text string) error {
	var t toast
	t.Launch = pressing(notifications.DefaultActionIdentifier, chat, thread)
	t.Binding.Template, t.Binding.Text = "ToastGeneric", []string{title, text}
	t.Input.ID, t.Input.Type, t.Input.Holds = "userText", "text", "Reply"
	t.Action.Content, t.Action.Arguments, t.Action.Kind, t.Action.Input = "Send", pressing(reply, chat, thread), "background", "userText"
	t.Audio.Silent = true // Hilltop plays its own
	var doc bytes.Buffer
	if err := xml.NewEncoder(&doc).Encode(t); err != nil {
		return err
	}
	return show(doc.String(), chat)
}

func show(doc, chat string) error {
	ready()
	class := words("Windows.Data.Xml.Dom.XmlDocument")
	defer deleteString.Call(class)
	var page *com
	if r, _, _ := activate.Call(class, uintptr(unsafe.Pointer(&page))); failed(r) != nil {
		return failed(r)
	}
	defer page.release()
	loads, err := page.as(xmlLoads)
	if err != nil {
		return err
	}
	defer loads.release()
	written := words(doc)
	defer deleteString.Call(written)
	if err := loads.call(6, written); err != nil {
		return err
	}
	document, err := page.as(xmlDocument)
	if err != nil {
		return err
	}
	defer document.release()
	makes, err := factory("Windows.UI.Notifications.ToastNotification", makesNotices)
	if err != nil {
		return err
	}
	defer makes.release()
	notice, err := makes.get(6, uintptr(unsafe.Pointer(document)))
	if err != nil {
		return err
	}
	defer notice.release()
	tagged, err := notice.as(hasTag)
	if err != nil {
		return err
	}
	defer tagged.release()
	tag, group := words(chat), words(noticeGroup)
	defer deleteString.Call(tag)
	defer deleteString.Call(group)
	tagged.call(6, tag)
	tagged.call(8, group)
	shows, err := notifier()
	if err != nil {
		return err
	}
	defer shows.release()
	return shows.call(6, uintptr(unsafe.Pointer(notice)))
}

func notifier() (*com, error) {
	m, err := factory(manager, managerShows)
	if err != nil {
		return nil, err
	}
	defer m.release()
	app := words(noticeApp)
	defer deleteString.Call(app)
	return m.get(7, app)
}

func takeAway(chat string) error {
	shown, err := shown()
	if err != nil {
		return err
	}
	defer shown.release()
	tag, group, app := words(chat), words(noticeGroup), words(noticeApp)
	defer deleteString.Call(tag)
	defer deleteString.Call(group)
	defer deleteString.Call(app)
	return shown.call(8, tag, group, app)
}

// takeAllAway is for when Hilltop is uninstalled. They would open nothing.
func takeAllAway() error {
	shown, err := shown()
	if err != nil {
		return err
	}
	defer shown.release()
	app := words(noticeApp)
	defer deleteString.Call(app)
	return shown.call(12, app)
}

// shown is the list Windows keeps of notifications nobody has dealt with.
func shown() (*com, error) {
	m, err := factory(manager, managerRemembers)
	if err != nil {
		return nil, err
	}
	defer m.release()
	return m.get(6)
}

// silenced is true while Windows has been told not to disturb, or not to show
// notifications from Hilltop. The sound is held back with them.
func silenced() bool {
	if shows, err := notifier(); err == nil {
		defer shows.release()
		var off int32
		if shows.call(8, uintptr(unsafe.Pointer(&off))) == nil && off != 0 {
			return true
		}
	}
	m, err := factory(manager, managerDefault)
	if err != nil {
		return false
	}
	defer m.release()
	mine, err := m.get(6)
	if err != nil {
		return false
	}
	defer mine.release()
	mode, err := mine.as(knowsMode) // Windows 11
	if err != nil {
		return false
	}
	defer mode.release()
	var now int32
	return mode.call(6, uintptr(unsafe.Pointer(&now))) == nil && now != 0
}
