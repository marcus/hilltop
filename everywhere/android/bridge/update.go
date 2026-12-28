package main

import (
	"os"
	"path/filepath"

	"github.com/marcus/hilltop/everywhere/shared"
)

// Set at build time by client.sh. Empty in a development build or a Google Play build.
var (
	appVersion string
	updateKey  string
	newest     = "https://github.com/marcus/hilltop/releases/download/android/newest.json"
)

func newUpdater() *shared.Updater {
	return &shared.Updater{
		Enabled:  func() bool { return true },
		Version:  func() string { return appVersion },
		Key:      func() string { return updateKey },
		Newest:   func() string { return newest },
		Folder:   func() string { return filepath.Join(os.Getenv("XDG_CACHE_HOME"), "update") },
		FileName: func(v string) string { return "Hilltop-" + v + ".apk" },
		Emit:     func(u shared.Update) { emit("update", u) },
	}
}

var updater = newUpdater()
