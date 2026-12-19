package client

import (
	"bytes"
	"encoding/binary"
	"testing"
)

// placed is a JPEG whose notes say where it was taken. A reader finds the
// position through the number behind 0x8825.
func placed() []byte {
	tiff := []byte("MM\x00*\x00\x00\x00\x08" +
		"\x00\x02" +
		"\x01\x12\x00\x03\x00\x00\x00\x01\x00\x01\x00\x00" +
		"\x88\x25\x00\x04\x00\x00\x00\x01\x00\x00\x00\x26" +
		"\x00\x00\x00\x00" +
		"\x00\x01" +
		"\x00\x1c\x00\x02\x00\x00\x00\x08\x00\x00\x00\x38" +
		"\x00\x00\x00\x00" +
		"Elmwood\x00")
	note := append([]byte("\xff\xe1\x00\x00Exif\x00\x00"), tiff...)
	binary.BigEndian.PutUint16(note[2:], uint16(len(note)-2))
	j := []byte("\xff\xd8")
	return append(append(j, note...), "\xff\xd9"...)
}

// Nobody learns where a photo was taken from sending it, in the chat or in a
// thread. The file that was chosen is not touched.
func TestAPhotoGoesWithoutItsPlace(t *testing.T) {
	p := newPlace(t)
	robin, sam, chat := p.two()
	photo, plain := placed(), aPicture(40, 30)
	path := p.file("pier.jpg", photo)
	must(robin.SendFiles(ctx, chat, "", "The pier", "", []string{path, p.file("plan.png", plain)}))
	if !bytes.Equal(read(path), photo) {
		t.Error("the file that was chosen changed")
	}
	m := last(sam, chat)
	files, err := sam.Fetch(ctx, chat, m.ID, "", "", nil) // fails unless they are what Robin described
	if err != nil || len(files) != 2 {
		t.Fatalf("%+v %v", files, err)
	}
	if got := read(files[0].Path); bytes.Contains(got, []byte("Elmwood")) || len(got) != len(photo) || !bytes.Contains(got, []byte("\x01\x12\x00\x03")) {
		t.Errorf("Sam got %q", got)
	}
	if !bytes.Equal(read(files[1].Path), plain) {
		t.Error("a picture without a place changed")
	}
}
