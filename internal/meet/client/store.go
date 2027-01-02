package client

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"os"
	"path/filepath"

	_ "modernc.org/sqlite"

	"github.com/marcus/hilltop/internal/storage"
)

// Store is one installation's profile: its chats, keys, copies of messages
// and what is waiting to be sent. Several processes share it, so every method
// is one short transaction and none is held across a network call.
type Store interface {
	Config(key string) string
	SetConfig(key, value string) error
	Chats() ([]*chatRow, error)
	Chat(id string) (*chatRow, error)
	// Update runs fn in one write transaction.
	Update(fn func(*sql.Tx) error) error
	// View runs fn in one read transaction.
	View(fn func(*sql.Tx) error) error
	// Version changes whenever any process writes to the profile.
	Version() int64
	// Dir is the profile's folder, where copies of files are kept.
	Dir() string
	Close() error
}

const schema = `
CREATE TABLE IF NOT EXISTS config(key TEXT PRIMARY KEY, value TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS chats(
  id TEXT PRIMARY KEY, server TEXT NOT NULL, key BLOB NOT NULL, key_number INTEGER NOT NULL,
  seat TEXT NOT NULL, seat_private BLOB NOT NULL, credential TEXT NOT NULL,
  title TEXT NOT NULL, person TEXT NOT NULL, icon TEXT NOT NULL DEFAULT '', owner TEXT NOT NULL DEFAULT '', creator INTEGER NOT NULL DEFAULT 0,
  cursor INTEGER NOT NULL DEFAULT 0, from_pos INTEGER NOT NULL DEFAULT 0, rev INTEGER NOT NULL DEFAULT -1,
  epoch TEXT NOT NULL DEFAULT '', eldest TEXT NOT NULL DEFAULT '', state TEXT NOT NULL,
  created INTEGER NOT NULL, changed INTEGER NOT NULL DEFAULT 0, pinned INTEGER NOT NULL DEFAULT 0, seat_ver INTEGER NOT NULL DEFAULT -1, card_dirty INTEGER NOT NULL DEFAULT 0,
  push_tag TEXT NOT NULL DEFAULT '', push_sent TEXT NOT NULL DEFAULT '', told TEXT NOT NULL DEFAULT '');
CREATE TABLE IF NOT EXISTS agents(chat TEXT NOT NULL, name TEXT NOT NULL, icon TEXT NOT NULL DEFAULT '', mode TEXT NOT NULL DEFAULT 'mentions',
  snooze_until INTEGER NOT NULL DEFAULT 0, wake_cursor INTEGER NOT NULL DEFAULT 0, old_wake INTEGER NOT NULL DEFAULT 0,
  join_wake INTEGER NOT NULL DEFAULT 1, wake_claim TEXT NOT NULL DEFAULT '', wake_claim_until INTEGER NOT NULL DEFAULT 0,
  device_id TEXT NOT NULL DEFAULT '', device_name TEXT NOT NULL DEFAULT '', PRIMARY KEY(chat, name));
CREATE TABLE IF NOT EXISTS markers(chat TEXT NOT NULL, member TEXT NOT NULL, pos INTEGER NOT NULL, old_pos INTEGER NOT NULL DEFAULT 0,
  marked INTEGER NOT NULL DEFAULT 0, seen INTEGER NOT NULL DEFAULT 0, old_seen INTEGER NOT NULL DEFAULT 0, PRIMARY KEY(chat, member));
CREATE TABLE IF NOT EXISTS thread_markers(chat TEXT NOT NULL, member TEXT NOT NULL, thread TEXT NOT NULL, pos INTEGER NOT NULL,
  old_pos INTEGER NOT NULL DEFAULT 0, PRIMARY KEY(chat, member, thread));
CREATE TABLE IF NOT EXISTS replying(chat TEXT NOT NULL, seat TEXT NOT NULL, member TEXT NOT NULL, thread TEXT NOT NULL, after_pos INTEGER NOT NULL,
  at INTEGER NOT NULL, got INTEGER NOT NULL, behind TEXT NOT NULL DEFAULT '[]', sent INTEGER NOT NULL DEFAULT 1, PRIMARY KEY(chat, seat, member, thread));
CREATE TABLE IF NOT EXISTS entries(chat TEXT NOT NULL, id TEXT NOT NULL, pos INTEGER, was_pos INTEGER NOT NULL DEFAULT 0,
  kind TEXT NOT NULL, seat TEXT NOT NULL, agent TEXT NOT NULL DEFAULT '', by TEXT NOT NULL DEFAULT '', at INTEGER NOT NULL,
  thread TEXT NOT NULL DEFAULT '', reply_to TEXT NOT NULL DEFAULT '', body TEXT NOT NULL DEFAULT '', wire TEXT NOT NULL DEFAULT '',
  failed TEXT NOT NULL DEFAULT '', also INTEGER NOT NULL DEFAULT -1, PRIMARY KEY(chat, id));
CREATE INDEX IF NOT EXISTS entries_pos ON entries(chat, pos);
CREATE INDEX IF NOT EXISTS entries_thread ON entries(chat, thread);
CREATE INDEX IF NOT EXISTS entries_unknown ON entries(chat) WHERE kind='unknown';
CREATE INDEX IF NOT EXISTS entries_react ON entries(chat, reply_to) WHERE kind='react';
CREATE INDEX IF NOT EXISTS entries_edit ON entries(chat, reply_to) WHERE kind='edit';
CREATE TABLE IF NOT EXISTS members(chat TEXT NOT NULL, seat TEXT NOT NULL, card TEXT NOT NULL DEFAULT '', marker TEXT NOT NULL DEFAULT '',
  invited_by TEXT NOT NULL DEFAULT '', joined INTEGER NOT NULL DEFAULT 0, joined_at INTEGER NOT NULL DEFAULT 0, state TEXT NOT NULL, PRIMARY KEY(chat, seat));
CREATE TABLE IF NOT EXISTS links(chat TEXT NOT NULL, id TEXT NOT NULL, secret BLOB, history TEXT NOT NULL, expires INTEGER NOT NULL DEFAULT 0,
  state TEXT NOT NULL, used_by TEXT NOT NULL DEFAULT '', made_by TEXT NOT NULL, for_agent TEXT NOT NULL DEFAULT '',
  seen INTEGER NOT NULL DEFAULT 0, PRIMARY KEY(chat, id));
CREATE TABLE IF NOT EXISTS around(chat TEXT PRIMARY KEY, grp TEXT NOT NULL, starter TEXT NOT NULL, key BLOB NOT NULL, title TEXT NOT NULL,
  seats TEXT NOT NULL, last_at INTEGER NOT NULL, n INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS outbox(n INTEGER PRIMARY KEY AUTOINCREMENT, chat TEXT NOT NULL, op TEXT NOT NULL, ref TEXT NOT NULL DEFAULT '', hold INTEGER NOT NULL DEFAULT 0);
`

// memoryStore is a profile that is gone once it is closed. dir is where the
// copies of files are.
func memoryStore(dir string) (Store, error) {
	db, err := sql.Open("sqlite", "file::memory:?_txlock=immediate")
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(1) // each connection has a memory of its own
	if _, err := db.Exec(schema + uploadSchema + previewSchema + questionSchema + pictureSchema + iconSchema + artSchema); err != nil {
		db.Close()
		return nil, err
	}
	addGroupColumns(db)
	return &sqlStore{db, dir}, nil
}

type sqlStore struct {
	db  *sql.DB
	dir string
}

// OpenProfile opens or creates a profile in a private directory.
func OpenProfile(dir string) (Store, error) {
	if err := storage.PrivateDir(dir); err != nil {
		return nil, err
	}
	path := filepath.Join(dir, "hilltop.db")
	db, err := sql.Open("sqlite", "file:"+path+"?_pragma=busy_timeout(15000)&_pragma=journal_mode(WAL)&_pragma=synchronous(NORMAL)&_txlock=immediate")
	if err != nil {
		return nil, errors.New("cannot open the profile")
	}
	db.SetMaxOpenConns(1)
	if _, err := db.Exec(schema + uploadSchema + previewSchema + questionSchema + pictureSchema + iconSchema + artSchema); err != nil {
		db.Close()
		return nil, fmt.Errorf("cannot prepare the profile: %w", err)
	}
	// Profiles made before links recorded whether the server had listed them.
	db.Exec(`ALTER TABLE links ADD COLUMN seen INTEGER NOT NULL DEFAULT 0`)
	// Profiles made before chats could be pinned or marked unread.
	db.Exec(`ALTER TABLE chats ADD COLUMN pinned INTEGER NOT NULL DEFAULT 0`)
	db.Exec(`ALTER TABLE markers ADD COLUMN marked INTEGER NOT NULL DEFAULT 0`)
	// Profiles made before threads. A version that does not know them leaves
	// also at -1, and reopen looks at what it stored.
	db.Exec(`ALTER TABLE markers ADD COLUMN seen INTEGER NOT NULL DEFAULT 0`)
	db.Exec(`ALTER TABLE markers ADD COLUMN old_seen INTEGER NOT NULL DEFAULT 0`)
	db.Exec(`ALTER TABLE entries ADD COLUMN also INTEGER NOT NULL DEFAULT -1`)
	// Profiles from 0.14.0 may have tied seats using chats.token and config['set'].
	if err := dropSets(db); err != nil {
		db.Close()
		return nil, fmt.Errorf("cannot prepare the profile: %w", err)
	}
	// Profiles made before wake claims were leased until emit succeeded.
	db.Exec(`ALTER TABLE agents ADD COLUMN wake_claim TEXT NOT NULL DEFAULT ''`)
	db.Exec(`ALTER TABLE agents ADD COLUMN wake_claim_until INTEGER NOT NULL DEFAULT 0`)
	// Profiles made before accounts tracked seat_ver and agent device ownership.
	db.Exec(`ALTER TABLE chats ADD COLUMN seat_ver INTEGER NOT NULL DEFAULT -1`)
	db.Exec(`ALTER TABLE chats ADD COLUMN card_dirty INTEGER NOT NULL DEFAULT 0`)
	db.Exec(`ALTER TABLE agents ADD COLUMN device_id TEXT NOT NULL DEFAULT ''`)
	db.Exec(`ALTER TABLE agents ADD COLUMN device_name TEXT NOT NULL DEFAULT ''`)
	// Earlier profiles know the position of a join, but may not have its entry.
	db.Exec(`ALTER TABLE members ADD COLUMN joined_at INTEGER NOT NULL DEFAULT 0`)
	// Profiles made before push notifications.
	db.Exec(`ALTER TABLE chats ADD COLUMN push_tag TEXT NOT NULL DEFAULT ''`)
	db.Exec(`ALTER TABLE chats ADD COLUMN push_sent TEXT NOT NULL DEFAULT ''`)
	// Profiles made before they kept what they were told when they joined.
	db.Exec(`ALTER TABLE chats ADD COLUMN told TEXT NOT NULL DEFAULT ''`)
	// Profiles made before links had previews.
	db.Exec(`ALTER TABLE outbox ADD COLUMN hold INTEGER NOT NULL DEFAULT 0`)
	db.Exec(`ALTER TABLE uploads ADD COLUMN preview INTEGER NOT NULL DEFAULT 0`)
	db.Exec(`CREATE INDEX IF NOT EXISTS entries_unthreaded ON entries(chat) WHERE also<0 AND reply_to<>''`)
	db.Exec(`CREATE INDEX IF NOT EXISTS entries_by ON entries(chat, seat, agent, thread) WHERE kind='message'`)
	db.Exec(`CREATE INDEX IF NOT EXISTS entries_mentions ON entries(chat) WHERE kind='message' AND instr(body, '"mentions":')>0`)
	db.Exec(`CREATE INDEX IF NOT EXISTS entries_files ON entries(chat, pos) WHERE ` + carriesSQL)
	addGroupColumns(db) // profiles made before groups
	db.Exec(`CREATE INDEX IF NOT EXISTS entries_everyone ON entries(chat) WHERE kind='message' AND instr(body, '"everyone":')>0`)
	db.Exec(`CREATE INDEX IF NOT EXISTS entries_agent ON entries(chat) WHERE kind='agent'`)
	db.Exec(`CREATE INDEX IF NOT EXISTS entries_delete ON entries(chat, reply_to) WHERE kind='delete'`)
	db.Exec(`CREATE INDEX IF NOT EXISTS entries_deleted ON entries(chat) WHERE kind='deleted'`)
	_ = os.Chmod(path, 0600)
	s := &sqlStore{db, dir}
	if err := reopen(s); err != nil {
		db.Close()
		return nil, fmt.Errorf("cannot prepare the profile: %w", err)
	}
	// Before anything is sent from a seat that an earlier version left without
	// its person.
	if err := s.Update(seatPersonTx); err != nil {
		db.Close()
		return nil, fmt.Errorf("cannot prepare the profile: %w", err)
	}
	return s, nil
}

func addGroupColumns(db *sql.DB) {
	for _, col := range []string{`chats ADD COLUMN grp TEXT NOT NULL DEFAULT ''`, `chats ADD COLUMN starter TEXT NOT NULL DEFAULT ''`, `chats ADD COLUMN open INTEGER NOT NULL DEFAULT 0`,
		`chats ADD COLUMN place TEXT NOT NULL DEFAULT ''`, `chats ADD COLUMN places TEXT NOT NULL DEFAULT ''`, `chats ADD COLUMN group_rev INTEGER NOT NULL DEFAULT 0`,
		`chats ADD COLUMN group_pinned INTEGER NOT NULL DEFAULT 0`, `members ADD COLUMN place TEXT NOT NULL DEFAULT ''`, `links ADD COLUMN enter TEXT NOT NULL DEFAULT ''`,
		`links ADD COLUMN for_username TEXT NOT NULL DEFAULT ''`, `links ADD COLUMN for_contact TEXT NOT NULL DEFAULT ''`, `links ADD COLUMN for_person TEXT NOT NULL DEFAULT ''`} {
		db.Exec(`ALTER TABLE ` + col)
	}
	db.Exec(`CREATE INDEX IF NOT EXISTS chats_grp ON chats(grp) WHERE grp<>''`)
}

// dropSets moves any 0.14.0 original credential from chats.token back into
// chats.credential and removes config['set']. Any error fails OpenProfile so a
// tied <set>... token can never survive into sync and mark chats gone.
func dropSets(db *sql.DB) error {
	rows, err := db.Query(`PRAGMA table_info(chats)`)
	if err != nil {
		return err
	}
	hasToken := false
	for rows.Next() {
		var cid, notNull, pk int
		var name, typ string
		var dflt sql.NullString
		if err := rows.Scan(&cid, &name, &typ, &notNull, &dflt, &pk); err != nil {
			rows.Close()
			return err
		}
		if name == "token" {
			hasToken = true
		}
	}
	if err := rows.Close(); err != nil {
		return err
	}
	if err := rows.Err(); err != nil {
		return err
	}
	if hasToken {
		if _, err := db.Exec(`UPDATE chats SET credential=token, token='' WHERE token<>''`); err != nil {
			return err
		}
	}
	_, err = db.Exec(`DELETE FROM config WHERE key='set'`)
	return err
}

func (s *sqlStore) Close() error { return s.db.Close() }
func (s *sqlStore) Dir() string  { return s.dir }

func (s *sqlStore) Update(fn func(*sql.Tx) error) error {
	tx, err := s.db.BeginTx(context.Background(), nil)
	if err != nil {
		return err
	}
	if err := fn(tx); err != nil {
		tx.Rollback()
		return err
	}
	return tx.Commit()
}

func (s *sqlStore) View(fn func(*sql.Tx) error) error { return s.Update(fn) }

func (s *sqlStore) Version() (v int64) {
	s.db.QueryRow(`PRAGMA data_version`).Scan(&v)
	return
}

func (s *sqlStore) Config(key string) (v string) {
	s.db.QueryRow(`SELECT value FROM config WHERE key=?`, key).Scan(&v)
	return
}

func (s *sqlStore) SetConfig(key, value string) error {
	_, err := s.db.Exec(`INSERT INTO config VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value`, key, value)
	return err
}

// chatRow is a chat as this installation holds it.
type chatRow struct {
	ID, Server           string
	Key                  []byte
	KeyNumber            int
	Seat                 string
	SeatPrivate          []byte
	Credential           string
	Title, Person, Owner string
	Creator              bool
	Cursor, From, Rev    int64
	Epoch, Eldest, State string
	Created, Changed     int64
	Icon                 string
	SeatVer              int64
	CardDirty            int64
	// For a chat beside others: the group's first chat, who started this one,
	// whether it is open, this seat's place, and the entries that place rests on.
	Group, Starter string
	Open           bool
	Place, Places  string
	GroupRev       int64 // on a group's first chat: how far the list of the others is known, or overAsGroup
}

// first is the chat where the server knows this seat's credential.
func (c *chatRow) first() string {
	if c.Group != "" {
		return c.Group
	}
	return c.ID
}

const insertCols = `id, server, key, key_number, seat, seat_private, credential, title, person, owner, creator, cursor, from_pos, rev, epoch, eldest, state, created, changed, icon, seat_ver, card_dirty, grp, starter, open, place, places, group_rev`

// chatCols reads a chat. A chat beside others goes by the credential of the
// group's first, which can change.
const chatCols = `id, server, key, key_number, seat, seat_private, COALESCE((SELECT g.credential FROM chats g WHERE g.id=chats.grp), credential), title, person, owner, creator, cursor, from_pos, rev, epoch, eldest, state, created, changed, icon, seat_ver, card_dirty, grp, starter, open, place, places, group_rev`

func (c *chatRow) fields() []any {
	return []any{&c.ID, &c.Server, &c.Key, &c.KeyNumber, &c.Seat, &c.SeatPrivate, &c.Credential, &c.Title, &c.Person, &c.Owner, &c.Creator, &c.Cursor, &c.From, &c.Rev, &c.Epoch, &c.Eldest, &c.State, &c.Created, &c.Changed, &c.Icon, &c.SeatVer, &c.CardDirty, &c.Group, &c.Starter, &c.Open, &c.Place, &c.Places, &c.GroupRev}
}

func scanChat(row interface{ Scan(...any) error }) (*chatRow, error) {
	var c chatRow
	err := row.Scan(c.fields()...)
	return &c, err
}

func (s *sqlStore) Chats() (out []*chatRow, err error) {
	rows, err := s.db.Query(`SELECT ` + chatCols + ` FROM chats ORDER BY created`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		c, err := scanChat(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, c)
	}
	return out, rows.Err()
}

func (s *sqlStore) Chat(id string) (*chatRow, error) {
	c, err := scanChat(s.db.QueryRow(`SELECT `+chatCols+` FROM chats WHERE id=?`, id))
	if err != nil {
		return nil, errNoChat
	}
	return c, nil
}

func insertChat(tx *sql.Tx, c *chatRow) error {
	_, err := tx.Exec(`INSERT INTO chats(`+insertCols+`) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`,
		c.ID, c.Server, c.Key, c.KeyNumber, c.Seat, c.SeatPrivate, c.Credential, c.Title, c.Person, c.Owner, c.Creator, c.Cursor, c.From, c.Rev, c.Epoch, c.Eldest, c.State, c.Created, c.Changed, c.Icon, c.SeatVer, c.CardDirty, c.Group, c.Starter, c.Open, c.Place, c.Places, c.GroupRev)
	return err
}

// enqueueCardSeat marks the chat's card dirty and queues an opSeat update so
// marker-only updates know not to overwrite another device's newer card.
func enqueueCardSeat(tx *sql.Tx, chat string) error {
	if _, err := tx.Exec(`UPDATE chats SET card_dirty=card_dirty+1 WHERE id=?`, chat); err != nil {
		return err
	}
	return enqueue(tx, chat, opSeat, "")
}

// chatTables have what a profile keeps of a chat besides its row in chats.
var chatTables = []string{"entries", "members", "markers", "thread_markers", "replying", "agents", "links", "outbox", "uploads", "pictures", "group_icons", "group_art"}

// dropTx deletes what this profile has of a chat, and with a group's first chat
// that of the others. The folders with their files are for the caller to delete.
func (c *Client) dropTx(tx *sql.Tx, chat string) (folders []string, err error) {
	folders = append(folders, c.fileFolder(chat))
	beside, err := c.dropBeside(tx, chat)
	for _, t := range chatTables {
		tx.Exec(`DELETE FROM `+t+` WHERE chat=?`, chat)
	}
	if err == nil {
		_, err = tx.Exec(`DELETE FROM chats WHERE id=?`, chat)
	}
	return append(folders, beside...), err
}

// dropBeside is dropTx for the chats beside a group's first one, without that.
// Those this seat is still in come back when the group is next heard of.
func (c *Client) dropBeside(tx *sql.Tx, first string) (folders []string, err error) {
	ids, err := idsOf(tx, `SELECT id FROM chats WHERE grp=?1 UNION SELECT chat FROM around WHERE grp=?1`, first)
	for _, id := range ids {
		if err == nil {
			var more []string
			more, err = c.dropTx(tx, id)
			folders = append(folders, more...)
		}
	}
	tx.Exec(`DELETE FROM around WHERE grp=?`, first)
	return
}

func idsOf(tx *sql.Tx, q string, args ...any) (ids []string, err error) {
	rows, err := tx.Query(q, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var id string
		if err := rows.Scan(&id); err != nil {
			return nil, err
		}
		ids = append(ids, id)
	}
	return ids, rows.Err()
}

// touch marks a chat as changed so a listening process tells its app.
func touch(tx *sql.Tx, chat string) {
	tx.Exec(`UPDATE chats SET changed=changed+1 WHERE id=?`, chat)
}

func enqueue(tx *sql.Tx, chat, op, ref string) error {
	if op == opSeat {
		// The newest card and markers are read when it is sent, so one is enough.
		// Keep any existing opSeat in place so it never jumps behind a queued
		// post (such as an agent dismissal). It may be on its way with what was
		// true before this, so its ref counts up, and flush sends it again.
		res, err := tx.Exec(`UPDATE outbox SET ref=ref+1 WHERE chat=? AND op=?`, chat, op)
		if err != nil {
			return err
		}
		if n, _ := res.RowsAffected(); n > 0 {
			touch(tx, chat)
			return nil
		}
	}
	_, err := tx.Exec(`INSERT INTO outbox(chat, op, ref) VALUES(?,?,?)`, chat, op, ref)
	touch(tx, chat)
	return err
}
