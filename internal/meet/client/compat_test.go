package client

import (
	"context"
	"database/sql"
	"testing"

	"github.com/marcus/hilltop/internal/cryptokit"
)

// A 0.14.0 profile stores the original credential in chats.token, puts a
// <set>... bearer token in chats.credential, and keeps config['set']. Opening
// it must restore chats.credential from chats.token, clear chats.token, delete
// config['set'], and sync pending messages cleanly with the server.
func TestMigratesProfileFrom0140(t *testing.T) {
	ctx := context.Background()
	p := newPlace(t)
	c := p.person("Robin")
	dir := p.dirs[c]

	started, err := c.Start(ctx, "Tiny Kart", "", "", "")
	if err != nil {
		t.Fatal(err)
	}
	c.Sync(ctx, started.ID)

	// Queue a pending message while the server is down, then close the profile
	// and rewrite its database to look like a 0.14.0 profile with a tied seat.
	p.down.Store(true)
	if _, err := c.Send(ctx, started.ID, "", "Still here after upgrade", ""); err != nil {
		t.Fatal(err)
	}
	var origCred, seat string
	if err := c.Store.Update(func(tx *sql.Tx) error {
		if _, err := tx.Exec(`ALTER TABLE chats ADD COLUMN token TEXT NOT NULL DEFAULT ''`); err != nil {
			return err
		}
		if err := tx.QueryRow(`SELECT seat, credential FROM chats WHERE id=?`, started.ID).Scan(&seat, &origCred); err != nil {
			return err
		}
		fakeSetCred := cryptokit.ID() + "." + cryptokit.ID() + "." + cryptokit.Token() + ".sig." + seat
		if _, err := tx.Exec(`UPDATE chats SET token=?, credential=? WHERE id=?`, origCred, fakeSetCred, started.ID); err != nil {
			return err
		}
		_, err := tx.Exec(`INSERT OR REPLACE INTO config VALUES('set', '{"set":"abc"}')`)
		return err
	}); err != nil {
		t.Fatal(err)
	}
	if err := c.Store.Close(); err != nil {
		t.Fatal(err)
	}

	// Reopen as the current client and verify migration.
	reopened, err := OpenProfile(dir)
	if err != nil {
		t.Fatalf("OpenProfile on 0.14.0 profile: %v", err)
	}
	t.Cleanup(func() { reopened.Close() })

	var gotCred, gotToken string
	if err := reopened.View(func(tx *sql.Tx) error {
		return tx.QueryRow(`SELECT credential, token FROM chats WHERE id=?`, started.ID).Scan(&gotCred, &gotToken)
	}); err != nil {
		t.Fatal(err)
	}
	if gotCred != origCred || gotToken != "" {
		t.Fatalf("after migration: credential=%q token=%q, want credential=%q token=''", gotCred, gotToken, origCred)
	}
	if cfg := reopened.Config("set"); cfg != "" {
		t.Fatalf("config['set'] still present after migration: %q", cfg)
	}

	// Bring the server back and verify the migrated client syncs and delivers
	// the pending message cleanly.
	p.down.Store(false)
	c2 := New(reopened)
	c2.Sync(ctx, started.ID)
	msgs, err := c2.Messages(started.ID, 0, 10, "")
	if err != nil {
		t.Fatal(err)
	}
	found := false
	for _, m := range msgs {
		if m.Text == "Still here after upgrade" && m.Pos > 0 {
			found = true
		}
	}
	if !found {
		t.Fatalf("pending message was not synced after 0.14.0 migration: %+v", msgs)
	}
}
