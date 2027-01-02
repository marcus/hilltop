package proto

import (
	"crypto/sha256"
	"encoding/hex"
	"strconv"

	"github.com/marcus/hilltop/internal/cryptokit"
)

// A group is a chat with other chats beside it. Its first chat is the group:
// whoever has a seat there is in the group, and that seat and its credential
// serve every other chat too. docs/guides/active/meeting-protocol.md says how.

// ForAbout is the purpose of what an open chat says about itself to the group.
const ForAbout = "about"

// Place lets a seat of the group into one of its chats. Whoever gives it signs
// it, and that is the seat itself for someone who starts or enters a chat. It
// is an entry in the chat's log, and ID is the entry's. The starter's first has
// the chat's own ID, so that nobody who was removed can start the chat again.
type Place struct {
	ID   string `json:"id"`
	Seat string `json:"seat"`
	By   string `json:"by"`
	// Since is the time from which the seat reads an unlisted chat. It is 0 for
	// all of it, and in an open chat, where the group's own rule holds.
	Since int64  `json:"since,omitempty"`
	Sig   []byte `json:"sig"`
	// Box has the key of an unlisted chat, sealed to the seat the place is for.
	Box []byte `json:"box,omitempty"`
}

// StartChat starts a chat in a group, or starts it again after a restore. Chat
// is made from the rest, so nobody can claim to have started someone else's.
type StartChat struct {
	Chat    string `json:"chat"`
	Group   string `json:"group"`
	Starter string `json:"starter"`
	Open    bool   `json:"open,omitempty"`
	KeyID   string `json:"key_id"`
	// About is an open chat's key and title, sealed with the group's key by
	// whoever sends this.
	About *Sealed `json:"about,omitempty"`
	Card  *Sealed `json:"card,omitempty"`  // the starter's, there
	Place *Place  `json:"place,omitempty"` // the starter's own
	// Human is, for an unlisted chat that an agent on a seat of its own starts,
	// the place it gives its human, without whom it can't be there.
	Human *Place `json:"human,omitempty"`
}

type PlacesRequest struct {
	Places []Place `json:"places"`
}

type PutAbout struct {
	About Sealed `json:"about"`
}

// ForIcon is the purpose of the note that says what a group's icon is.
const ForIcon = "icon"

// GroupIcon is what a group has in place of its letters. By sealed the note, and
// may have left since. At is when, by the server's clock, and always goes up.
// Gone means that the server no longer has the file the note names, as after a
// restore. Then any member who has it may send it again.
type GroupIcon struct {
	Note Sealed `json:"note"`
	By   string `json:"by"`
	At   int64  `json:"at"`
	Gone bool   `json:"gone,omitempty"`
}

// PutIcon replaces it. File is the one the note names, uploaded by the caller,
// and the server lets go of the one before. With On, it only takes the place of
// the icon that has this At, or of none with 0.
type PutIcon struct {
	Note Sealed `json:"note"`
	File string `json:"file,omitempty"`
	On   *int64 `json:"on,omitempty"`
}
type PutIconResponse struct {
	At int64 `json:"at"`
}

// GroupChat is one chat of a group, as one of its members may know it. The
// server names an unlisted one only to those who are in it.
type GroupChat struct {
	Chat    string   `json:"chat"`
	Starter string   `json:"starter"`
	Open    bool     `json:"open,omitempty"`
	In      bool     `json:"in,omitempty"`
	Place   string   `json:"place,omitempty"` // the ID of the caller's Place, when in
	About   *Sealed  `json:"about,omitempty"`
	AboutBy string   `json:"about_by,omitempty"`
	Box     []byte   `json:"box,omitempty"`
	Seats   []string `json:"seats"`
	LastAt  int64    `json:"last_at,omitempty"`
}

type GroupChats struct {
	Rev   int64       `json:"rev"` // as ChatChange has it in Chats
	Chats []GroupChat `json:"chats"`
}

// KeyID names a chat's key without giving it away.
func KeyID(chatKey []byte) string {
	b, _ := cryptokit.Expand(chatKey, "hilltop/m1/key-id")
	return hex.EncodeToString(b)
}

// ChatIn is the ID of a chat in a group. It holds for one group, one starter,
// one key, and open or unlisted.
func ChatIn(group, starter string, open bool, keyID string) string {
	kind := "unlisted"
	if open {
		kind = "open"
	}
	h := sha256.Sum256([]byte("hilltop/m1/chat-in\n" + group + "\n" + starter + "\n" + kind + "\n" + keyID))
	return hex.EncodeToString(h[:16])
}

func placeMessage(chat string, p Place) []byte {
	return []byte("hilltop/m1/place\n" + chat + "\n" + p.ID + "\n" + p.Seat + "\n" + p.By + "\n" + strconv.FormatInt(p.Since, 10))
}

// SignPlace signs a place as the seat that gives it.
func SignPlace(private []byte, chat string, p *Place) (err error) {
	p.Sig, err = cryptokit.Sign(private, placeMessage(chat, *p))
	return
}

func PlaceSigned(chat string, p Place) bool {
	pub, err := hex.DecodeString(p.By)
	return err == nil && cryptokit.Verify(pub, placeMessage(chat, p), p.Sig)
}

func endPlaceMessage(chat, actor, target, place string) []byte {
	return []byte("hilltop/m1/end-place\n" + chat + "\n" + actor + "\n" + target + "\n" + place)
}

// AsPlace reads a place back from its entry in the log.
func (e Entry) AsPlace() Place {
	return Place{ID: e.ID, Seat: e.Seat, By: e.By, Since: e.Since, Sig: e.Sig}
}

// SignEndPlace is SignEnd for one place in a chat of a group. The same seat can
// come back to such a chat, so it names the place that ends.
func SignEndPlace(private []byte, chat, actor, target, place string) ([]byte, error) {
	return cryptokit.Sign(private, endPlaceMessage(chat, actor, target, place))
}

func EndPlaceSigned(sig []byte, chat, actor, target, place string) bool {
	pub, err := hex.DecodeString(actor)
	return err == nil && cryptokit.Verify(pub, endPlaceMessage(chat, actor, target, place), sig)
}

// SeatKey is the key that things for one seat alone are sealed to, such as the
// key of an unlisted chat. It is made from the seat's own, so whoever has the
// seat can open them, on any device. The public half is on the seat's card.
func SeatKey(seatPrivate []byte) (private, public []byte) {
	private, _ = cryptokit.Expand(seatPrivate, "hilltop/m1/seat-key")
	public, _ = cryptokit.Public(private)
	return
}

// PlaceBox is the context in which a chat's key is sealed to one seat.
func PlaceBox(chat, seat string) string { return "hilltop/m1/place-box\n" + chat + "\n" + seat }

const ForArt = "reaction-art"
const MaxArt = 512 // even the entire set of sealed notes fits one state response

// Artwork is one square and its name, sealed together for the group's first chat.
// Pos orders independent additions, including two that picked the same name.
type Artwork struct {
	ID   string `json:"id"`
	By   string `json:"by,omitempty"`
	Pos  int64  `json:"pos,omitempty"`
	Note Sealed `json:"note"`
}
