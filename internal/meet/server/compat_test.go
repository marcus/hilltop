package server

import (
	"bufio"
	"bytes"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/meet/proto"
)

// A server database from 4881e1d has extra sets/statements/devices tables, a
// meta 'word' row, and extra columns on seats and links, with tied seats where
// seats.owner is set while seats.cred_hash remains intact. Opening it must
// succeed, /v1/health must omit sets, tied seats must still authenticate via
// cred_hash, and <set>... bearer tokens must be rejected with not_found so
// 0.14.0 clients automatically fall back to their original credential.
func TestOpensDatabaseFromSetsServer(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "server")
	db, err := Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	// Seed a chat and seat using the current schema, then upgrade the file to
	// match the 4881e1d schema with a tied seat.
	chat := cryptokit.ID()
	priv, pub, _ := cryptokit.SigningKey()
	seatID := hex.EncodeToString(pub)
	cred := cryptokit.Token()
	card, err := proto.Seal(cryptokit.Random(32), 1, priv, proto.ForCard, chat, seatID, "", []byte(`{"person":"Robin"}`))
	if err != nil {
		t.Fatal(err)
	}
	if _, err := db.CreateChat(proto.CreateChat{
		Chat:           chat,
		Seat:           seatID,
		CredentialHash: cryptokit.Hash(cred),
		Card:           card,
	}, 1000); err != nil {
		t.Fatal(err)
	}
	oldSQL := `
CREATE TABLE IF NOT EXISTS sets(id TEXT PRIMARY KEY, n INTEGER NOT NULL, hash TEXT NOT NULL, key TEXT NOT NULL, into_set TEXT NOT NULL, bytes INTEGER NOT NULL);
CREATE INDEX IF NOT EXISTS sets_into ON sets(into_set);
CREATE TABLE IF NOT EXISTS statements(set_id TEXT NOT NULL, n INTEGER NOT NULL, body BLOB NOT NULL, sig BLOB NOT NULL, PRIMARY KEY(set_id, n));
CREATE TABLE IF NOT EXISTS devices(set_id TEXT NOT NULL, id TEXT NOT NULL, out INTEGER NOT NULL DEFAULT 0, PRIMARY KEY(set_id, id));
ALTER TABLE seats ADD COLUMN owner TEXT NOT NULL DEFAULT '';
ALTER TABLE seats ADD COLUMN ver INTEGER NOT NULL DEFAULT 0;
ALTER TABLE seats ADD COLUMN through TEXT NOT NULL DEFAULT '';
ALTER TABLE links ADD COLUMN device TEXT NOT NULL DEFAULT '';
INSERT OR IGNORE INTO meta VALUES('word', 'old-secret');
INSERT INTO sets VALUES('deadbeef', 1, 'hash', 'key', '', 10);
UPDATE seats SET owner='some-owner-hash', ver=3 WHERE chat=? AND id=?;
`
	if _, err := db.db.Exec(oldSQL, chat, seatID); err != nil {
		t.Fatal(err)
	}
	if err := db.Close(); err != nil {
		t.Fatal(err)
	}

	// Reopen with the current server implementation.
	db, err = Open(dir)
	if err != nil {
		t.Fatalf("reopening 4881e1d database: %v", err)
	}
	t.Cleanup(func() { db.Close() })
	srv, err := New(db)
	if err != nil {
		t.Fatal(err)
	}
	h := httptest.NewServer(srv.Handler())
	t.Cleanup(h.Close)

	// /v1/health must omit "sets".
	res, err := http.Get(h.URL + "/v1/health")
	if err != nil {
		t.Fatal(err)
	}
	defer res.Body.Close()
	var health map[string]any
	if err := json.NewDecoder(res.Body).Decode(&health); err != nil {
		t.Fatal(err)
	}
	if _, has := health["sets"]; has {
		t.Fatalf("/v1/health still includes sets: %v", health)
	}

	// A 0.14.0 <set>... bearer credential must be rejected with not_found.
	setCred := cryptokit.ID() + "." + cryptokit.ID() + "." + cryptokit.Token() + ".sig." + seatID
	req, _ := http.NewRequest("GET", h.URL+"/v1/chats/"+chat+"/log", nil)
	req.Header.Set("Authorization", "Bearer "+setCred)
	r1, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer r1.Body.Close()
	var pe proto.Error
	json.NewDecoder(r1.Body).Decode(&pe)
	if r1.StatusCode != http.StatusNotFound || pe.Code != proto.ErrNotFound {
		t.Fatalf("set credential got %d %q, want 404 %q", r1.StatusCode, pe.Code, proto.ErrNotFound)
	}

	// The original credential stored in seats.cred_hash must still work.
	req2, _ := http.NewRequest("GET", h.URL+"/v1/chats/"+chat+"/log", nil)
	req2.Header.Set("Authorization", "Bearer "+cred)
	r2, err := http.DefaultClient.Do(req2)
	if err != nil {
		t.Fatal(err)
	}
	defer r2.Body.Close()
	if r2.StatusCode != http.StatusOK {
		t.Fatalf("original cred_hash auth got %d, want 200", r2.StatusCode)
	}

	// Creating a link on the old schema (with extra links.device column) must work.
	linkSecret := cryptokit.Random(32)
	linkID, proof, _, _ := proto.LinkParts(linkSecret)
	if _, err := db.AddLink(chat, cred, proto.CreateLink{ID: linkID, ProofHash: cryptokit.Hash(proof), Note: []byte("note"), History: "all"}, 2000); err != nil {
		t.Fatalf("adding link on migrated DB: %v", err)
	}
	// Verify the seat's row wasn't corrupted.
	var gotState string
	if err := db.tx(func(tx *sql.Tx) error {
		return tx.QueryRow(`SELECT state FROM seats WHERE chat=? AND id=?`, chat, seatID).Scan(&gotState)
	}); err != nil || gotState != "in" {
		t.Fatalf("seat state=%q err=%v", gotState, err)
	}

	// POST /v1/stream rejects <set>... with gone=not_found and accepts cred.
	streamFirst := func(c string) proto.StreamEvent {
		t.Helper()
		b, _ := json.Marshal(proto.StreamRequest{Chats: []proto.StreamChat{{Chat: chat, Credential: c}}})
		sr, err := http.Post(h.URL+"/v1/stream", "application/json", bytes.NewReader(b))
		if err != nil {
			t.Fatal(err)
		}
		defer sr.Body.Close()
		line, err := bufio.NewReader(sr.Body).ReadBytes('\n')
		if err != nil {
			t.Fatalf("reading stream first line: %v", err)
		}
		var ev proto.StreamEvent
		if err := json.Unmarshal(line, &ev); err != nil {
			t.Fatalf("decoding stream event %q: %v", line, err)
		}
		return ev
	}
	if ev := streamFirst(setCred); len(ev.Chats) != 1 || ev.Chats[0].Gone != proto.ErrNotFound {
		t.Fatalf("stream with set credential got %+v, want gone=%q", ev, proto.ErrNotFound)
	}
	if ev := streamFirst(cred); !ev.Ready || len(ev.Chats) != 1 || ev.Chats[0].Gone != "" {
		t.Fatalf("stream with original cred_hash got %+v, want ready without gone", ev)
	}

	// Snapshot -> Check -> Restore succeeds on the 4881e1d-schema database.
	var snap bytes.Buffer
	if err := Snapshot(dir, &snap); err != nil {
		t.Fatalf("snapshot of migrated DB: %v", err)
	}
	snapPath := filepath.Join(t.TempDir(), "snap.db")
	if err := os.WriteFile(snapPath, snap.Bytes(), 0600); err != nil {
		t.Fatal(err)
	}
	if rep := Check(snapPath); !rep.OK || rep.Seats != 1 || rep.Chats != 1 {
		t.Fatalf("check snapshot got %+v", rep)
	}
	restoreDir := filepath.Join(t.TempDir(), "restored")
	if rep, err := Restore(restoreDir, bytes.NewReader(snap.Bytes())); err != nil || !rep.OK {
		t.Fatalf("restore snapshot got rep=%+v err=%v", rep, err)
	}
	rdb, err := Open(restoreDir)
	if err != nil {
		t.Fatalf("open restored DB: %v", err)
	}
	t.Cleanup(func() { rdb.Close() })
	if _, err := rdb.Log(chat, cred, 0); err != nil {
		t.Fatalf("log on restored DB with original cred_hash: %v", err)
	}
}
