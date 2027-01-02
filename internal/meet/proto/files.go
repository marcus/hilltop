package proto

import (
	"errors"
	"strconv"

	"github.com/marcus/hilltop/internal/cryptokit"
)

// A file travels beside the log, never in it. Its sender seals it with a key
// made for that file alone and gives it to the server in pieces. The key, the
// name and the type travel inside the message that carries it, so the server
// learns only who may fetch a file, how big it is and when it was sent.

const (
	// PieceBytes is how much of a file each piece holds before sealing. Small
	// enough to get through on a slow connection and to send again cheaply.
	PieceBytes = 1 << 20
	// PieceExtra is what sealing adds to a piece: a nonce and a tag.
	PieceExtra = 12 + 16
	// FileBytes is the largest file the server keeps. A larger one goes straight
	// from whoever has it to whoever opens it, and the server only passes it on.
	FileBytes = 100 << 20
	// StraightBytes is the largest that goes straight. More than that is no file
	// but someone making things up.
	StraightBytes = 1 << 40
	// MessageFiles is the most files one message carries.
	MessageFiles = 30
	// FileDays is how long the server keeps a file after it is sent.
	FileDays = 30
	// PictureBytes is the largest file a card carries.
	PictureBytes = 256 << 10
)

// Refusals about files. None of them says anything about the caller's seat.
const (
	// The server does not have the file: it ran out, it was never finished, or
	// it belongs to a message this seat cannot see. All look the same.
	ErrFileGone = "file_gone"
	// The server has no room for more files. Messages still go.
	ErrFilesFull = "files_full"
	// This chat holds as many files as one chat may.
	ErrChatFilesFull = "chat_files_full"
	// Nobody who has the file is connected.
	ErrNobody = "nobody"
	// No piece came or went for a while. Ask for it again.
	ErrNotYet = "not_yet"
	// The server has passed on as much as it may today.
	ErrDayFull = "day_full"
)

// AskFile asks everyone in the chat for a file the server doesn't keep, from
// piece Next on. Whoever has it takes the ask and gives the pieces, which are
// sealed like any other file's.
type AskFile struct {
	File string `json:"file"`
	Next int    `json:"next"`
}

// Ask is one that was made. Streams tell everyone in the chat.
type Ask struct {
	ID   string `json:"id"`
	Chat string `json:"chat"`
	AskFile
}

// BeginFile reserves room for a file. Size is the file's own size, before
// sealing. Repeating it says how far an interrupted upload got.
type BeginFile struct {
	ID   string `json:"id"`
	Size int64  `json:"size"`
}

// FileProgress says which piece the server wants next. When Next equals
// Pieces(size) it has the whole file.
type FileProgress struct {
	Next int `json:"next"`
}

// Health is what a server says about itself. Files is the largest file it
// takes, and missing from one that takes none.
type Health struct {
	Hilltop  string `json:"hilltop"`
	Protocol int    `json:"protocol"`
	Files    int64  `json:"files,omitempty"`
	// Straight means it passes on larger ones without keeping them.
	Straight bool `json:"straight,omitempty"`
	Accounts int  `json:"accounts,omitempty"`
	// Groups means a chat here can have other chats beside it.
	Groups int `json:"groups,omitempty"`
	// Invitations means someone with an account here can be invited by username.
	Invitations int `json:"invitations,omitempty"`
	// Deletes means a post can delete earlier ones.
	Deletes int `json:"deletes,omitempty"`
	// Pictures means a card can carry files, which stay as long as it has them.
	Pictures int `json:"pictures,omitempty"`
	// Icons means it keeps an icon for a group.
	Icons int `json:"icons,omitempty"`
	// Art means the group keeps picture reactions.
	Art   int  `json:"art,omitempty"`
	Email bool `json:"email,omitempty"`
	// Push lists the push environments it can send to: production or sandbox.
	Push []string `json:"push,omitempty"`
}

// Pieces is how many pieces a file of this size is sent in. An empty file is
// one empty piece, so that it is sealed like any other.
func Pieces(size int64) int {
	if size <= 0 {
		return 1
	}
	return int((size + PieceBytes - 1) / PieceBytes)
}

// PieceSize is how long sealed piece n of a file of this size is.
func PieceSize(size int64, n int) int64 {
	return min(PieceBytes, max(size-int64(n)*PieceBytes, 0)) + PieceExtra
}

// SealedSize is how much room a file takes on the server.
func SealedSize(size int64) int64 { return size + int64(Pieces(size))*PieceExtra }

// pieceContext binds a piece to its file, its place and the file's length, so
// pieces cannot be swapped, dropped, repeated or cut short.
func pieceContext(chat, id string, n int, size int64) string {
	return "hilltop/m1/file\n" + chat + "\n" + id + "\n" + strconv.Itoa(n) + "\n" + strconv.FormatInt(size, 10)
}

func SealPiece(key []byte, chat, id string, n int, size int64, plain []byte) ([]byte, error) {
	return cryptokit.Seal(key, plain, pieceContext(chat, id, n, size))
}

func OpenPiece(key []byte, chat, id string, n int, size int64, sealed []byte) ([]byte, error) {
	if int64(len(sealed)) != PieceSize(size, n) {
		return nil, errors.New("piece has the wrong length")
	}
	return cryptokit.Open(key, sealed, pieceContext(chat, id, n, size))
}
