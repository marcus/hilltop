package server

import (
	"time"

	"github.com/marcus/hilltop/internal/meet/proto"
)

// Every limit the server enforces, each with the abuse it prevents. Someone
// using Hilltop normally never meets one. There is no cap on members, agents
// or chats.
const (
	// One address starting chats in bulk to fill the disk.
	NewChatsPerHour = 120
	// Guessing link IDs or proofs. A real guest with a mistyped link fails once.
	FailedLinksPerTenMinutes = 30
	// One chat used as free storage. Counts log entries and link notes.
	ChatBytes = 2 << 30
	// One entry held in memory while it is checked. Long messages fit easily.
	EntryBytes = 1 << 20
	// A card holds names and a marker holds positions. Both stay small.
	CardBytes   = 64 << 10
	MarkerBytes = 64 << 10
	// A note holds a key, a title and a name.
	NoteBytes = 8 << 10
	// Any other request body.
	RequestBytes = 2 << 20
	// A replay returns many entries at once after a restore.
	ReplayBytes = 32 << 20
	// Open streams exhausting file descriptors, and chats named on one stream.
	// A stream with nothing to watch is closed once it has said so, so only
	// seats hold streams. One address holding them all: the ceiling per
	// address is far above a house or an office full of agents, which share
	// one address, and each of their installations needs one stream.
	Streams           = 4096
	StreamsPerAddress = 256
	// A request body sent a byte at a time to hold a connection open.
	BodyTime        = 30 * time.Second
	ChatsPerStream  = 2048
	LogPageEntries  = 500
	LogPageBytes    = 8 << 20
	LinkLife        = 14 * 24 * time.Hour
	DeviceLinkLife  = 10 * time.Minute
	streamKeepAlive = 25 * time.Second
)

// Files. They sit outside the database and can never use the room messages
// need.
const (
	// One file. A person sending a build or a recording stays under it.
	FileBytes = proto.FileBytes
	// How long a file is kept. Hilltop delivers files and does not store them.
	FileLife = proto.FileDays * 24 * time.Hour
	// The default for all files together, which `server run --files-space`
	// changes. Small enough for a small server.
	FilesSpace = 5 << 30
	// Files stop here however much room the flag gives them, because a full
	// disk would stop messages.
	DiskReserve = 2 << 30
	// One chat filling the server for everyone else.
	ChatFileBytes = 2 << 30
	// One address filling it through many chats.
	FileBytesPerHour = 2 << 30
	// An upload that was started and never sent in a message.
	UnsentFileLife = 24 * time.Hour
	// A card used to keep large files for good, or many of them. A seat with this
	// many agents that each have a picture is not a real one.
	PictureBytes = proto.PictureBytes
	CardFiles    = 256
	// What the smallest file counts for, with its row and its place on disk.
	smallestFile = 64 << 10
	// A piece sent a byte at a time. Long enough for one on a poor connection.
	PieceTime = 2 * time.Minute
	// Pieces arriving at once, in all and from one address.
	PiecesAtOnce           = 256
	PiecesAtOncePerAddress = 32
)

// Files passed straight on. Nothing of them is kept, so only the connection is
// used up.
const (
	// Everyone together, in a day. A stranger could otherwise run up a bill.
	PassedBytesPerDay = 100 << 30
	// Asks open at once, in all and from one address.
	Asks           = 4096
	AsksPerAddress = 32
	// Pieces waiting for the other side at once, in all and from one address,
	// at each end. One transfer has 8.
	MeetingAtOnce           = 1024
	MeetingAtOncePerAddress = 64
	// How long an ask waits for someone who has the file.
	TakeTime = 10 * time.Second
	// How long one request waits for the other side. Shorter than a proxy does.
	MeetTime = 25 * time.Second
	// An ask nobody has come back to.
	AskLife = time.Minute
)

// Accounts, devices, vault and QR pairing.
const (
	// One address registering accounts in bulk.
	NewAccountsPerHour = 30
	// Guessing account passwords by network address or by username.
	FailedLoginsPerTenMinutes        = 10
	FailedLoginsPerUserPerTenMinutes = 10
	// Separate allowance for an already-signed-in device proving its password
	// to remove another device or change the password, so a stranger guessing
	// passwords cannot lock the owner out.
	FailedPasswordPerDevicePerTenMinutes = 10
	// Largest sealed vault blob stored on the server.
	VaultBytes = 2 << 20
	// Request body limit for vault writes and account creation (base64 expands
	// a 2 MiB vault to ~2.7 MiB in JSON).
	AccountRequestBytes = 4 << 20
	// Usernames one account asks for in an hour, to look for them or to invite.
	// Trying names to see who is there, or pestering people. An invitation from
	// an app takes two or three, so inviting a whole team at once is fine.
	UsernamesPerHour = 120
	// Active (non-revoked) devices per account.
	MaxDevicesPerAccount = 64
	// QR pairing sessions expire quickly.
	PairingLife = 2 * time.Minute
	// Device label and kind limits.
	DeviceNameBytes  = 4 << 10
	DeviceKindBytes  = 32
	PairingNoteBytes = 4 << 10
)

// Email recovery.
const (
	// Both 6-digit verification/reset codes and one-time reset tokens expire quickly.
	EmailCodeLife  = 10 * time.Minute
	ResetTokenLife = 10 * time.Minute
	// Failed guesses allowed per code before it is invalidated and deleted.
	EmailCodeMaxAttempts = 5
	// Rate limits for starting and verifying email recovery codes.
	EmailStartsPerHour              = 10
	EmailStartsPerAccountPerHour    = 5
	EmailConfirmsPerTenMinutes      = 15
	EmailConfirmsPerDeviceTenMin    = 10
	ResetStartsPerTenMinutes        = 10
	ResetStartsPerIDPerTenMinutes   = 5
	ResetVerifiesPerTenMinutes      = 15
	ResetVerifiesPerIDPerTenMinutes = 10
	ResetFinishesPerTenMinutes      = 10
	// Concurrent asynchronous password-reset email sends allowed in flight.
	MaxConcurrentResetEmails = 16
)

// Push notifications.
const (
	// A sealed read mark holds positions in the chats read lately.
	ReadMarkBytes = 64 << 10
	// Pushes waiting or on their way. Past this, when Apple is out of reach
	// for long, new ones are dropped. Messages are never affected.
	PushesWaiting = 4096
	// Requests to Apple at once.
	PushesAtOnce = 8
	// Messages this close together make one push.
	PushCoalesce = 1500 * time.Millisecond
	// The wait before the one retry after a network failure or a 5xx.
	PushRetry = 5 * time.Second
)
