//go:build ios

// This is the hilltop command as a library. An iPhone app can't start another
// program, so the command is linked into it. See Command.h for the C side.
package main

/*
#include <stdlib.h>
#define HILLTOP_COMMAND_EXPORTS
#include "Command.h"
static inline void hilltop_tell(hilltop_line line, void *context, const void *bytes, long length) { line(context, bytes, length); }
*/
import "C"

import (
	"runtime/cgo"
	"unsafe"

	"github.com/marcus/hilltop/internal/meet/embed"
)

func main() {}

func arguments(argv **C.char, argc C.int) []string {
	out := make([]string, 0, int(argc))
	for _, a := range unsafe.Slice(argv, int(argc)) {
		out = append(out, C.GoString(a))
	}
	return out
}

//export hilltop_run
func hilltop_run(argv **C.char, argc C.int, input unsafe.Pointer, inputLength C.long, length *C.long) unsafe.Pointer {
	out := embed.Run(arguments(argv, argc), string(C.GoBytes(input, C.int(inputLength))))
	*length = C.long(len(out))
	return C.CBytes(out)
}

//export hilltop_give_up
func hilltop_give_up() { embed.GiveUp() }

//export hilltop_listen
func hilltop_listen(argv **C.char, argc C.int, line C.hilltop_line, context unsafe.Pointer) C.uintptr_t {
	l := embed.Listen(arguments(argv, argc), func(b []byte) {
		if len(b) > 0 {
			C.hilltop_tell(line, context, unsafe.Pointer(&b[0]), C.long(len(b)))
		}
	}, func() { C.hilltop_tell(line, context, nil, -1) })
	return C.uintptr_t(cgo.NewHandle(l))
}

//export hilltop_stop
func hilltop_stop(listener C.uintptr_t) {
	h := cgo.Handle(listener)
	h.Value().(*embed.Listener).Stop()
	h.Delete()
}
