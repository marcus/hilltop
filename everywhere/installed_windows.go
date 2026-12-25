//go:build !server

package main

import (
	"os"
	"path/filepath"
	"slices"
	"strings"
	"unsafe"

	"golang.org/x/sys/windows"
	"golang.org/x/sys/windows/registry"
)

// What the installer can't do safely itself, it starts Hilltop for. Everything
// here belongs to one person, so nobody is asked for an administrator.

// byInstaller does it and says that there is no window to open.
func byInstaller(args []string) bool {
	if len(args) != 1 || args[0] != "--installed" && args[0] != "--removed" {
		return false
	}
	exe, err := os.Executable()
	if err != nil {
		return true
	}
	commandOnPath(filepath.Join(filepath.Dir(exe), "bin"), args[0] == "--installed")
	if args[0] == "--removed" {
		takeAllAway()
		if run, err := registry.OpenKey(registry.CURRENT_USER, `Software\Microsoft\Windows\CurrentVersion\Run`, registry.SET_VALUE); err == nil {
			run.DeleteValue(appID)
			run.Close()
		}
		app := `Software\Classes\AppUserModelId\` + noticeApp
		if key, err := registry.OpenKey(registry.CURRENT_USER, app, registry.QUERY_VALUE); err == nil {
			if class, _, err := key.GetStringValue("CustomActivator"); err == nil && strings.HasPrefix(class, "{") {
				registry.DeleteKey(registry.CURRENT_USER, `Software\Classes\CLSID\`+class+`\LocalServer32`)
				registry.DeleteKey(registry.CURRENT_USER, `Software\Classes\CLSID\`+class)
			}
			key.Close()
			registry.DeleteKey(registry.CURRENT_USER, app)
		}
	}
	return true
}

// commandOnPath lets every terminal and agent find hilltop. The rest of the
// list stays exactly as it is.
func commandOnPath(folder string, there bool) {
	key, err := registry.OpenKey(registry.CURRENT_USER, "Environment", registry.QUERY_VALUE|registry.SET_VALUE)
	if err != nil {
		return
	}
	defer key.Close()
	path, kind, err := key.GetStringValue("Path")
	if err != nil && err != registry.ErrNotExist {
		return // never write over a list that couldn't be read
	}
	now := onPath(path, folder, there)
	if now == path {
		return
	}
	if kind == registry.SZ {
		err = key.SetStringValue("Path", now)
	} else {
		err = key.SetExpandStringValue("Path", now)
	}
	if err != nil {
		return
	}
	// Terminals opened from now on know it.
	const everyone, settingChanged, unlessStuck = 0xffff, 0x1a, 2
	what, _ := windows.UTF16PtrFromString("Environment")
	user32.NewProc("SendMessageTimeoutW").Call(everyone, settingChanged, 0, uintptr(unsafe.Pointer(what)), unlessStuck, 2000, 0)
}

func onPath(path, folder string, there bool) string {
	all := strings.Split(path, ";")
	same := func(p string) bool { return strings.EqualFold(strings.TrimRight(p, `\`), folder) }
	if there == slices.ContainsFunc(all, same) {
		return path
	}
	if !there {
		return strings.Join(slices.DeleteFunc(all, same), ";")
	}
	if path != "" && !strings.HasSuffix(path, ";") {
		path += ";"
	}
	return path + folder
}
