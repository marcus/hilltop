// Package cryptokit uses standard-library X25519, HKDF-SHA256 and AES-256-GCM.
package cryptokit

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/ecdh"
	"crypto/hkdf"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"strings"
)

func Random(n int) []byte {
	b := make([]byte, n)
	if _, err := rand.Read(b); err != nil {
		panic("system randomness unavailable")
	}
	return b
}
func ID() string           { return hex.EncodeToString(Random(16)) }
func Token() string        { return hex.EncodeToString(Random(32)) }
func Hash(s string) string { h := sha256.Sum256([]byte(s)); return hex.EncodeToString(h[:]) }
func Keypair() ([]byte, []byte, error) {
	k, e := ecdh.X25519().GenerateKey(rand.Reader)
	if e != nil {
		return nil, nil, errors.New("key generation failed")
	}
	return k.Bytes(), k.PublicKey().Bytes(), nil
}

// KeypairFrom makes the X25519 key pair that belongs to 32 secret bytes.
func KeypairFrom(secret []byte) (private, public []byte, err error) {
	k, e := ecdh.X25519().NewPrivateKey(secret)
	if e != nil {
		return nil, nil, errors.New("key generation failed")
	}
	return k.Bytes(), k.PublicKey().Bytes(), nil
}
func Derive(private, public []byte, context string) ([]byte, error) {
	shared, e := exchange(private, public)
	if e != nil {
		return nil, e
	}
	return Expand(shared, "hilltop/v1/key/"+context)
}

// exchange is what the holders of two X25519 keys can both work out.
func exchange(private, public []byte) ([]byte, error) {
	a, e := ecdh.X25519().NewPrivateKey(private)
	if e != nil {
		return nil, errors.New("invalid local key")
	}
	b, e := ecdh.X25519().NewPublicKey(public)
	if e != nil {
		return nil, errors.New("invalid peer key")
	}
	shared, e := a.ECDH(b)
	if e != nil {
		return nil, errors.New("invalid peer key")
	}
	return shared, nil
}
func Expand(key []byte, context string) ([]byte, error) {
	return hkdf.Key(sha256.New, key, nil, context, 32)
}
func gcm(key []byte) (cipher.AEAD, error) {
	b, e := aes.NewCipher(key)
	if e != nil {
		return nil, e
	}
	return cipher.NewGCM(b)
}
func Seal(key, plain []byte, context string) ([]byte, error) {
	a, e := gcm(key)
	if e != nil {
		return nil, e
	}
	nonce := Random(a.NonceSize())
	return a.Seal(nonce, nonce, plain, []byte(context)), nil
}
func Open(key, data []byte, context string) ([]byte, error) {
	a, e := gcm(key)
	if e != nil || len(data) < 12 {
		return nil, errors.New("invalid encrypted envelope")
	}
	b, e := a.Open(nil, data[:12], data[12:], []byte(context))
	if e != nil {
		return nil, errors.New("encrypted envelope authentication failed")
	}
	return b, nil
}

// Three independent eight-bit words give a 24-bit out-of-band comparison.
// One failed confirmation permanently closes this local introduction.
func Words(key []byte) string {
	b, _ := Expand(key, "hilltop/v1/words")
	return dictionary[int(b[0])] + " " + dictionary[int(b[1])] + " " + dictionary[int(b[2])]
}

var dictionary = strings.Fields(`acorn amber anchor apple apron arch arrow ash atlas autumn azure badge bamboo banana barley basil basket beach beacon bear beaver bell berry birch bird biscuit blossom boat book boot bottle branch brass bread breeze brick bridge brook broom brush bubble bucket buckle buffalo button cabin cactus candle canyon canvas cape carrot castle cedar cello cherry chestnut chimney circle clay cliff cloud clover coast cocoa coconut comet compass coral corn cotton cove crane creek crescent cricket crown crystal cup daisy dawn deer delta desert diamond dolphin dove dragon drum duck dune eagle earth echo elm ember emerald feather fern field fig finch fire flame flax flint flower flute fog forest fox frost garden garnet gate gazelle ginger glacier glass globe gold goose grain grape grass grove gull harbor hare harp hazel heart heath hedge heron hill honey horse ice indigo iris island ivory ivy jade jasmine jay jewel juniper kettle kite kiwi lake lantern lark laurel leaf lemon leopard lilac lily lime linen lion lotus maple marble meadow melon mint mist moon moss mountain mouse nest nettle north oak ocean olive onyx opal orange orchid otter owl palm panda paper peach pearl pebble pelican pepper petal pine plum pond poppy porch prairie prism puffin pumpkin quartz quill rabbit rain raven reed reef river robin rock rose ruby sage sail salmon sand sapphire satin scarlet sea seal seed shell shore silk silver sky slate snow sparrow spice spring spruce square squirrel star stone storm straw stream sun swan sweet swift teal thorn thyme tide tiger timber toast`)
