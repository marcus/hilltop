package picture

import (
	"runtime"
	"sync"
)

// An app may ask for several pictures at once, and some small files unpack to
// more than a gigabyte. They share this much room, in bytes. One that needs
// more than all of it waits until it has the place to itself.
const allRoom = 8 * MaxPixels

var room = struct {
	sync.Mutex
	sync.Cond
	free int
}{free: allRoom}

func init() { room.L = &room.Mutex }

// takeRoom waits until there is room to decode a picture, and returns what
// gives it back.
func takeRoom(b []byte, info Info) func() {
	each := 8 // bytes for a pixel, in the most exact PNG
	if info.Type == "image/jpeg" && passes(b) > 1 {
		each = 24 // all of it is kept until the last pass
	}
	n := min(info.Width*info.Height*each, allRoom)
	room.Lock()
	defer room.Unlock()
	for room.free < n {
		room.Wait()
	}
	room.free -= n
	if n > allRoom/2 {
		runtime.GC() // lets go of the one before
	}
	return func() {
		room.Lock()
		defer room.Unlock()
		room.free += n
		room.Broadcast()
	}
}
