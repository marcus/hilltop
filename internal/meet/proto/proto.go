// Package proto holds what the Hilltop server and its clients agree on: the
// JSON shapes on the wire, how a link's secret is split, and how a seat seals
// and signs what it writes. docs/guides/active/meeting-protocol.md describes it.
package proto

import (
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"net"
	"net/url"
	"strconv"
	"strings"

	"github.com/marcus/hilltop/internal/cryptokit"
)

// Kinds of log entry. The server writes the membership kinds itself. A post is
// opaque to it.
const (
	Post    = "post"
	Joined  = "joined"
	Left    = "left"
	Removed = "removed"
)

// Refusals. Each is the "error" field of a non-200 response.
const (
	ErrNotFound    = "not_found"    // no such chat or link, or no seat in it
	ErrRemoved     = "removed"      // this seat was removed from the chat
	ErrLeft        = "left"         // this seat left the chat
	ErrLinkUsed    = "link_used"    // someone already joined with this link
	ErrLinkRevoked = "link_revoked" // whoever made the link cancelled it
	ErrLinkExpired = "link_expired"
	ErrForbidden   = "forbidden" // a member, but not allowed to do this
	ErrConflict    = "conflict"  // the ID is taken by something else
	ErrTooLarge    = "too_large"
	ErrFull        = "chat_full" // the chat reached its storage ceiling
	ErrLimited     = "rate_limited"
	ErrBadRequest  = "bad_request"
	ErrOnlyChat    = "only_chat" // a seat that can only chat brings nobody in
	// The request named an epoch the server is no longer in: it has been
	// restored from a snapshot. Nothing was done.
	ErrRestored = "restored"
)

// Sealed is anything encrypted with the chat key. K numbers the key so a later
// version can rotate it. S is the writing seat's signature.
type Sealed struct {
	K int    `json:"k"`
	C []byte `json:"c"`
	S []byte `json:"s,omitempty"`
}

type Entry struct {
	Pos  int64   `json:"pos"`
	ID   string  `json:"id"`
	Kind string  `json:"kind"`
	Seat string  `json:"seat"`
	By   string  `json:"by,omitempty"`
	At   int64   `json:"at"`
	Body *Sealed `json:"body,omitempty"`
	Sig  []byte  `json:"sig,omitempty"` // on left and removed: the leaver's or remover's signature
	// In a chat of a group a joined entry is a Place, signed by whoever gave it,
	// and Since is part of it. An ending names the place it ends.
	Since int64  `json:"since,omitempty"`
	Place string `json:"place,omitempty"`
	// Deletes are the posts this one deletes. Those have no body.
	Deletes []string `json:"deletes,omitempty"`
	// After is, when an agent's seat ends with its human's, that seat. Nobody
	// signs such an ending. The one it came after is signed.
	After string `json:"after,omitempty"`
	// GoesOn is, on a left entry, what EndRequest said of it.
	GoesOn string `json:"goes_on,omitempty"`
}

type Seat struct {
	ID        string  `json:"id"`
	Card      *Sealed `json:"card,omitempty"`
	Marker    *Sealed `json:"marker,omitempty"`
	InvitedBy string  `json:"invited_by,omitempty"`
	Joined    int64   `json:"joined"`
	State     string  `json:"state"` // in, left or removed
	Ver       int64   `json:"ver,omitempty"`
	Place     string  `json:"place,omitempty"` // in a chat of a group: the ID of its Place
	Since     int64   `json:"since,omitempty"` // and the time it reads from
	// OnlyChat is a seat that reads and writes, and brings nobody in. The group's
	// first chat says so, and it holds in all of them. OnlyChatAt is when that was
	// last said, on or off, by the server's clock.
	OnlyChat   bool  `json:"only_chat,omitempty"`
	OnlyChatAt int64 `json:"only_chat_at,omitempty"`
}

type Link struct {
	ID      string `json:"id"`
	MadeBy  string `json:"made_by"`
	History string `json:"history"` // now, all or seat
	Expires int64  `json:"expires"`
	State   string `json:"state"` // open, used, revoked or expired
	UsedBy  string `json:"used_by,omitempty"`
	// OnlyChat is a link whose guest can only chat.
	OnlyChat bool `json:"only_chat,omitempty"`
}

type CreateChat struct {
	Chat           string `json:"chat"`
	Seat           string `json:"seat"`
	CredentialHash string `json:"credential_hash"`
	Card           Sealed `json:"card"`
}

type CreateLink struct {
	ID        string `json:"id"`
	ProofHash string `json:"proof_hash"`
	Note      []byte `json:"note"`
	History   string `json:"history"`
	// OnlyChat is for a guest who can only chat. A server from before this ignores
	// it, so a client asks for Health.OnlyChat first.
	OnlyChat bool `json:"only_chat,omitempty"`
}

// PutOnlyChat says whether a seat can only chat. On has to be there, so that
// leaving it out is never taken for false. At is only for giving back what a
// restored server may have forgotten: when this was said, as Seat.OnlyChatAt had
// it. It counts if that is later than what the server has, and nobody has said
// anything of the seat since the restore.
type PutOnlyChat struct {
	On *bool  `json:"on"`
	At *int64 `json:"at,omitempty"`
}

type LookRequest struct {
	Proof string `json:"proof"`
}
type LookResponse struct {
	Chat    string `json:"chat"`
	Note    []byte `json:"note"`
	Expires int64  `json:"expires"`
}

type JoinRequest struct {
	Proof          string `json:"proof"`
	Seat           string `json:"seat"`
	CredentialHash string `json:"credential_hash"`
	Card           Sealed `json:"card"`
	Agent          bool   `json:"agent,omitempty"` // only agents sit there, and they belong to whoever made the link
}
type JoinResponse struct {
	Chat      string `json:"chat"`
	From      int64  `json:"from"`
	InvitedBy string `json:"invited_by"`
}

type PostRequest struct {
	ID   string `json:"id"`
	Body Sealed `json:"body"`
	// Files are the IDs of the files this post carries, all of them uploaded
	// by this seat. They can be fetched by whoever can read the post.
	Files []string `json:"files,omitempty"`
	// Silent sends no push for this post. Open streams still hear of it. A server
	// from before this ignores it.
	Silent bool `json:"silent,omitempty"`
	// Deletes are the IDs of earlier posts of this seat, whose bodies and files
	// go. They stay in the log without them.
	Deletes []string `json:"deletes,omitempty"`
}
type PostResponse struct {
	Pos int64 `json:"pos"`
}

type LogResponse struct {
	Head    int64   `json:"head"`
	Entries []Entry `json:"entries"`
}

type StateResponse struct {
	Epoch     string `json:"epoch"`
	PrevEpoch string `json:"prev_epoch,omitempty"`
	Base      int64  `json:"base"` // after a restore: positions up to here are unchanged
	Head      int64  `json:"head"`
	Rev       int64  `json:"rev"`
	Seat      string `json:"seat"`
	SeatVer   int64  `json:"seat_ver,omitempty"`
	From      int64  `json:"from"`
	Eldest    string `json:"eldest"` // the longest-standing seat that can do more than chat, who may remove others
	Seats     []Seat `json:"seats"`
	Links     []Link `json:"links"`
	// For a chat in a group: the group's first chat, who started this one, and
	// whether it is open. In is false for someone who only looks inside. Now is
	// the time for a Place that begins now.
	Group   string `json:"group,omitempty"`
	Starter string `json:"starter,omitempty"`
	Open    bool   `json:"open,omitempty"`
	In      bool   `json:"in,omitempty"`
	Now     int64  `json:"now,omitempty"`
	// Places are the caller's own and those it rests on, back to the starter's.
	// Whoever keeps them can come back after a restore.
	Places []Entry `json:"places,omitempty"`
	// Chats is, for the first chat of a group, as in ChatChange.
	Chats int64 `json:"chats,omitempty"`
	// Agent is what the server has been told of the caller's seat, as in
	// JoinRequest. A server from before that leaves it out.
	Agent *bool `json:"agent,omitempty"`
}

type PutSeat struct {
	Card   *Sealed `json:"card,omitempty"`
	Agent  *bool   `json:"agent,omitempty"`
	Marker *Sealed `json:"marker,omitempty"`
	On     *int64  `json:"on,omitempty"`
}

// EndRequest leaves (the seat itself signs) or removes (the eldest signs).
type EndRequest struct {
	Sig   []byte `json:"sig"`
	Place string `json:"place,omitempty"` // in a chat of a group, where Sig is by SignEndPlace
	// GoesOn is another seat of the same person, who gives up this one and stays.
	// Their agents are that seat's from now on.
	GoesOn string `json:"goes_on,omitempty"`
}

// ReplayRequest gives back entries a restored server has forgotten.
type ReplayRequest struct {
	Entries []Entry `json:"entries"`
	// For a chat in a group. Start starts it again if the server forgot it.
	// Places are those the caller's own rests on, as StateResponse has them, and
	// come before the rest. Boxes are the chat's key for each seat, when unlisted.
	Start  *StartChat        `json:"start,omitempty"`
	Places []Entry           `json:"places,omitempty"`
	Boxes  map[string][]byte `json:"boxes,omitempty"`
}

type StreamRequest struct {
	Chats         []StreamChat `json:"chats"`
	AccountDevice string       `json:"account_device,omitempty"`
}
type StreamChat struct {
	Chat       string `json:"chat"`
	Credential string `json:"credential"`
}

// StreamEvent says a chat moved, an account changed, or that this seat's or
// device's place ended. It never carries content. The first event of a stream
// has Ready set and one entry in Chats for each chat asked about.
type StreamEvent struct {
	Ready   bool           `json:"ready,omitempty"`
	Epoch   string         `json:"epoch,omitempty"`
	Chats   []ChatChange   `json:"chats,omitempty"`
	Account *AccountChange `json:"account,omitempty"`
	Asks    []Ask          `json:"asks,omitempty"`
}
type ChatChange struct {
	Chat string `json:"chat"`
	Head int64  `json:"head,omitempty"`
	Rev  int64  `json:"rev,omitempty"`
	Gone string `json:"gone,omitempty"` // a refusal code when the seat has no place
	// Chats goes up when the chats of this group that the seat may know change.
	Chats int64 `json:"chats,omitempty"`
}

type Error struct {
	Code    string `json:"error"`
	Message string `json:"message,omitempty"`
}

func (e *Error) Error() string {
	if e.Message != "" {
		return e.Message
	}
	return e.Code
}

// Note is what an inviter leaves for a guest, sealed with a key from the link.
// When Device is true, the link opens the maker's own unclaimed seat on another
// device instead of creating a new member.
type Note struct {
	Key       []byte `json:"key"`
	KeyNumber int    `json:"key_number"`
	Title     string `json:"title"`
	Inviter   string `json:"inviter"`
	// InviterIcon and Icons are opaque names an app draws: the inviter's, and
	// those already taken in the chat so a newcomer can choose another.
	InviterIcon string `json:"inviter_icon,omitempty"`
	// InviterSeat lets an app draw the same stand-in for an inviter without an
	// icon as it will inside the chat.
	InviterSeat string   `json:"inviter_seat,omitempty"`
	Icons       []string `json:"icons,omitempty"`
	// Group says that there are open chats beside this one, and Enter names the
	// one to go into after joining.
	Group bool   `json:"group,omitempty"`
	Enter string `json:"enter,omitempty"`
	// Device, SeatPrivate, Credential and Person are set on a one-time
	// seat-copy link that opens the maker's seat on another device.
	Device      bool   `json:"device,omitempty"`
	SeatPrivate []byte `json:"seat_private,omitempty"`
	Credential  string `json:"credential,omitempty"`
	Person      string `json:"person,omitempty"`
}

const SecretSize = 32

// LinkParts splits a link's secret into the ID the server files it under, the
// proof a guest shows, and the key that opens the note. None reveals another.
func LinkParts(secret []byte) (id, proof string, noteKey []byte, err error) {
	if len(secret) != SecretSize {
		return "", "", nil, errors.New("this is not a Hilltop link")
	}
	a, _ := cryptokit.Expand(secret, "hilltop/m1/link/id")
	b, _ := cryptokit.Expand(secret, "hilltop/m1/link/proof")
	c, _ := cryptokit.Expand(secret, "hilltop/m1/link/note")
	return hex.EncodeToString(a[:16]), hex.EncodeToString(b), c, nil
}

func SealNote(noteKey []byte, linkID string, plain []byte) ([]byte, error) {
	return cryptokit.Seal(noteKey, plain, "hilltop/m1/note/"+linkID)
}
func OpenNote(noteKey []byte, linkID string, sealed []byte) ([]byte, error) {
	return cryptokit.Open(noteKey, sealed, "hilltop/m1/note/"+linkID)
}

// FormatLink writes a link as a URL on its server with the secret in the
// fragment, which browsers and HTTP clients never send anywhere.
func FormatLink(server string, secret []byte) string {
	return strings.TrimRight(server, "/") + "/join#" + base64.RawURLEncoding.EncodeToString(secret)
}

func ParseLink(link string) (server string, secret []byte, err error) {
	bad := errors.New("this is not a Hilltop link")
	u, e := url.Parse(strings.TrimSpace(link))
	if e != nil {
		return "", nil, bad
	}
	// A link copied from a browser's address bar can come back as /join/#… once the page has loaded.
	u.Path = strings.TrimSuffix(u.Path, "/")
	if !strings.HasSuffix(u.Path, "/join") || u.RawQuery != "" || u.User != nil {
		return "", nil, bad
	}
	secret, e = base64.RawURLEncoding.DecodeString(u.Fragment)
	if e != nil || len(secret) != SecretSize {
		return "", nil, bad
	}
	server = u.Scheme + "://" + u.Host + strings.TrimSuffix(u.Path, "/join")
	if e := ValidServer(server); e != nil {
		return "", nil, e
	}
	return server, secret, nil
}

// ValidServer accepts HTTPS anywhere and plain HTTP only on this computer.
func ValidServer(raw string) error {
	u, e := url.Parse(raw)
	if e != nil || u.Host == "" || u.User != nil || u.RawQuery != "" || u.Fragment != "" {
		return errors.New("a server is an address such as https://chat.example.org")
	}
	if u.Scheme == "https" {
		return nil
	}
	if ip := net.ParseIP(u.Hostname()); u.Scheme == "http" && ip != nil && ip.IsLoopback() {
		return nil
	}
	return errors.New("a server must use https, or http on a loopback address")
}

// Purposes for sealing and signing. Each binds a ciphertext to its use.
const (
	ForEntry  = "entry"
	ForCard   = "card"
	ForMarker = "marker"
)

func context(purpose, chat, seat, id string, k int) string {
	return "hilltop/m1/" + purpose + "\n" + chat + "\n" + seat + "\n" + id + "\n" + strconv.Itoa(k)
}

// Seal encrypts plain with the chat key and signs it as seat. The chat, seat,
// purpose and entry ID are bound in, so a ciphertext cannot be replayed as
// another seat's or in another place.
func Seal(chatKey []byte, k int, private []byte, purpose, chat, seat, id string, plain []byte) (Sealed, error) {
	ctx := context(purpose, chat, seat, id, k)
	c, err := cryptokit.Seal(chatKey, plain, ctx)
	if err != nil {
		return Sealed{}, err
	}
	s, err := cryptokit.Sign(private, signed(ctx, c))
	if err != nil {
		return Sealed{}, err
	}
	return Sealed{K: k, C: c, S: s}, nil
}

func signed(ctx string, c []byte) []byte {
	h := sha256.Sum256(c)
	return append([]byte(ctx+"\n"), h[:]...)
}

// Signed reports whether seat signed this ciphertext for this place. The
// server checks it without the chat key. A seat's ID is its public key.
func Signed(s Sealed, purpose, chat, seat, id string) bool {
	pub, err := hex.DecodeString(seat)
	return err == nil && cryptokit.Verify(pub, signed(context(purpose, chat, seat, id, s.K), s.C), s.S)
}

// Open checks the signature, then decrypts.
func Open(chatKey []byte, s Sealed, purpose, chat, seat, id string) ([]byte, error) {
	if !Signed(s, purpose, chat, seat, id) {
		return nil, errors.New("signature does not match its seat")
	}
	return cryptokit.Open(chatKey, s.C, context(purpose, chat, seat, id, s.K))
}

// EpochHeader names the server's current life on every response. It changes
// when the server is restored from a snapshot.
const EpochHeader = "Hilltop-Epoch"

// EndID is the ID of the entry that records a seat leaving or being removed.
// It is fixed so that a replay after a restore lands once.
func EndID(chat, target string) string {
	h := sha256.Sum256([]byte("hilltop/m1/end-id\n" + chat + "\n" + target))
	return hex.EncodeToString(h[:16])
}

func endMessage(chat, actor, target string) []byte {
	return []byte("hilltop/m1/end\n" + chat + "\n" + actor + "\n" + target)
}

// SignEnd is actor's word that target's seat ends. Equal IDs mean leaving.
func SignEnd(private []byte, chat, actor, target string) ([]byte, error) {
	return cryptokit.Sign(private, endMessage(chat, actor, target))
}
func EndSigned(sig []byte, chat, actor, target string) bool {
	pub, err := hex.DecodeString(actor)
	return err == nil && cryptokit.Verify(pub, endMessage(chat, actor, target), sig)
}

func ValidID(s string, bytes int) bool {
	if len(s) != bytes*2 {
		return false
	}
	for _, c := range s {
		if !(c >= '0' && c <= '9' || c >= 'a' && c <= 'f') {
			return false
		}
	}
	return true
}
