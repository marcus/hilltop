//go:build measure

package main

import (
	"fmt"
	"os"
	"time"

	"github.com/wailsapp/wails/v3/pkg/application"
)

// A build with -tags measure runs the script named in HILLTOP_SCRIPT inside
// the real window and prints what it reports. See scripts/switching.js.
func init() {
	measure = func(app *application.App, window *application.WebviewWindow) {
		script, err := os.ReadFile(os.Getenv("HILLTOP_SCRIPT"))
		if err != nil {
			return
		}
		app.Event.On("measured", func(e *application.CustomEvent) { fmt.Println(e.Data) })
		go func() {
			time.Sleep(3 * time.Second)
			window.ExecJS(string(script))
		}()
	}
}
