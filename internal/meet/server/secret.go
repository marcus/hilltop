package server

import (
	"bytes"
	"database/sql"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/storage"
)

// The server's secret seals what it keeps for each username. It lies beside the
// database and is in no snapshot, so a copy of the database alone can't be used
// to try out passwords. It needs a backup of its own. Without it nobody with a
// username on this server can add or remove a device.

const secretFile = "secret"

// ErrNoSecret says that the database was made with a secret that isn't there.
var ErrNoSecret = errors.New("the server's secret is missing or not the one it had")

// secretMark names a secret without giving it away. The database keeps it, so
// that a lost or wrong one is noticed.
func secretMark(secret []byte) string {
	return cryptokit.Hash("hilltop/m1/secret\n" + hex.EncodeToString(secret))
}

func markOf(db *sql.DB) (mark string, err error) {
	if err = db.QueryRow(`SELECT value FROM meta WHERE key='secret'`).Scan(&mark); err == sql.ErrNoRows {
		err = nil
	}
	return
}

// openSecret reads the secret, or makes one for a database that never had any.
func openSecret(db *sql.DB, dir string) ([]byte, error) {
	mark, err := markOf(db)
	if err != nil {
		return nil, err
	}
	secret, err := Secret(dir)
	if errors.Is(err, os.ErrNotExist) && mark == "" {
		secret = cryptokit.Random(32)
		if err = writeSecret(dir, secret); err != nil {
			return nil, err
		}
	}
	if err != nil || (mark != "" && mark != secretMark(secret)) {
		return nil, ErrNoSecret
	}
	_, err = db.Exec(`INSERT OR IGNORE INTO meta VALUES('secret', ?)`, secretMark(secret))
	return secret, err
}

// Secret reads a server's secret from its data directory.
func Secret(dir string) ([]byte, error) {
	path := filepath.Join(dir, secretFile)
	if _, err := os.Lstat(path); err != nil {
		return nil, err
	}
	b, err := storage.ReadPrivate(path)
	if err != nil {
		return nil, err
	}
	return readSecret(b)
}

func readSecret(b []byte) ([]byte, error) {
	secret, err := hex.DecodeString(string(bytes.TrimSpace(b)))
	if err != nil || len(secret) != 32 {
		return nil, errors.New("this is not a server's secret")
	}
	return secret, nil
}

func writeSecret(dir string, secret []byte) error {
	if err := storage.WritePrivate(filepath.Join(dir, secretFile), []byte(hex.EncodeToString(secret)+"\n")); err != nil {
		return fmt.Errorf("cannot write the server's secret: %w", err)
	}
	return nil
}

// RestoreSecret puts a secret back, before or after the database. A directory
// that has another one already, or a database made with another, is left alone.
func RestoreSecret(dir string, from io.Reader) error {
	b, err := io.ReadAll(io.LimitReader(from, 1024))
	if err != nil {
		return err
	}
	secret, err := readSecret(b)
	if err != nil {
		return err
	}
	if err := storage.PrivateDir(dir); err != nil {
		return err
	}
	path := filepath.Join(dir, "server.db")
	if _, err := os.Stat(path); err == nil {
		db, err := sql.Open("sqlite", "file:"+path+"?mode=ro&_pragma=busy_timeout(10000)")
		if err != nil {
			return errors.New("cannot open the server database")
		}
		defer db.Close()
		mark, err := markOf(db)
		if err != nil {
			return errors.New("cannot read the server database here")
		}
		if mark != "" && mark != secretMark(secret) {
			return errors.New("the server database here was made with another secret")
		}
	}
	if has, err := Secret(dir); err == nil && bytes.Equal(has, secret) {
		return nil
	} else if !errors.Is(err, os.ErrNotExist) {
		return errors.New("this directory has another secret. Move it aside first")
	}
	return writeSecret(dir, secret)
}
