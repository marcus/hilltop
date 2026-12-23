package server

import (
	"encoding/json"
	"net/http"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/meet/proto"
)

func TestDeviceLinkServerLifecycle(t *testing.T) {
	w := newWorld(t)
	robin := w.start()
	sam := w.newSeat(robin.chat, robin.key)
	if code, _ := w.join(w.invite(robin, "all"), sam); code != "" {
		t.Fatalf("sam join: %s", code)
	}

	// Robin creates a seat-copy link ("seat").
	secret := cryptokit.Random(32)
	id, proof, noteKey, _ := proto.LinkParts(secret)
	note, _ := proto.SealNote(noteKey, id, []byte(`{"device":true}`))
	if status, code, b := w.do("POST", "/v1/chats/"+robin.chat+"/links", robin.cred, proto.CreateLink{
		ID: id, ProofHash: cryptokit.Hash(proof), Note: note, History: "seat",
	}, nil); status != http.StatusOK {
		t.Fatalf("add seat link: %d %s %s", status, code, b)
	}

	// Idempotent AddLink retry succeeds.
	if status, code, b := w.do("POST", "/v1/chats/"+robin.chat+"/links", robin.cred, proto.CreateLink{
		ID: id, ProofHash: cryptokit.Hash(proof), Note: note, History: "seat",
	}, nil); status != http.StatusOK {
		t.Fatalf("add seat link retry: %d %s %s", status, code, b)
	}

	// Robin sees the seat-copy link in state with a 10-minute expiry.
	var robinState proto.StateResponse
	if status, code, _ := w.do("GET", "/v1/chats/"+robin.chat+"/state", robin.cred, nil, &robinState); status != http.StatusOK {
		t.Fatalf("robin state: %d %s", status, code)
	}
	found := false
	for _, l := range robinState.Links {
		if l.ID == id {
			found = true
			if l.History != "seat" || l.State != "open" {
				t.Fatalf("unexpected seat link: %+v", l)
			}
			wantExp := w.now.Add(DeviceLinkLife).UnixMilli()
			if l.Expires != wantExp {
				t.Fatalf("expires = %d, want %d", l.Expires, wantExp)
			}
		}
	}
	if !found {
		t.Fatalf("robin did not see own seat link in state: %+v", robinState.Links)
	}

	// Sam NEVER sees Robin's seat-copy link in state.
	var samState proto.StateResponse
	if status, code, _ := w.do("GET", "/v1/chats/"+robin.chat+"/state", sam.cred, nil, &samState); status != http.StatusOK {
		t.Fatalf("sam state: %d %s", status, code)
	}
	for _, l := range samState.Links {
		if l.ID == id || l.History == "seat" {
			t.Fatalf("sam saw robin's private seat link: %+v", l)
		}
	}

	// Wrong proof on Look and Join returns 404 not_found without revealing the link.
	badProof := cryptokit.Token()
	if status, code, _ := w.do("POST", "/v1/links/"+id+"/look", "", proto.LookRequest{Proof: badProof}, nil); status != http.StatusNotFound || code != proto.ErrNotFound {
		t.Fatalf("wrong proof look: %d %s", status, code)
	}
	if status, code, _ := w.do("POST", "/v1/links/"+id+"/join", "", proto.JoinRequest{
		Proof: badProof, Seat: robin.id, CredentialHash: cryptokit.Hash(robin.cred), Card: robin.seal(proto.ForCard, "", `{"person":"Robin"}`),
	}, nil); status != http.StatusNotFound || code != proto.ErrNotFound {
		t.Fatalf("wrong proof join: %d %s", status, code)
	}

	// Look succeeds while open.
	var looked proto.LookResponse
	if status, code, _ := w.do("POST", "/v1/links/"+id+"/look", "", proto.LookRequest{Proof: proof}, &looked); status != http.StatusOK {
		t.Fatalf("look: %d %s", status, code)
	}
	if looked.Chat != robin.chat || len(looked.Note) == 0 {
		t.Fatalf("unexpected look response: %+v", looked)
	}

	// Wrong seat on join is refused without consuming the link.
	stranger := w.newSeat(robin.chat, robin.key)
	if status, code, _ := w.do("POST", "/v1/links/"+id+"/join", "", proto.JoinRequest{
		Proof: proof, Seat: stranger.id, CredentialHash: cryptokit.Hash(stranger.cred), Card: stranger.seal(proto.ForCard, "", `{"person":"Stranger"}`),
	}, nil); status != http.StatusBadRequest || code != proto.ErrBadRequest {
		t.Fatalf("wrong seat: %d %s", status, code)
	}

	// Right seat with wrong credential hash is refused without consuming the link.
	if status, code, _ := w.do("POST", "/v1/links/"+id+"/join", "", proto.JoinRequest{
		Proof: proof, Seat: robin.id, CredentialHash: cryptokit.Hash(cryptokit.Token()), Card: robin.seal(proto.ForCard, "", `{"person":"Robin"}`),
	}, nil); status != http.StatusForbidden || code != proto.ErrForbidden {
		t.Fatalf("wrong cred hash: %d %s", status, code)
	}

	// Snapshot log head and seat count before join.
	var logBefore proto.LogResponse
	w.do("GET", "/v1/chats/"+robin.chat+"/log?after=0", robin.cred, nil, &logBefore)
	seatsBefore := len(robinState.Seats)

	// Valid join as Robin's own seat succeeds on a --closed server too.
	w.s.Closed = true
	var joined proto.JoinResponse
	joinReq := proto.JoinRequest{
		Proof:          proof,
		Seat:           robin.id,
		CredentialHash: cryptokit.Hash(robin.cred),
		Card:           robin.seal(proto.ForCard, "", `{"person":"Robin"}`),
	}
	if status, code, b := w.do("POST", "/v1/links/"+id+"/join", "", joinReq, &joined); status != http.StatusOK {
		t.Fatalf("seat join: %d %s %s", status, code, b)
	}
	if joined.Chat != robin.chat || joined.From != 1 || joined.InvitedBy != "" {
		t.Fatalf("unexpected join response: %+v", joined)
	}

	// No new seat was inserted, and no second join log entry was appended.
	var logAfter proto.LogResponse
	w.do("GET", "/v1/chats/"+robin.chat+"/log?after=0", robin.cred, nil, &logAfter)
	if len(logAfter.Entries) != len(logBefore.Entries) {
		t.Fatalf("log entries changed from %d to %d", len(logBefore.Entries), len(logAfter.Entries))
	}
	var stateAfter proto.StateResponse
	w.do("GET", "/v1/chats/"+robin.chat+"/state", robin.cred, nil, &stateAfter)
	if len(stateAfter.Seats) != seatsBefore {
		t.Fatalf("seat count changed from %d to %d", seatsBefore, len(stateAfter.Seats))
	}

	// Second look is refused with link_used.
	if status, code, _ := w.do("POST", "/v1/links/"+id+"/look", "", proto.LookRequest{Proof: proof}, nil); status != http.StatusGone || code != proto.ErrLinkUsed {
		t.Fatalf("second look: %d %s", status, code)
	}

	// Idempotent retry with the exact same sealed card succeeds.
	var retried proto.JoinResponse
	if status, code, b := w.do("POST", "/v1/links/"+id+"/join", "", joinReq, &retried); status != http.StatusOK {
		t.Fatalf("idempotent retry: %d %s %s", status, code, b)
	}
	if retried != joined {
		t.Fatalf("retry mismatch: got %+v, want %+v", retried, joined)
	}

	// A second device that also previewed the link and seals its own Card for
	// the same seat and credential gets 410 link_used (both before and after expiry).
	secondDeviceReq := proto.JoinRequest{
		Proof:          proof,
		Seat:           robin.id,
		CredentialHash: cryptokit.Hash(robin.cred),
		Card:           robin.seal(proto.ForCard, "", `{"person":"Robin"}`),
	}
	if status, code, _ := w.do("POST", "/v1/links/"+id+"/join", "", secondDeviceReq, nil); status != http.StatusGone || code != proto.ErrLinkUsed {
		t.Fatalf("second device fresh seal before expiry: %d %s", status, code)
	}
	w.mu.Lock()
	w.now = w.now.Add(DeviceLinkLife + time.Minute)
	w.mu.Unlock()
	if status, code, _ := w.do("POST", "/v1/links/"+id+"/join", "", secondDeviceReq, nil); status != http.StatusGone || code != proto.ErrLinkUsed {
		t.Fatalf("second device fresh seal after expiry: %d %s", status, code)
	}
	// Exact retry still succeeds even after the link's original expiry window.
	if status, code, b := w.do("POST", "/v1/links/"+id+"/join", "", joinReq, &retried); status != http.StatusOK {
		t.Fatalf("exact retry after expiry: %d %s %s", status, code, b)
	}

	// Another seat trying the used link gets link_used.
	if status, code, _ := w.do("POST", "/v1/links/"+id+"/join", "", proto.JoinRequest{
		Proof: proof, Seat: stranger.id, CredentialHash: cryptokit.Hash(stranger.cred), Card: stranger.seal(proto.ForCard, "", `{"person":"Stranger"}`),
	}, nil); status != http.StatusGone || code != proto.ErrLinkUsed {
		t.Fatalf("stranger on used link: %d %s", status, code)
	}

	// Sam still cannot see Robin's used seat-copy link.
	w.do("GET", "/v1/chats/"+robin.chat+"/state", sam.cred, nil, &samState)
	for _, l := range samState.Links {
		if l.ID == id || l.History == "seat" {
			t.Fatalf("sam saw robin's used seat link: %+v", l)
		}
	}
}

func TestDeviceLinkExpiryRevokeAndAccounts(t *testing.T) {
	w := newWorld(t)
	robin := w.start()

	// Expiry after DeviceLinkLife (10 minutes).
	expSecret := w.invite(robin, "seat")
	expID, expProof, _, _ := proto.LinkParts(expSecret)
	w.mu.Lock()
	w.now = w.now.Add(DeviceLinkLife + time.Second)
	w.mu.Unlock()
	if status, code, _ := w.do("POST", "/v1/links/"+expID+"/look", "", proto.LookRequest{Proof: expProof}, nil); status != http.StatusGone || code != proto.ErrLinkExpired {
		t.Fatalf("expired look: %d %s", status, code)
	}

	// Revocation prevents look and join.
	revSecret := w.invite(robin, "seat")
	revID, revProof, _, _ := proto.LinkParts(revSecret)
	if status, code, _ := w.do("DELETE", "/v1/chats/"+robin.chat+"/links/"+revID, robin.cred, nil, nil); status != http.StatusOK {
		t.Fatalf("revoke: %d %s", status, code)
	}
	if status, code, _ := w.do("POST", "/v1/links/"+revID+"/look", "", proto.LookRequest{Proof: revProof}, nil); status != http.StatusGone || code != proto.ErrLinkRevoked {
		t.Fatalf("revoked look: %d %s", status, code)
	}

	// Create an open seat link before claiming the seat into an account.
	beforeClaimSecret := w.invite(robin, "seat")
	beforeClaimID, beforeClaimProof, _, _ := proto.LinkParts(beforeClaimSecret)

	// Create an account and claim Robin's seat.
	salt := cryptokit.Random(cryptokit.PasswordSaltSize)
	proofStr := cryptokit.Token()
	var acc proto.AccountAuthResponse
	if status, code, b := w.do("POST", "/v1/accounts", "", proto.CreateAccountRequest{
		Username:        "robin",
		Salt:            salt,
		KDF:             fastTestKDF.Encode(),
		Proof:           proofStr,
		WrappedVaultKey: cryptokit.Random(60),
	}, &acc); status != http.StatusOK {
		t.Fatalf("create account: %d %s %s", status, code, b)
	}
	sig, _ := proto.SignClaim(robin.private, robin.chat, robin.id, acc.AccountID)
	if status, code, b := w.do("PUT", "/v1/chats/"+robin.chat+"/seats/"+robin.id+"/claim", acc.DeviceToken, proto.ClaimSeatRequest{Sig: sig}, nil); status != http.StatusOK {
		t.Fatalf("claim seat: %d %s %s", status, code, b)
	}

	// Claiming revoked the open seat-copy link.
	if status, code, _ := w.do("POST", "/v1/links/"+beforeClaimID+"/look", "", proto.LookRequest{Proof: beforeClaimProof}, nil); status != http.StatusGone || code != proto.ErrLinkRevoked {
		t.Fatalf("seat link after claim: %d %s", status, code)
	}

	// A signed-in account seat cannot create a seat-copy link.
	seatToken := acc.DeviceToken + "." + robin.id
	newSecret := cryptokit.Random(32)
	newID, newProof, newKey, _ := proto.LinkParts(newSecret)
	newNote, _ := proto.SealNote(newKey, newID, []byte(`{"device":true}`))
	if status, code, _ := w.do("POST", "/v1/chats/"+robin.chat+"/links", seatToken, proto.CreateLink{
		ID: newID, ProofHash: cryptokit.Hash(newProof), Note: newNote, History: "seat",
	}, nil); status != http.StatusForbidden || code != proto.ErrForbidden {
		t.Fatalf("signed-in seat AddLink: %d %s", status, code)
	}

	// A signed-in caller cannot join an unclaimed seat-copy link via JoinAs.
	sam := w.newSeat(robin.chat, robin.key)
	// Let Sam join via a normal link from Robin's account seat.
	invSecret := cryptokit.Random(32)
	invID, invProof, invKey, _ := proto.LinkParts(invSecret)
	invNote, _ := proto.SealNote(invKey, invID, robin.key)
	if status, code, b := w.do("POST", "/v1/chats/"+robin.chat+"/links", seatToken, proto.CreateLink{
		ID: invID, ProofHash: cryptokit.Hash(invProof), Note: invNote, History: "all",
	}, nil); status != http.StatusOK {
		t.Fatalf("invite sam: %d %s %s", status, code, b)
	}
	if code, _ := w.join(invSecret, sam); code != "" {
		t.Fatalf("sam join: %s", code)
	}
	samSeatLink := w.invite(sam, "seat")
	samLinkID, samLinkProof, _, _ := proto.LinkParts(samSeatLink)
	if status, code, _ := w.do("POST", "/v1/links/"+samLinkID+"/join", acc.DeviceToken, proto.JoinRequest{
		Proof: samLinkProof, Seat: sam.id, CredentialHash: cryptokit.Hash(sam.cred), Card: sam.seal(proto.ForCard, "", `{"person":"Sam"}`),
	}, nil); status != http.StatusForbidden || code != proto.ErrForbidden {
		t.Fatalf("JoinAs on seat link: %d %s", status, code)
	}
	// Make sure JSON round-trip of Note with device fields is preserved.
	raw, _ := json.Marshal(proto.Note{Key: sam.key, KeyNumber: 1, Device: true, SeatPrivate: sam.private, Credential: sam.cred, Person: "Sam"})
	var decoded proto.Note
	if err := json.Unmarshal(raw, &decoded); err != nil || !decoded.Device || decoded.Person != "Sam" || decoded.Credential != sam.cred {
		t.Fatalf("note round-trip: %+v %v", decoded, err)
	}
}
