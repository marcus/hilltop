package server

import "time"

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
	streamKeepAlive = 25 * time.Second
)
