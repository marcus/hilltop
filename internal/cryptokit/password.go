package cryptokit

import "golang.org/x/crypto/argon2"

// Stretch turns a password into 32 bytes, slowly and with a lot of memory, so
// that guessing is slow too. The settings are part of every password there is
// and never change.
func Stretch(password, salt []byte) []byte {
	return argon2.IDKey(password, salt, 3, 64<<10, 1, 32)
}
