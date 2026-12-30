package server

import (
	"encoding/json"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/meet/proto"
)

// hang gives the group an icon with this file, or its letters without one.
func (w *world) hang(p *who, file string, on *int64) (at int64, code string) {
	w.t.Helper()
	b, _ := json.Marshal(map[string]string{"color": "teal"})
	note, err := proto.Seal(p.key, 1, p.private, proto.ForIcon, p.chat, p.id, "", b)
	if err != nil {
		w.t.Fatal(err)
	}
	var res proto.PutIconResponse
	_, code, _ = w.do("PUT", "/v1/chats/"+p.chat+"/icon", p.cred, proto.PutIcon{Note: note, File: file, On: on}, &res)
	return res.At, code
}

func TestAGroupsIconStaysUntilTheNext(t *testing.T) {
	w := newWorld(t)
	robin := w.start()
	sam := w.mustJoin(robin, "now")
	icon := func(p *who) *proto.GroupIcon {
		var st proto.StateResponse
		if _, code, _ := w.do("GET", "/v1/chats/"+p.chat+"/state", p.cred, nil, &st); code != "" {
			t.Fatal(code)
		}
		return st.Icon
	}
	if icon(sam) != nil {
		t.Error("there is one before anyone chose it")
	}
	one, _ := w.upload(robin, []byte("one"))
	if _, code := w.hang(sam, one, nil); code != proto.ErrFileGone {
		t.Errorf("with someone else's file: %q", code)
	}
	at, code := w.hang(robin, one, nil)
	if code != "" {
		t.Fatal(code)
	}
	// Not on Robin's card, so neither a new card nor leaving takes it along.
	if code := w.wear(robin, &[]string{one}); code != proto.ErrFileGone {
		t.Errorf("on a card too: %q", code)
	}
	if code := w.wear(robin, &[]string{}); code != "" {
		t.Fatal(code)
	}
	if code := w.end(robin, robin.id); code != "" {
		t.Fatal(code)
	}
	w.later(400 * 24 * time.Hour)
	w.s.sweepFiles()
	space := w.s.FilesSpace
	w.s.FilesSpace = 4 * smallestFile
	for range 8 {
		w.share(sam, []byte("another"))
	}
	w.s.FilesSpace = space
	late := w.mustJoin(sam, "now")
	for _, p := range []*who{sam, late} {
		if _, code := w.get(p, one, 0); code != "" {
			t.Errorf("a year later: %q", code)
		}
		if i := icon(p); i == nil || i.At != at || i.By != robin.id || i.Gone {
			t.Errorf("a year later: %+v", i)
		}
	}
	stranger := w.start()
	stranger.chat, stranger.key = sam.chat, sam.key
	if _, code := w.hang(stranger, "", nil); code != proto.ErrNotFound {
		t.Errorf("a stranger: %q", code)
	}

	before := int64(0)
	if _, code := w.hang(late, "", &before); code != proto.ErrStale {
		t.Errorf("in place of an older one: %q", code)
	}
	next, code := w.hang(late, "", &at)
	if code != "" || next <= at {
		t.Fatalf("%q, and %d after %d", code, next, at)
	}
	if _, code := w.get(sam, one, 0); code != proto.ErrFileGone {
		t.Errorf("replaced: %q", code)
	}
	large, _ := w.upload(sam, make([]byte, PictureBytes+1))
	if _, code := w.hang(sam, large, nil); code != proto.ErrTooLarge {
		t.Errorf("a large file: %q", code)
	}
	shared, _ := w.share(sam, []byte("in a message"))
	if _, code := w.hang(sam, shared, nil); code != proto.ErrFileGone {
		t.Errorf("a file from a message: %q", code)
	}
}
