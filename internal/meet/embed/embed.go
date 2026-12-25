// Package embed runs the command inside an app that can't start a program of
// its own, such as one for the iPhone. The app gets the same arguments, input
// and JSON as any other caller, so no rule exists twice.
package embed

import (
	"bytes"
	"context"
	"io"
	"strings"
	"sync"

	"github.com/marcus/hilltop/internal/meet/cli"
)

const name = "hilltop"

func init() { cli.InApp = true }

var (
	mu          sync.Mutex
	now, giveUp = context.WithCancel(context.Background())
)

// Run runs one command and returns everything it printed.
func Run(argv []string, input string) []byte {
	return RunUntil(context.Background(), argv, input)
}

// RunUntil is Run for a command that may wait a long time for someone, such as
// for the approval of another device. The end of stop makes it give up.
func RunUntil(stop context.Context, argv []string, input string) []byte {
	mu.Lock()
	ctx, cancel := context.WithCancel(now)
	mu.Unlock()
	defer cancel()
	defer context.AfterFunc(stop, cancel)()
	var out bytes.Buffer
	cli.Run(ctx, name, argv, strings.NewReader(input), &out, io.Discard)
	return out.Bytes()
}

// GiveUp tells every command that Run is running to stop waiting for the
// network. What they were sending stays in the profile and goes later. An app
// uses it when the system is about to suspend it.
func GiveUp() {
	mu.Lock()
	defer mu.Unlock()
	giveUp()
	now, giveUp = context.WithCancel(context.Background())
}

// Listener is a command that keeps printing.
type Listener struct {
	cancel context.CancelFunc
	input  *io.PipeWriter
	done   chan struct{}
}

// Listen starts a command and passes on each line, one at a time and without
// its newline. It calls ended once, after the last line, when the command is
// over for any reason.
func Listen(argv []string, line func([]byte), ended func()) *Listener {
	ctx, cancel := context.WithCancel(context.Background())
	stdin, input := io.Pipe()
	l := &Listener{cancel: cancel, input: input, done: make(chan struct{})}
	go func() {
		defer close(l.done)
		defer ended()
		defer cancel()
		defer stdin.Close()
		cli.Run(ctx, name, argv, stdin, &lines{each: line}, io.Discard)
	}()
	return l
}

// Stop ends the command and waits until it has let go of the profile. An app
// about to be suspended must not be left holding a lock on it.
func (l *Listener) Stop() {
	l.input.Close()
	l.cancel()
	<-l.done
}

type lines struct {
	each func([]byte)
	rest []byte
}

func (l *lines) Write(p []byte) (int, error) {
	l.rest = append(l.rest, p...)
	for {
		i := bytes.IndexByte(l.rest, '\n')
		if i < 0 {
			return len(p), nil
		}
		l.each(l.rest[:i])
		l.rest = l.rest[i+1:]
	}
}
