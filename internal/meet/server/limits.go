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
	// One address making up people in bulk to fill the disk. Every installation
	// is one, and a whole office may update its apps in the same hour.
	NewSetsPerHour = 600
	// One set doing so with statements, or making each request about it slow with
	// devices it has had. Either would take a person a lifetime. Past them, a
	// statement that takes a device off the list still fits.
	SetBytes       = 8 << 20
	SetDevicesEver = 1000
	// What a restored server is brought at once, which is usually all of them.
	StatementsBytes = 16 << 20
	// One request keeping everyone else waiting while its signatures are checked.
	// A person never comes near it, and more can come in another request.
	StatementsPerRequest = 1000
	// A person's set and those that became part of it, named in one request.
	ShowsPerRequest = 16
	// Guessing passwords. One network trying many people, many networks trying
	// one person, and someone holding a device that is signed in. At this pace the
	// commonest ten thousand passwords, which the app refuses, take two weeks.
	GuessesPerNetwork  = 60
	GuessesPerUsername = 30
	GuessesPerDevice   = 30
	// One address taking usernames in bulk, or asking which ones are taken.
	NewUsernamesPerHour = 60
	// A document lists a person's chats, and has room for thousands.
	DocumentBytes = proto.DocumentBytes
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
	// What the smallest file counts for, with its row and its place on disk.
	smallestFile = 64 << 10
	// A piece sent a byte at a time. Long enough for one on a poor connection.
	PieceTime = 2 * time.Minute
	// Pieces arriving at once, in all and from one address.
	PiecesAtOnce           = 256
	PiecesAtOncePerAddress = 32
)
