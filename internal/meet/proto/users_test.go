package proto

import (
	"bytes"
	"crypto/ed25519"
	"encoding/base64"
	"encoding/hex"
	"strings"
	"testing"

	"github.com/marcus/hilltop/internal/cryptokit"
)

func of(b byte) []byte { return bytes.Repeat([]byte{b}, 32) }

// Fixed examples of everything that belongs to a username. If one of these
// changes, people can't sign in any more.
func TestTheFormatOfUsernamesIsFixed(t *testing.T) {
	proof, key, err := PasswordKeys("https://chat.example.org", "robin", "correct horse battery")
	if err != nil {
		t.Fatal(err)
	}
	first, second := ed25519.NewKeyFromSeed(of('a')), ed25519.NewKeyFromSeed(of('b'))
	pub := func(k ed25519.PrivateKey) string { return hex.EncodeToString(k.Public().(ed25519.PublicKey)) }
	device := ed25519.NewKeyFromSeed(of('d'))
	boxPrivate, boxPublic, _ := cryptokit.KeypairFrom(of('x'))
	set := SetID(pub(first))
	head := SetHead{Set: set, N: 1, Key: pub(second)}
	b64 := func(s string) []byte {
		b, err := base64.StdEncoding.DecodeString(s)
		if err != nil {
			t.Fatal(err)
		}
		return b
	}
	signed, err := SignStatement(first, Statement{Set: set, N: 1, By: pub(first), Key: pub(second), Devices: []Device{{ID: pub(device), Box: hex.EncodeToString(boxPublic)}}})
	if err != nil {
		t.Fatal(err)
	}
	change, err := SignUserChange(first, signed, UserChange{Username: "robin", Proof: proof, Notes: []SealedUserNote{{ByPassword, []byte("sealed")}}})
	if err != nil {
		t.Fatal(err)
	}
	for name, c := range map[string][2]string{
		"proof":    {proof, wantProof},
		"note key": {hex.EncodeToString(key), wantNoteKey},
		"change":   {string(change.Change), wantChange},
		"its sig":  {base64.StdEncoding.EncodeToString(change.Sig), wantChangeSig},
	} {
		if c[0] != c[1] {
			t.Errorf("%s: %s", name, c[0])
		}
	}
	// Sealing is different each time, so these were sealed once and have to open.
	note := UserNote{Set: set, N: 1, Key: of('b'), Sets: []UserSet{{set, of('w')}}, Docs: []DocsKey{{1, of('k')}}, Ways: []Way{{ID: "email", Key: boxPublic, Info: []byte(`{"to":"r…"}`)}}}
	if testing.Verbose() {
		sealed, _ := note.Seal(key)
		for _, s := range sealed {
			t.Logf("%s: %s", s.Way, base64.StdEncoding.EncodeToString(s.Note))
		}
		d := Device{ID: pub(device), Box: hex.EncodeToString(boxPublic)}
		d.SealFor(set, DocsKey{1, of('k')}, DeviceInfo{"Robin’s Mac", "mac", 1797622928740})
		t.Logf("docs: %s\nname: %s", base64.StdEncoding.EncodeToString(d.Docs), base64.StdEncoding.EncodeToString(d.Name))
	}
	for name, open := range map[string]func() (UserNote, error){
		"password": func() (UserNote, error) { return OpenUserNote(key, head, b64(wantNote)) },
		"email":    func() (UserNote, error) { return UnboxUserNote("email", boxPrivate, head, b64(wantEmailNote)) },
	} {
		got, err := open()
		if err != nil || !bytes.Equal(got.Key, note.Key) || !bytes.Equal(got.Sets[0].Shared, note.Sets[0].Shared) || got.Docs[0].K != 1 || !bytes.Equal(got.Docs[0].Key, note.Docs[0].Key) || len(got.Ways) != 1 || got.Ways[0].ID != "email" || string(got.Ways[0].Info) != string(note.Ways[0].Info) {
			t.Errorf("%s opens %+v %v", name, got, err)
		}
	}
	d := Device{ID: pub(device), Docs: b64(wantDocs), Name: b64(wantName)}
	k, err := d.DocsKey(set, boxPrivate)
	if err != nil || k.K != 1 || !bytes.Equal(k.Key, of('k')) {
		t.Errorf("documents key: %+v %v", k, err)
	}
	if i, err := d.Info(set, k); err != nil || i != (DeviceInfo{"Robin’s Mac", "mac", 1797622928740}) {
		t.Errorf("name: %+v %v", i, err)
	}
}

// However the same username and password are typed, they are the same. Anywhere
// else they are not.
func TestAPasswordIsTheSameHoweverItIsTyped(t *testing.T) {
	keys := func(server, name, password string) string {
		t.Helper()
		proof, key, err := PasswordKeys(server, name, password)
		if err != nil {
			t.Fatal(err)
		}
		if proof == hex.EncodeToString(key) {
			t.Error("the server is shown the key to the note")
		}
		return proof + hex.EncodeToString(key)
	}
	at := "https://chat.example.org"
	one := keys(at, "robin", "caf\u00e9 am See")
	if keys("https://CHAT.example.org:443/", "Robin", "cafe\u0301 am See") != one {
		t.Error("the same password comes out differently")
	}
	for what, other := range map[string]string{
		"another password": keys(at, "robin", "cafe am See"), "a space": keys(at, "robin", "caf\u00e9 am See "),
		"another name": keys(at, "robyn", "caf\u00e9 am See"), "another server": keys("https://example.org", "robin", "caf\u00e9 am See"),
	} {
		if other == one || other[:64] == one[:64] || other[64:] == one[64:] {
			t.Errorf("%s comes out the same", what)
		}
	}
	for _, bad := range [][3]string{{at, "robin", ""}, {at, "robin", "\xff\xfe"}, {at, "ro", "long enough"}, {"chat.example.org", "robin", "long enough"}} {
		if _, _, err := PasswordKeys(bad[0], bad[1], bad[2]); err == nil {
			t.Errorf("%q is accepted", bad)
		}
	}
}

func TestUsernames(t *testing.T) {
	for in, want := range map[string]string{"Robin": "robin", "r.b-n_7": "r.b-n_7", "abc": "abc", strings.Repeat("a", 30): strings.Repeat("a", 30),
		"ab": "", strings.Repeat("a", 31): "", "robin ": "", "röbin": "", "robin\n": "", "a b": "", "": "", "\u212Aarl": ""} {
		if got, err := Username(in); got != want || (err == nil) != (want != "") {
			t.Errorf("%q is %q, %v", in, got, err)
		}
	}
}

// A note opens only where it belongs.
func TestANoteBelongsToOneStatement(t *testing.T) {
	seed := cryptokit.Random(32)
	_, next := cryptokit.SigningKeyFrom(seed)
	set, key := cryptokit.Token(), cryptokit.Random(32)
	private, public, _ := cryptokit.Keypair()
	note := UserNote{Set: set, N: 4, Key: seed, Sets: []UserSet{{set, cryptokit.Random(32)}}, Docs: []DocsKey{{1, cryptokit.Random(32)}}, Ways: []Way{{ID: "passkey:a", Key: public}}}
	sealed, err := note.Seal(key)
	if err != nil || len(sealed) != 2 {
		t.Fatal(err, len(sealed))
	}
	right := SetHead{Set: set, N: 4, Key: hex.EncodeToString(next)}
	if _, err := OpenUserNote(key, right, sealed[0].Note); err != nil {
		t.Error(err)
	}
	if _, err := UnboxUserNote("passkey:a", private, right, sealed[1].Note); err != nil {
		t.Error(err)
	}
	for what, h := range map[string]SetHead{"another set": {Set: cryptokit.Token(), N: 4, Key: right.Key}, "another statement": {Set: set, N: 5, Key: right.Key}, "another key": {Set: set, N: 4, Key: cryptokit.Token()}} {
		if _, err := OpenUserNote(key, h, sealed[0].Note); err == nil {
			t.Errorf("it opens for %s", what)
		}
	}
	if _, err := UnboxUserNote("passkey:b", private, right, sealed[1].Note); err == nil {
		t.Error("it opens as another way in")
	}
	if _, err := OpenUserNote(cryptokit.Random(32), right, sealed[0].Note); err == nil {
		t.Error("it opens with another key")
	}
}

// A change is for one statement. The same key could have signed another.
func TestAChangeBelongsToOneStatement(t *testing.T) {
	private, public := cryptokit.SigningKeyFrom(cryptokit.Random(32))
	signed := func() SignedStatement {
		_, next := cryptokit.SigningKeyFrom(cryptokit.Random(32))
		s, err := SignStatement(private, Statement{Set: SetID(hex.EncodeToString(public)), N: 1, By: hex.EncodeToString(public), Devices: []Device{{ID: cryptokit.Token(), Box: cryptokit.Token()}}, Key: hex.EncodeToString(next)})
		if err != nil {
			t.Fatal(err)
		}
		return s
	}
	r, err := SignUserChange(private, signed(), UserChange{Username: "robin", Proof: cryptokit.Token(), Notes: []SealedUserNote{{ByPassword, []byte("sealed")}}})
	if err != nil {
		t.Fatal(err)
	}
	r.Statement = signed()
	if _, _, err := r.Read(); err == nil {
		t.Error("it goes with another one")
	}
}

// What a statement says about one device tells another nothing about its key.
func TestAnotherDeviceCannotOpenABox(t *testing.T) {
	set := cryptokit.Token()
	mine, public, _ := cryptokit.Keypair()
	theirs, _, _ := cryptokit.Keypair()
	d := Device{ID: cryptokit.Token(), Box: hex.EncodeToString(public)}
	key := DocsKey{3, cryptokit.Random(32)}
	if err := d.SealFor(set, key, DeviceInfo{Name: strings.Repeat("ü", 120), Kind: "mac", Added: 1 << 50}); err != nil {
		t.Fatal(err)
	}
	if len(d.Docs) > DeviceDocs || len(d.Name) > DeviceName {
		t.Errorf("they don't fit in a statement: %d %d", len(d.Docs), len(d.Name))
	}
	if k, err := d.DocsKey(set, mine); err != nil || k.K != 3 || !bytes.Equal(k.Key, key.Key) {
		t.Errorf("%+v %v", k, err)
	}
	if _, err := d.DocsKey(set, theirs); err == nil {
		t.Error("another device opens it")
	}
	moved := d
	moved.ID = cryptokit.Token()
	if _, err := moved.DocsKey(set, mine); err == nil {
		t.Error("it opens beside another device")
	}
	if _, err := cryptokit.Unbox(mine, d.Docs[:20], ""); err == nil {
		t.Error("a short box opens")
	}
}

const (
	wantProof     = `3b4e3c5e2bba7b0c284544a7cdb13734c1a1785c86c32f34aa2db3b392cc18ba`
	wantNoteKey   = `3a44af1a3cccc698614e4a589b566ba92db70345691b7cbf359460e59de4aad0`
	wantChange    = `{"statement":"fb1c80a88c47cf8dc5e67af4eda0dbc3f62614421acdf6e0bbfd03bfff750e06","username":"robin","proof":"3b4e3c5e2bba7b0c284544a7cdb13734c1a1785c86c32f34aa2db3b392cc18ba","notes":[{"way":"password","note":"c2VhbGVk"}]}`
	wantChangeSig = `zZh18nIJCedQQL3tzHiiNmcju1A9WV/X+GUrl95z4Hq/MYPKXbVteB+2zEKZNC+aY/kzxXD4odNs9CUuhYglDg==`
	wantNote      = `2PGE+4W4BsGVSf//oiC06U7CKboh2u3sDdCDECIRIllh6I6mrtDuHa1dUI2qJlCoAuKyQ1sKXiryHQ46lDacLjDpoCg+KT2bl58+R6bLwNEZJQlV9JXhZQHYPWNe0P8MbWEOpFPBOlnZShtr9MutCOyZGfZPCotxs5Jj20G9gsskr8kTqYR9T7n+c3RirRMZCgJlCLDz80Q12AJjIG3DCGLWEJtvt3eGhDc+U6sSe/Oj0/Y7ThS9FqLvp5b26GngoSFexbJNVn5k3gRe7gV+oaPaiqKzJbkRLiwRXBQx1yOjRBy+p9M+DAZNIvi5emVmqL3cTcLHujseIn8KvTMU+RBT1bzl+HWBNRLExYaiESJ60w7YnWG1cqSzAqC+5q7SSRvvnaiPZ4iVqYLKOBRG9gylwZd2dZznzXE03I8CSFJfZrFudInj/z3vINkuW1F1Wk3CnsThoHThLLhVJIdM4AZXziSdLpFmQTzp+7HA3idlwQYfMlcseQvpr3fQjDYVx5u7iCCfIrsygkt8VCAgpVpZP2LGjl2KO7elCKrAQ3u/ISwqtuPbIMZusstoGu5tC74gr2L+D2kzkoa5tQ8Ox8cOBpO5GOWdZCxggiJMpP0tqKCbrQ==`
	wantEmailNote = `iuOrxkIjihjdE0KnE1zXSmCdZf5FzBBetYDH9nr7DGU58M+LeLuhvLETeTrz3mQdiUuT5VoUjO8LIhV13DvuhjLIs8gSBx66jpeRKE1TTuLenvXYscUknddH51ihAV86zjtbGQuK8bA4Trnv/m6fH8l6dQUXamfhHSqgsFipcW51VdaCni6KFarC86a6IdKGR9Ut/BiQ3I9ALqDVblQmP4jedXBaH56THLdLvluwlvyebUYD/0Q2aInW4r3r+YtGo0ceez295s6U4x1Ilv9mbR8iGwm8hEjXjEZfUQESwfsQm6qXt13/qpdJcdKX+bcZ9u1gQkXn+eWxs6AhCDSpVA/qmjXkZn4BIuP+BTblvoemEoUZUHgSvOJ7oj0pxrAFd0BSydpRmpE/NwSSXq2chaogMMZ3Z2YXgRNyVvwF8ssXE8iXqRCYGbUerDt+F5QXtHxthuOZ4d2VrEKyP46kIctIiN5Ljb5zjcY4F6m6kWi/MGHpHQyzZUktXqQQms74NQhdY4DZg9jy2PDGwucPAdO2Q+ax61OxTRU4uoTXsAyWjf84EHanQrtC8huOsAkzD3JpMPc+GSD5JdE48Fp2sbnSgOfN/kUF1Cfar64z8NZDY3Xfe0AtFM9GKBIdgl+ba1qtOf4RXVw2WOvHeJ2aVjov1Jmg`
	wantDocs      = `ox7ygbSpYy9hwo0BW08cU53wUUaiCuWT3Y6VSi0TAlh6+UBFNx3puE1PbCBzbsU8wW/s7/+xiYqLGiIpTHS4kzzPeJToDHnkmovjZVOThsEqI13ox4L2StcbQjLubt6mP7/mK62ITQuWHcxpSuu9SAaLUmLsdU7a`
	wantName      = `JVn85bGVLnaTdY1XXOvO8zLgMs2O6Y2FlHAwxXrfT1D7p6lA5vxj9D+k+JnY6Vtj+AfQE03aqc8gvH1DQUuQNvz/ztSkb318GzxmR2qNE7iJJ0Ft8E/5`
)
