//go:build !server

package main

import (
	"runtime"
	"syscall"
	"unicode/utf16"
	"unsafe"

	"golang.org/x/sys/windows"
)

// com is an object of Windows' own: a table of functions, called by number.
type com struct{ table *[64]uintptr }

// What args point to stays where it is until Windows has answered. Go moves
// what is on a stack.
//
//go:uintptrescapes
func (c *com) call(number int, args ...uintptr) error {
	r, _, _ := syscall.SyscallN(c.table[number], append([]uintptr{uintptr(unsafe.Pointer(c))}, args...)...)
	return failed(r)
}

func failed(result uintptr) error {
	if int32(result) < 0 {
		return syscall.Errno(uint32(result))
	}
	return nil
}

// as gives another side of the same object.
func (c *com) as(side *windows.GUID) (*com, error) {
	return c.get(0, uintptr(unsafe.Pointer(side)))
}

// get calls a function that gives an object, which it puts in its last argument.
func (c *com) get(number int, args ...uintptr) (*com, error) {
	var out *com
	var still runtime.Pinner // append hides it from the rule above
	still.Pin(&out)
	defer still.Unpin()
	err := c.call(number, append(args, uintptr(unsafe.Pointer(&out)))...)
	if err == nil && out == nil {
		err = syscall.Errno(windows.E_POINTER)
	}
	return out, err
}

func (c *com) release() {
	if c != nil {
		c.call(2)
	}
}

var (
	combase       = windows.NewLazySystemDLL("combase.dll")
	createString  = combase.NewProc("WindowsCreateString")
	deleteString  = combase.NewProc("WindowsDeleteString")
	getFactory    = combase.NewProc("RoGetActivationFactory")
	activate      = combase.NewProc("RoActivateInstance")
	keepApartment = combase.NewProc("CoIncrementMTAUsage")
)

// words gives text to Windows, which counts it in UTF-16. An emoji is two there.
func words(text string) uintptr {
	u := append(utf16.Encode([]rune(text)), 0)
	var out uintptr
	createString.Call(uintptr(unsafe.Pointer(&u[0])), uintptr(len(u)-1), uintptr(unsafe.Pointer(&out)))
	return out
}
