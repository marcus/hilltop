package proto

import (
	"encoding/hex"
	"errors"
	"strings"

	"github.com/marcus/hilltop/internal/cryptokit"
)

// A push tells a phone that something happened and nothing else. The phone
// chooses a random tag for each chat, which is all that Apple carries, and
// finds out the rest from the chat itself.

// Push environments. A development build's addresses work only in the sandbox.
const (
	PushSandbox    = "sandbox"
	PushProduction = "production"
	PushAndroid    = "android"
)

// PutChatPush sets the calling device's push address for one chat.
// SnoozeUntil is when pushes start again, in Unix milliseconds.
type PutChatPush struct {
	Token       string `json:"token"`
	Environment string `json:"environment"`
	Tag         string `json:"tag"`
	SnoozeUntil int64  `json:"snooze_until,omitempty"`
}

// PutDevicePush sets where the calling account device hears that its person
// has read something on another one, and with a Tag, that someone invited them.
type PutDevicePush struct {
	Token       string `json:"token"`
	Environment string `json:"environment"`
	Tag         string `json:"tag,omitempty"`
}

// PushResponse says whether this server can send to that environment.
type PushResponse struct {
	Push bool `json:"push"`
}

// PutReadMark replaces the calling device's sealed read mark. Epoch is the
// server's, since positions can change after a restore.
type PutReadMark struct {
	Marker []byte `json:"marker"`
	Epoch  string `json:"epoch"`
}

// ReadMark is what another of the account's devices last said its person read.
type ReadMark struct {
	DeviceID  string `json:"device_id"`
	Marker    []byte `json:"marker"`
	UpdatedAt int64  `json:"updated_at"`
}

type ReadMarksResponse struct {
	Epoch string     `json:"epoch"`
	Marks []ReadMark `json:"marks"`
}

// PushToken checks a push address as an app reports it for the given
// environment. Apple addresses are hex and normalized to lower case; Android
// addresses from Google are opaque printable ASCII and keep their case.
func PushToken(token, env string) (string, bool) {
	env, ok := PushEnvironment(env)
	if !ok {
		return "", false
	}
	token = strings.TrimSpace(token)
	if env == PushAndroid {
		if len(token) < 16 || len(token) > 4096 {
			return "", false
		}
		if strings.ContainsFunc(token, func(r rune) bool { return r <= 0x20 || r >= 0x7f }) {
			return "", false
		}
		return token, true
	}
	token = strings.ToLower(token)
	if len(token) < 16 || len(token) > 512 {
		return "", false
	}
	_, err := hex.DecodeString(token)
	return token, err == nil
}

// PushEnvironment reads an environment's name. `development` is what an app's
// entitlement calls the sandbox.
func PushEnvironment(env string) (string, bool) {
	switch strings.ToLower(strings.TrimSpace(env)) {
	case PushProduction:
		return PushProduction, true
	case PushSandbox, "development":
		return PushSandbox, true
	case PushAndroid:
		return PushAndroid, true
	}
	return "", false
}

// ValidPushTag reports whether tag is 16 bytes in lowercase hex.
func ValidPushTag(tag string) bool { return ValidID(tag, 16) }

func readMarkContext(accountID, deviceID string) string {
	return "hilltop/m1/read-mark/" + accountID + "/" + deviceID
}

// SealReadMark seals what a device's person has read for their other devices.
func SealReadMark(vaultKey []byte, accountID, deviceID string, plain []byte) ([]byte, error) {
	if len(vaultKey) != cryptokit.KeySize || accountID == "" || deviceID == "" {
		return nil, errors.New("cannot seal a read mark without an account")
	}
	return cryptokit.Seal(vaultKey, plain, readMarkContext(accountID, deviceID))
}

func OpenReadMark(vaultKey []byte, accountID, deviceID string, sealed []byte) ([]byte, error) {
	return cryptokit.Open(vaultKey, sealed, readMarkContext(accountID, deviceID))
}
