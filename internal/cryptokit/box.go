package cryptokit

import (
	"encoding/hex"
	"errors"
)

// A box is sealed to an X25519 public key, and only its private half opens it.
// Nothing in it says who sealed it.

func boxKey(private, public, sender, receiver []byte) ([]byte, error) {
	shared, err := exchange(private, public)
	if err != nil {
		return nil, err
	}
	return Expand(shared, "hilltop/m1/box\n"+hex.EncodeToString(sender)+"\n"+hex.EncodeToString(receiver))
}

// Box seals plain to a public key. The fresh public key it was made with goes
// in front.
func Box(public, plain []byte, context string) ([]byte, error) {
	private, sender, err := Keypair()
	if err != nil {
		return nil, err
	}
	key, err := boxKey(private, public, sender, public)
	if err != nil {
		return nil, err
	}
	sealed, err := Seal(key, plain, context)
	return append(sender, sealed...), err
}

// Unbox opens what was sealed to the public half of private.
func Unbox(private, box []byte, context string) ([]byte, error) {
	_, receiver, err := KeypairFrom(private)
	if err != nil || len(box) < 32 {
		return nil, errors.New("this does not open")
	}
	key, err := boxKey(private, box[:32], box[:32], receiver)
	if err != nil {
		return nil, err
	}
	return Open(key, box[32:], context)
}
