// The Android runtime calls the same methods as the desktop runtime. A single
// queue on the Android side orders the screen's start, stop and commands.
// Background work, file imports and rendering run independently.
package main

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"sync"

	"github.com/marcus/hilltop/everywhere/shared"
)

func main() {}

var (
	active   context.Context
	stop     context.CancelFunc
	running  sync.WaitGroup
	waits    sync.Map
	outgoing = make(chan []byte)
	client   = shared.Client{Emit: emit, Active: func() context.Context { return active }}
)

func message(v any) []byte {
	data, _ := json.Marshal(v)
	return data
}

func emit(name string, data any) {
	outgoing <- message(map[string]any{"event": name, "data": data})
}

type request struct {
	ID     string
	Method string
	Args   []json.RawMessage
}

func (r request) reply(value any) {
	outgoing <- message(map[string]any{"id": r.ID, "data": value})
}

// Called only by the process owner. The picture loader and event reader
// may call from their own threads.
func exchange(action string, data []byte) []byte {
	switch action {
	case "init":
		var dirs []string
		if json.Unmarshal(data, &dirs) != nil || len(dirs) != 2 {
			panic("missing app folders")
		}
		os.Setenv("HILLTOP_HOME", dirs[0])
		os.Setenv("HOME", dirs[0])
		os.Setenv("XDG_CACHE_HOME", dirs[1])
		os.Setenv("TMPDIR", dirs[1])
	case "start":
		if active == nil {
			// Finish creating the database before the listener and first
			// screen both try to open a brand new profile.
			if _, err := os.Stat(filepath.Join(os.Getenv("HILLTOP_HOME"), "hilltop.db")); os.IsNotExist(err) {
				client.Run([]string{"chats", "--local"}, "")
			}
			active, stop = context.WithCancel(context.Background())
			running.Go(func() { shared.Listen(active, emit) })
			running.Go(func() { updater.KeepUpdated(active) })
		}
	case "stop":
		if active != nil {
			// All foreground commands use this context. A process-wide
			// GiveUp would interrupt a reply from a notification.
			stop()
			running.Wait()
			active = nil
		}
	case "next":
		return <-outgoing
	case "background":
		// Android can start a worker without ever creating a screen.
		var call struct {
			Args  []string
			Input string
		}
		if json.Unmarshal(data, &call) != nil {
			return message(failed)
		}
		return client.Run(call.Args, call.Input)
	case "kept":
		return shared.Kept()
	case "import":
		var source struct {
			ID, Name string
			FD       int
		}
		if json.Unmarshal(data, &source) != nil {
			return message(failed)
		}
		file := os.NewFile(uintptr(source.FD), source.Name)
		defer file.Close()
		return message(shared.TakeStream(&client, source.ID, source.Name, file))
	case "clip":
		return message(shared.Video(&client, string(data)))
	case "image":
		return shared.Image(&client, string(data))
	case "link":
		return []byte(shared.LinkIn([]string{string(data)}))
	case "update-path":
		return []byte(updater.Path())
	case "update-failed":
		updater.SetFailed()
	case "call":
		var r request
		if json.Unmarshal(data, &r) == nil {
			r.start()
		}
	}
	return nil
}

func (r request) start() {
	switch r.Method {
	case "Cancel":
		if f, ok := waits.Load(r.ID); ok {
			f.(context.CancelFunc)()
		}
		return
	case "Begin":
		r.reply(map[string]any{
			"kept": shared.Kept(), "look": map[string]any{"theme": "", "dark": false, "round": 1},
			"link": "", "front": active != nil, "version": appVersion, "byHand": false,
			"update": updater.State(),
		})
		return
	case "Keep":
		var kept string
		if r.args(&kept) && shared.Keep(kept) == nil {
			r.reply(nil)
		} else {
			r.reply(failed)
		}
		return
	}
	if active == nil {
		r.reply(failed)
		return
	}
	ctx, cancel := context.WithCancel(active)
	if r.Method == "Wait" {
		waits.Store(r.ID, cancel)
	}
	running.Go(func() {
		defer cancel()
		defer waits.Delete(r.ID)
		r.reply(r.call(ctx))
	})
}

func (r request) args(values ...any) bool {
	if len(values) != len(r.Args) {
		return false
	}
	for i, value := range values {
		if json.Unmarshal(r.Args[i], value) != nil {
			return false
		}
	}
	return true
}

var failed = shared.Outcome{Problem: &shared.Problem{Code: "unavailable", Message: "Hilltop couldn’t finish that. Try again."}}

func (r request) call(ctx context.Context) any {
	var args []string
	var input, chat, messageID, fileID, id, marks string
	var large bool
	var f shared.WaitingFile
	var files []shared.WaitingFile
	var pieces []shared.Piece
	switch r.Method {
	case "Run", "Wait":
		if r.args(&args, &input) {
			return client.Wait(ctx, args, input)
		}
	case "StillWaiting":
		if r.args(&files) {
			return client.StillWaiting(files)
		}
	case "Export":
		if r.args(&chat, &messageID, &fileID) {
			path, p := shared.Export(&client, chat, messageID, fileID)
			if p != nil {
				return shared.Outcome{Problem: p}
			}
			return path
		}
	case "CopyMarked":
		if r.args(&f, &marks, &pieces) {
			var path string
			out := shared.CopyMarkedTo(&client, f, marks, pieces, func(name string, _ []byte) bool { path = name; return true })
			if out.Problem != nil {
				return out
			}
			return path
		}
	case "Preview":
		var typing bool
		if r.args(&input, &typing) {
			return client.Preview(ctx, input, typing)
		}
	case "Player":
		if r.args(&input) && shared.Plays(input) {
			return input
		}
		return ""
	case "Movie":
		if r.args(&chat, &messageID, &fileID) {
			return client.Movie(chat, messageID, fileID)
		}
	case "CloseMovie":
		if r.args(&input) {
			client.CloseMovie(input)
			return nil
		}
	case "TakeFrame":
		if r.args(&id, &input) {
			return client.TakeFrame(id, input)
		}
	case "Picture":
		if r.args(&chat, &messageID, &fileID, &large) {
			return client.Picture(chat, messageID, fileID, large)
		}
	case "TakeSent":
		if r.args(&id, &chat, &messageID, &fileID) {
			return client.TakeSent(id, chat, messageID, fileID)
		}
	case "MarkUp":
		if r.args(&f) {
			return client.MarkUp(f)
		}
	case "MarksOf":
		if r.args(&f) {
			return client.MarksOf(f)
		}
	case "KeepMarks":
		if r.args(&f, &marks) {
			return client.KeepMarks(f, marks)
		}
	case "DrawMarks":
		if r.args(&f, &pieces) {
			return client.DrawMarks(f, pieces)
		}
	case "RemoveMarks":
		if r.args(&f) {
			return client.RemoveMarks(f)
		}
	case "CutPicture":
		var x, y, side float64
		if r.args(&id, &x, &y, &side) {
			return client.CutPicture(id, x, y, side)
		}
	case "CloseMarkUp":
		if r.args(&id) {
			client.CloseMarkUp(id)
			return nil
		}
	case "LetGo":
		if r.args(&args) {
			client.LetGo(args)
			return nil
		}
	case "ForgetFiles":
		client.ForgetFiles()
		return nil
	case "CheckForUpdate":
		updater.Check(ctx)
		return nil
	}
	return failed
}
