package client

import (
	"database/sql"
	"encoding/json"
	"errors"
	"net/http"
	"strings"
	"testing"

	"github.com/marcus/hilltop/internal/meet/proto"
)

// putsCard sends a seat's card with the agents a device last heard of. One from
// 0.16.3 knows nothing of keys for groups.
func putsCard(t *testing.T, c *Client, chat string, older bool, agents ...string) {
	t.Helper()
	ch := must(c.Store.Chat(chat))
	var card Card
	must(0, c.Store.View(func(tx *sql.Tx) error { card = ownCard(tx, ch); return nil }))
	if card.Agents = agents; older {
		card.Key, card.Contact = nil, nil
	}
	b, _ := json.Marshal(card)
	sealed := must(c.seal(ch, proto.ForCard, "", b))
	var res proto.PutSeatResponse
	must(0, c.in(ctx, ch, "PUT", "/seat", proto.PutSeat{Card: &sealed}, &res))
}

// withoutVault keeps from a device what its account knows, until undo.
func withoutVault(c *Client) (undo func()) {
	return through(c, func(r *http.Request, next func() (*http.Response, error)) (*http.Response, error) {
		if strings.Contains(r.URL.Path, "vault") {
			return nil, errors.New("offline")
		}
		return next()
	})
}

// Sam's Mac has the agent Scout. Cards from Sam's other devices, whichever
// version those have, neither take Scout out nor bring Scout back.
func TestAnAgentStaysWhateverTheOtherDevicesSay(t *testing.T) {
	start := func(t *testing.T) (robin, mac, phone *Client, chat string) {
		p := newPlace(t)
		robin, mac, phone, chat = p.twoAccounts()
		must(mac.Join(ctx, p.invite(robin, chat, "all"), "", "", ""))
		phone.Sync(ctx, "")
		must(mac.Bring(ctx, chat, "Scout", ""))
		return
	}
	t.Run("a phone that puts an older card right", func(t *testing.T) {
		robin, mac, phone, chat := start(t)
		putsCard(t, mac, chat, true, "Scout")
		undo := withoutVault(phone) // the chat's news came first
		phone.Sync(ctx, "")
		undo()
		expect(t, "Robin sees", names(robin, chat), "Robin, Sam, Scout")
	})
	t.Run("a card without it", func(t *testing.T) {
		robin, mac, phone, chat := start(t)
		putsCard(t, phone, chat, false)
		mac.Sync(ctx, "")
		phone.Sync(ctx, "")
		expect(t, "Robin sees", names(robin, chat), "Robin, Sam, Scout")
		ver := must(mac.Store.Chat(chat)).SeatVer
		for range 3 {
			syncAll(phone, mac)
		}
		if now := must(mac.Store.Chat(chat)).SeatVer; now != ver {
			t.Fatalf("the devices go on sending the card: %d, then %d", ver, now)
		}
	})
	t.Run("dismissed on the phone", func(t *testing.T) {
		robin, mac, phone, chat := start(t)
		phone.Sync(ctx, "")
		must(phone.Dismiss(ctx, chat, "Scout"))
		syncAll(mac, phone, mac)
		expect(t, "Robin sees", names(robin, chat), "Robin, Sam")
	})
}
