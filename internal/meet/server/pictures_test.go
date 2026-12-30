package server

import (
	"encoding/json"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/meet/proto"
)

// wear saves a card that carries these files, or with nil says nothing of any.
func (w *world) wear(p *who, files *[]string) string {
	w.t.Helper()
	b, _ := json.Marshal(map[string]string{"person": "Robin"})
	card, err := proto.Seal(p.key, 1, p.private, proto.ForCard, p.chat, p.id, "", b)
	if err != nil {
		w.t.Fatal(err)
	}
	_, code, _ := w.do("PUT", "/v1/chats/"+p.chat+"/seat", p.cred, proto.PutSeat{Card: &card, Files: files}, nil)
	return code
}

// A picture on a card stays as long as the card has it, and everyone in the chat
// can get it, whenever they came. Nobody else can.
func TestAPictureStaysWithItsCard(t *testing.T) {
	w := newWorld(t)
	robin := w.start()
	one, _ := w.upload(robin, []byte("one"))
	sam := w.mustJoin(robin, "now")
	if _, code := w.get(sam, one, 0); code != proto.ErrFileGone {
		t.Errorf("before a card has it: %q", code)
	}
	if code := w.wear(sam, &[]string{one}); code != proto.ErrFileGone {
		t.Errorf("on someone else's card: %q", code)
	}
	if code := w.wear(robin, &[]string{one}); code != "" {
		t.Fatal(code)
	}
	w.later(400 * 24 * time.Hour)
	w.s.sweepFiles()
	late := w.mustJoin(robin, "now")
	for _, p := range []*who{robin, sam, late} {
		if _, code := w.get(p, one, 0); code != "" {
			t.Errorf("a year later: %q", code)
		}
	}
	stranger := w.start()
	stranger.chat = robin.chat
	if _, code := w.get(stranger, one, 0); code != proto.ErrNotFound {
		t.Errorf("a stranger: %q", code)
	}
	// An app from before pictures saves its card without a word about files.
	if code := w.wear(robin, nil); code != "" {
		t.Fatal(code)
	}
	if _, code := w.get(sam, one, 0); code != "" {
		t.Errorf("after an older app: %q", code)
	}
	two, _ := w.upload(robin, []byte("two"))
	if code := w.wear(robin, &[]string{two}); code != "" {
		t.Fatal(code)
	}
	if _, code := w.get(sam, one, 0); code != proto.ErrFileGone || w.onDisk() != 1 {
		t.Errorf("replaced: %q, and %d on the disk", code, w.onDisk())
	}
	if code := w.end(sam, sam.id); code != "" {
		t.Fatal(code)
	}
	if _, code := w.get(sam, two, 0); code != proto.ErrLeft {
		t.Errorf("after leaving: %q", code)
	}
	if code := w.end(robin, robin.id); code != "" {
		t.Fatal(code)
	}
	if _, code := w.get(late, two, 0); code != proto.ErrFileGone {
		t.Errorf("after its seat ended: %q", code)
	}
	if w.s.sweepFiles(); w.onDisk() != 0 {
		t.Errorf("%d left on the disk", w.onDisk())
	}
}

// A card is no way to keep any file for good, and a picture is never deleted to
// make room for files.
func TestCardsKeepOnlyPictures(t *testing.T) {
	w := newWorld(t)
	robin := w.start()
	large, _ := w.upload(robin, make([]byte, PictureBytes+1))
	if code := w.wear(robin, &[]string{large}); code != proto.ErrTooLarge {
		t.Errorf("a large file: %q", code)
	}
	shared, _ := w.share(robin, []byte("in a message"))
	if code := w.wear(robin, &[]string{shared}); code != proto.ErrFileGone {
		t.Errorf("a file from a message: %q", code)
	}
	mine, _ := w.upload(robin, []byte("me"))
	if code := w.wear(robin, &[]string{mine}); code != "" {
		t.Fatal(code)
	}
	w.s.FilesSpace = charge(PictureBytes+1) + 4*smallestFile // the large one, the picture, and three more
	for range 8 {
		w.share(robin, []byte("another"))
	}
	if _, code := w.get(robin, mine, 0); code != "" {
		t.Errorf("a picture made room for files: %q", code)
	}
}
