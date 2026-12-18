package cryptokit

import (
	"crypto/ed25519"
	"crypto/rand"
	"errors"
)

// SigningKey returns a fresh Ed25519 private and public key.
func SigningKey() (private, public []byte, err error) {
	pub, priv, e := ed25519.GenerateKey(rand.Reader)
	if e != nil {
		return nil, nil, errors.New("key generation failed")
	}
	return priv, pub, nil
}

func Sign(private, message []byte) ([]byte, error) {
	if len(private) != ed25519.PrivateKeySize {
		return nil, errors.New("invalid signing key")
	}
	return ed25519.Sign(ed25519.PrivateKey(private), message), nil
}

func Verify(public, message, signature []byte) bool {
	return len(public) == ed25519.PublicKeySize && ed25519.Verify(ed25519.PublicKey(public), message, signature)
}
