//go:build !server

package main

import (
	"bytes"
	"encoding/binary"
	"errors"
	"image"
	"image/draw"
	"image/png"
	"os"
	"path/filepath"
	"strings"
	"syscall"
	"time"
	"unsafe"

	"github.com/marcus/hilltop/internal/meet/picture"
	"github.com/wailsapp/wails/v3/pkg/application"
	"github.com/wailsapp/wails/v3/pkg/events"
	"golang.org/x/sys/windows"
)

// The clipboard, dragging and other apps. Windows wants most of this on the
// thread that has the window.

var (
	user32   = windows.NewLazySystemDLL("user32.dll")
	kernel32 = windows.NewLazySystemDLL("kernel32.dll")
	gdi32    = windows.NewLazySystemDLL("gdi32.dll")
	shell32  = windows.NewLazySystemDLL("shell32.dll")
	shlwapi  = windows.NewLazySystemDLL("shlwapi.dll")
	ole32    = windows.NewLazySystemDLL("ole32.dll")

	openClipboard    = user32.NewProc("OpenClipboard")
	closeClipboard   = user32.NewProc("CloseClipboard")
	emptyClipboard   = user32.NewProc("EmptyClipboard")
	getClipboardData = user32.NewProc("GetClipboardData")
	setClipboardData = user32.NewProc("SetClipboardData")
	registerFormat   = user32.NewProc("RegisterClipboardFormatW")
	getKeyState      = user32.NewProc("GetAsyncKeyState")
	getSystemMetrics = user32.NewProc("GetSystemMetrics")
	getDC            = user32.NewProc("GetDC")
	releaseDC        = user32.NewProc("ReleaseDC")
	globalAlloc      = kernel32.NewProc("GlobalAlloc")
	globalFree       = kernel32.NewProc("GlobalFree")
	globalLock       = kernel32.NewProc("GlobalLock")
	globalUnlock     = kernel32.NewProc("GlobalUnlock")
	globalSize       = kernel32.NewProc("GlobalSize")
	getObject        = gdi32.NewProc("GetObjectW")
	getDIBits        = gdi32.NewProc("GetDIBits")
	dragQueryFile    = shell32.NewProc("DragQueryFileW")
	itemFromPath     = shell32.NewProc("SHCreateItemFromParsingName")
	doDragDrop       = shell32.NewProc("SHDoDragDrop")
	isDangerous      = shlwapi.NewProc("AssocIsDangerous")
	oleInitialize    = ole32.NewProc("OleInitialize")

	windowHandle uintptr
)

const (
	asBitmap = 2  // CF_BITMAP
	asDIB    = 8  // CF_DIB
	asFiles  = 15 // CF_HDROP
)

// The page says while files are over it. Wails tells which they were.
func takeAndGive(h *Hilltop, window *application.WebviewWindow) {
	application.InvokeSync(func() {
		windowHandle = uintptr(window.NativeWindow())
		oleInitialize.Call(0)
	})
	window.OnWindowEvent(events.Common.WindowFilesDropped, func(e *application.WindowEvent) {
		if at := e.Context().DropTargetDetails(); at != nil {
			h.send("dropped", Place{In: true, X: float64(at.X), Y: float64(at.Y), Paths: e.Context().DroppedFiles()})
		}
	})
}

// atClipboard does something while the clipboard is ours. Another app may be holding it for a moment.
func atClipboard(do func()) (done bool) {
	application.InvokeSync(func() {
		for range 20 {
			if ok, _, _ := openClipboard.Call(windowHandle); ok != 0 {
				defer closeClipboard.Call()
				do()
				done = true
				return
			}
			time.Sleep(10 * time.Millisecond)
		}
	})
	return done
}

func pastedFiles(pictures bool) []string {
	all, found := []string{}, []byte(nil)
	var pixels *image.NRGBA
	atClipboard(func() {
		if drop, _, _ := getClipboardData.Call(asFiles); drop != 0 {
			n, _, _ := dragQueryFile.Call(drop, 0xffffffff, 0, 0)
			for i := range n {
				long, _, _ := dragQueryFile.Call(drop, i, 0, 0)
				path := make([]uint16, long+1)
				dragQueryFile.Call(drop, i, uintptr(unsafe.Pointer(&path[0])), long+1)
				all = append(all, windows.UTF16ToString(path))
			}
			return
		}
		if !pictures {
			return
		}
		if found = onClipboard(pngFormat()); picture.Type(found) != "image/png" {
			found, pixels = nil, bitmap()
		}
	})
	if pixels != nil {
		var out bytes.Buffer
		if (&png.Encoder{CompressionLevel: png.BestSpeed}).Encode(&out, pixels) == nil {
			found = out.Bytes()
		}
	}
	if path := land(found); path != "" {
		all = append(all, path)
	}
	return all
}

func pngFormat() uintptr {
	name, _ := windows.UTF16PtrFromString("PNG")
	format, _, _ := registerFormat.Call(uintptr(unsafe.Pointer(name)))
	return format
}

func onClipboard(format uintptr) []byte {
	held, _, _ := getClipboardData.Call(format)
	if held == 0 {
		return nil
	}
	size, _, _ := globalSize.Call(held)
	at, _, _ := globalLock.Call(held)
	if at == 0 {
		return nil
	}
	defer globalUnlock.Call(held)
	return bytes.Clone(unsafe.Slice(pointer[byte](at), size))
}

// pointer is for memory that Windows gave us, which Go never moves.
func pointer[T any](at uintptr) *T { return *(**T)(unsafe.Pointer(&at)) }

type bitmapInfo struct {
	size          uint32
	width, height int32
	planes, bits  uint16
	compression   uint32
	bytes         uint32
	perMeter      [2]int32
	colors        [2]uint32
}

const largestPicture = 100 << 20 // pixels

// bitmap is the picture on the clipboard, for apps that put no PNG there.
func bitmap() *image.NRGBA {
	held, _, _ := getClipboardData.Call(asBitmap)
	var about struct {
		kind, width, height, stride int32
		planes, bits                uint16
		data                        uintptr
	}
	if held == 0 {
		return nil
	}
	if n, _, _ := getObject.Call(held, unsafe.Sizeof(about), uintptr(unsafe.Pointer(&about))); n == 0 || about.width <= 0 || about.height <= 0 || int64(about.width)*int64(about.height) > largestPicture {
		return nil
	}
	im := image.NewNRGBA(image.Rect(0, 0, int(about.width), int(about.height)))
	want := bitmapInfo{size: 40, width: about.width, height: -about.height, planes: 1, bits: 32}
	screen, _, _ := getDC.Call(0)
	defer releaseDC.Call(0, screen)
	if n, _, _ := getDIBits.Call(screen, held, 0, uintptr(about.height), uintptr(unsafe.Pointer(&im.Pix[0])), uintptr(unsafe.Pointer(&want)), 0); n == 0 {
		return nil
	}
	for i := 0; i < len(im.Pix); i += 4 {
		im.Pix[i], im.Pix[i+2], im.Pix[i+3] = im.Pix[i+2], im.Pix[i], 255
	}
	return im
}

func copyFile(path string, png []byte) (copied bool) {
	names, err := windows.UTF16FromString(path)
	if err != nil {
		return false
	}
	// A header that says where the names begin and that they are UTF-16. An empty name ends them.
	drop := binary.LittleEndian.AppendUint32(nil, 20)
	drop = append(drop, make([]byte, 12)...)
	drop = binary.LittleEndian.AppendUint32(drop, 1)
	for _, c := range append(names, 0) {
		drop = binary.LittleEndian.AppendUint16(drop, c)
	}
	plain := dib(png)
	atClipboard(func() {
		emptyClipboard.Call()
		copied = putOnClipboard(asFiles, drop)
		if len(png) > 0 {
			putOnClipboard(pngFormat(), png)
			putOnClipboard(asDIB, plain)
		}
	})
	return copied
}

func putOnClipboard(format uintptr, data []byte) bool {
	const movable = 2
	if len(data) == 0 {
		return false
	}
	held, _, _ := globalAlloc.Call(movable, uintptr(len(data)))
	if held == 0 {
		return false
	}
	at, _, _ := globalLock.Call(held)
	copy(unsafe.Slice(pointer[byte](at), len(data)), data)
	globalUnlock.Call(held)
	if ok, _, _ := setClipboardData.Call(format, held); ok == 0 {
		globalFree.Call(held)
		return false
	}
	return true // it's the clipboard's now
}

// dib is a picture the way older apps want it: from the bottom up, on white.
func dib(from []byte) []byte {
	im, err := png.Decode(bytes.NewReader(from))
	if err != nil {
		return nil
	}
	size := im.Bounds().Size()
	flat := image.NewRGBA(image.Rectangle{Max: size})
	draw.Draw(flat, flat.Rect, image.White, image.Point{}, draw.Src)
	draw.Draw(flat, flat.Rect, im, im.Bounds().Min, draw.Over)
	var out bytes.Buffer
	binary.Write(&out, binary.LittleEndian, bitmapInfo{size: 40, width: int32(size.X), height: int32(size.Y), planes: 1, bits: 32})
	for y := size.Y - 1; y >= 0; y-- {
		row := flat.Pix[y*flat.Stride:][:size.X*4]
		for x := 0; x < len(row); x += 4 {
			out.Write([]byte{row[x+2], row[x+1], row[x], 0})
		}
	}
	return out.Bytes()
}

var (
	shellItem  = windows.GUID{Data1: 0x43826d1e, Data2: 0xe718, Data3: 0x42ee, Data4: [8]byte{0xbc, 0x55, 0xa1, 0xe2, 0x61, 0xc3, 0x7b, 0xfe}}
	dataObject = windows.GUID{Data1: 0x0000010e, Data4: [8]byte{0xc0, 0, 0, 0, 0, 0, 0, 0x46}}
	asData     = windows.GUID{Data1: 0xb8c0bd9f, Data2: 0xed24, Data3: 0x455c, Data4: [8]byte{0x83, 0xe6, 0xd5, 0x39, 0x0c, 0x4f, 0xe8, 0xc4}}
)

// drag begins when the file is here, if the button is still down. That is at
// once for one that was fetched before.
func drag(name, small string, file func() string) {
	path, err := windows.UTF16PtrFromString(file())
	if err != nil || *path == 0 {
		return
	}
	application.InvokeAsync(func() {
		button := uintptr(windows.VK_LBUTTON)
		if swapped, _, _ := getSystemMetrics.Call(23); swapped != 0 {
			button = windows.VK_RBUTTON
		}
		if down, _, _ := getKeyState.Call(button); down&0x8000 == 0 {
			return
		}
		var item, data *com
		itemFromPath.Call(uintptr(unsafe.Pointer(path)), 0, uintptr(unsafe.Pointer(&shellItem)), uintptr(unsafe.Pointer(&item)))
		if item == nil {
			return
		}
		defer item.release()
		if item.call(3, 0, uintptr(unsafe.Pointer(&asData)), uintptr(unsafe.Pointer(&dataObject)), uintptr(unsafe.Pointer(&data))) != nil || data == nil {
			return
		}
		defer data.release()
		var effect uint32
		const justCopy = 1
		doDragDrop.Call(windowHandle, uintptr(unsafe.Pointer(data)), 0, justCopy, uintptr(unsafe.Pointer(&effect)))
	})
}

// openWith opens a file, or the folder it's in if opening would run it. Windows
// doesn't count Python, which runs once someone has installed it.
func openWith(_ *Hilltop, path string) error {
	kind, _ := windows.UTF16PtrFromString(filepath.Ext(path))
	if about, err := os.Stat(path); err == nil && !about.IsDir() {
		if yes, _, _ := isDangerous.Call(uintptr(unsafe.Pointer(kind))); yes != 0 || strings.HasPrefix(strings.ToLower(filepath.Ext(path)), ".py") {
			path = filepath.Dir(path)
		}
	}
	file, err := windows.UTF16PtrFromString(path)
	if err != nil {
		return err
	}
	err = windows.ShellExecute(0, nil, file, nil, nil, windows.SW_SHOWNORMAL)
	if errors.Is(err, syscall.Errno(31)) { // nothing is chosen for this kind yet, so Windows asks
		ask, _ := windows.UTF16PtrFromString("openas")
		err = windows.ShellExecute(0, ask, file, nil, nil, windows.SW_SHOWNORMAL)
	}
	return err
}

func downloads() string {
	if dir, err := windows.KnownFolderPath(windows.FOLDERID_Downloads, 0); err == nil {
		return dir
	}
	home, _ := os.UserHomeDir()
	return filepath.Join(home, "Downloads")
}
