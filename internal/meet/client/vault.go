package client

import (
	"database/sql"
	"encoding/json"
	"errors"
	"maps"
	"os"
	"strings"

	"github.com/marcus/hilltop/internal/cryptokit"
)

const (
	vaultVersion        = 1
	vaultKeyWrapContext = "hilltop/v1/account/vault-key"
	vaultAADPrefix      = "hilltop/v1/vault\n"
	deviceNameContext   = "hilltop/v1/device-name"
)

// Vault is the encrypted state shared across all devices of an account.
// It is sealed client-side with AES-256-GCM using vault_key and AAD bound to
// the account ID ("hilltop/v1/vault\n<account_id>").
type Vault struct {
	Version int    `json:"v"`
	Name    string `json:"name,omitempty"`
	NameAt  int64  `json:"name_at,omitempty"`
	Icon    string `json:"icon,omitempty"`
	IconAt  int64  `json:"icon_at,omitempty"`
	// Picture is the hash of the usual one, which itself is on the cards. An older
	// version drops this, and the next device that has it puts it back.
	Picture       string               `json:"picture,omitempty"`
	PictureAt     int64                `json:"picture_at,omitempty"`
	NotifDefaults map[string]string    `json:"notif_defaults,omitempty"`
	Chats         map[string]VaultChat `json:"chats"`
	// Beside has what the person chose for each chat beside a group's first one,
	// and for a group as a whole under the group's ID. The chats themselves come
	// from the group. A version from before groups drops this, and the next
	// device that has it puts it back.
	Beside           map[string]VaultChat   `json:"beside,omitempty"`
	Removed          map[string]int64       `json:"removed,omitempty"` // chat_id -> removed_at_ms tombstone
	Agents           map[string]VaultAgent  `json:"agents,omitempty"`  // "<chat_id>:<lower_name>" -> agent
	Devices          map[string]string      `json:"devices,omitempty"` // device_id -> friendly name (fallback for password login)
	PendingRotations []VaultPendingRotation `json:"pending_rotations,omitempty"`
}

// VaultChat stores one chat membership inside the encrypted vault.
type VaultChat struct {
	ID            string `json:"id,omitempty"`
	Server        string `json:"server,omitempty"`
	Key           []byte `json:"key,omitempty"`
	KeyNumber     int    `json:"key_number,omitempty"`
	Seat          string `json:"seat,omitempty"`
	SeatPrivate   []byte `json:"seat_private,omitempty"`
	Credential    string `json:"credential,omitempty"` // required for third-party servers
	Title         string `json:"title,omitempty"`
	State         string `json:"state,omitempty"`
	Created       int64  `json:"created,omitempty"`
	Pinned        int64  `json:"pinned,omitempty"`
	PinnedAt      int64  `json:"pinned_at,omitempty"`
	Mode          string `json:"mode,omitempty"` // person notification mode in this chat
	ModeAt        int64  `json:"mode_at,omitempty"`
	SnoozeUntil   int64  `json:"snooze_until,omitempty"`
	SnoozeAt      int64  `json:"snooze_at,omitempty"`
	CredUpdatedAt int64  `json:"cred_updated_at,omitempty"`
	UpdatedAt     int64  `json:"updated_at,omitempty"`
}

// VaultAgent records an active (or tombstoned) local agent and which device runs it.
type VaultAgent struct {
	Chat       string `json:"chat"`
	Name       string `json:"name"`
	Icon       string `json:"icon,omitempty"`
	Mode       string `json:"mode,omitempty"`
	DeviceID   string `json:"device_id,omitempty"`
	DeviceName string `json:"device_name,omitempty"`
	RemovedAt  int64  `json:"removed_at,omitempty"`
	UpdatedAt  int64  `json:"updated_at,omitempty"`
}

// VaultPendingRotation records a third-party server chat whose per-seat
// credential still needs rotation after removing a device.
type VaultPendingRotation struct {
	Chat   string `json:"chat"`
	Server string `json:"server"`
	Since  int64  `json:"since"`
}

func newVault() *Vault {
	return &Vault{
		Version: vaultVersion,
		Chats:   map[string]VaultChat{},
		Beside:  map[string]VaultChat{},
		Removed: map[string]int64{},
		Agents:  map[string]VaultAgent{},
		Devices: map[string]string{},
	}
}

func normalizeVault(v *Vault) *Vault {
	if v == nil {
		return newVault()
	}
	v.Version = vaultVersion
	if v.Chats == nil {
		v.Chats = map[string]VaultChat{}
	}
	if v.Beside == nil {
		v.Beside = map[string]VaultChat{}
	}
	if v.Removed == nil {
		v.Removed = map[string]int64{}
	}
	if v.Agents == nil {
		v.Agents = map[string]VaultAgent{}
	}
	if v.Devices == nil {
		v.Devices = map[string]string{}
	}
	return v
}

func vaultAgentKey(chatID, name string) string {
	return chatID + ":" + strings.ToLower(name)
}

func wrapVaultKey(wrapKey, vaultKey []byte) ([]byte, error) {
	return cryptokit.Seal(wrapKey, vaultKey, vaultKeyWrapContext)
}

func unwrapVaultKey(wrapKey, wrapped []byte) ([]byte, error) {
	key, err := cryptokit.Open(wrapKey, wrapped, vaultKeyWrapContext)
	if err != nil {
		return nil, err
	}
	if len(key) != cryptokit.KeySize {
		return nil, errors.New("invalid vault key length")
	}
	return key, nil
}

func sealVault(vaultKey []byte, accountID string, v *Vault) ([]byte, error) {
	if len(vaultKey) != cryptokit.KeySize || accountID == "" {
		return nil, errors.New("cannot seal vault without key and account ID")
	}
	plain, err := json.Marshal(normalizeVault(v))
	if err != nil {
		return nil, err
	}
	return cryptokit.Seal(vaultKey, plain, vaultAADPrefix+accountID)
}

func openVault(vaultKey []byte, accountID string, blob []byte) (*Vault, error) {
	if len(blob) == 0 {
		return newVault(), nil
	}
	plain, err := cryptokit.Open(vaultKey, blob, vaultAADPrefix+accountID)
	if err != nil {
		return nil, fail("vault_corrupt", "Could not decrypt the account vault.")
	}
	var v Vault
	if err := json.Unmarshal(plain, &v); err != nil {
		return nil, fail("vault_corrupt", "Could not read the account vault.")
	}
	return normalizeVault(&v), nil
}

func sealDeviceName(vaultKey []byte, name string) ([]byte, error) {
	name = strings.TrimSpace(name)
	if name == "" {
		return nil, nil
	}
	// Truncate cleanly on UTF-8 rune boundaries to at most 256 bytes.
	if len(name) > 256 {
		n := 0
		for i, r := range name {
			if i+len(string(r)) > 256 {
				break
			}
			n = i + len(string(r))
		}
		name = name[:n]
	}
	return cryptokit.Seal(vaultKey, []byte(name), deviceNameContext)
}

func openDeviceName(vaultKey, sealed []byte) string {
	if len(sealed) == 0 || len(vaultKey) != cryptokit.KeySize {
		return ""
	}
	plain, err := cryptokit.Open(vaultKey, sealed, deviceNameContext)
	if err != nil {
		return ""
	}
	return strings.TrimSpace(string(plain))
}

func endedState(state string) bool {
	return state == LeftIt || state == Removed || state == Gone || state == Lost
}

func inactiveForMerge(state string) bool {
	return state == Leaving || endedState(state)
}

func mergeVaultChat(a, b VaultChat) VaultChat {
	// Different seats in the same chat: prefer an active seat if the other is
	// leaving or ended (e.g. rejoined after leaving); otherwise keep the earlier
	// seat deterministically.
	if a.Seat != b.Seat {
		aInactive, bInactive := inactiveForMerge(a.State), inactiveForMerge(b.State)
		if aInactive != bInactive {
			if bInactive {
				return a
			}
			return b
		}
		if a.Created < b.Created || (a.Created == b.Created && a.Seat < b.Seat) {
			return a
		}
		return b
	}
	out := a
	// State: Leaving/ended dominates Active for the same seat. Gone doesn't: it
	// is one device's guess from being refused, and any other finds out for
	// itself if it's true.
	switch {
	case b.State == Gone:
	case a.State == Gone,
		endedState(b.State) && !endedState(a.State),
		b.State == Leaving && a.State == Active,
		endedState(b.State) && endedState(a.State) && b.UpdatedAt > a.UpdatedAt:
		out.State = b.State
	}
	// Credentials: prefer the one with the higher CredUpdatedAt (falling back to UpdatedAt).
	if b.Credential != "" && (a.Credential == "" || b.CredUpdatedAt > a.CredUpdatedAt || (b.CredUpdatedAt == a.CredUpdatedAt && b.UpdatedAt > a.UpdatedAt)) {
		out.Credential = b.Credential
		out.CredUpdatedAt = b.CredUpdatedAt
	}
	if b.Title != "" && (a.Title == "" || b.UpdatedAt > a.UpdatedAt) {
		out.Title = b.Title
	}
	if b.PinnedAt > a.PinnedAt {
		out.Pinned, out.PinnedAt = b.Pinned, b.PinnedAt
	}
	if b.ModeAt > a.ModeAt {
		out.Mode, out.ModeAt = b.Mode, b.ModeAt
	}
	if b.SnoozeAt > a.SnoozeAt {
		out.SnoozeUntil, out.SnoozeAt = b.SnoozeUntil, b.SnoozeAt
	}
	if b.KeyNumber > a.KeyNumber {
		out.Key, out.KeyNumber = b.Key, b.KeyNumber
	}
	if b.UpdatedAt > out.UpdatedAt {
		out.UpdatedAt = b.UpdatedAt
	}
	return out
}

func mergeVaultAgent(a, b VaultAgent) VaultAgent {
	aAt := max(a.UpdatedAt, a.RemovedAt)
	bAt := max(b.UpdatedAt, b.RemovedAt)
	if bAt > aAt {
		return b
	}
	if aAt > bAt {
		return a
	}
	// Tie-break: tombstone wins at identical timestamp.
	if b.RemovedAt > a.RemovedAt {
		return b
	}
	return a
}

// mergeVaults deterministically combines remote and local vaults.
func mergeVaults(remote, local *Vault) *Vault {
	r := normalizeVault(remote)
	l := normalizeVault(local)
	out := newVault()

	if l.NameAt > r.NameAt || (l.NameAt == r.NameAt && l.Name != "" && r.Name == "") {
		out.Name, out.NameAt = l.Name, l.NameAt
	} else {
		out.Name, out.NameAt = r.Name, r.NameAt
	}
	if l.IconAt > r.IconAt || (l.IconAt == r.IconAt && l.Icon != "" && r.Icon == "") {
		out.Icon, out.IconAt = l.Icon, l.IconAt
	} else {
		out.Icon, out.IconAt = r.Icon, r.IconAt
	}
	if out.Picture, out.PictureAt = r.Picture, r.PictureAt; l.PictureAt > r.PictureAt {
		out.Picture, out.PictureAt = l.Picture, l.PictureAt
	}
	if len(r.NotifDefaults) > 0 || len(l.NotifDefaults) > 0 {
		out.NotifDefaults = map[string]string{}
		maps.Copy(out.NotifDefaults, r.NotifDefaults)
		maps.Copy(out.NotifDefaults, l.NotifDefaults)
	}
	maps.Copy(out.Devices, r.Devices)
	for k, v := range l.Devices {
		if v != "" {
			out.Devices[k] = v
		}
	}

	// Tombstones: keep the latest timestamp per chat.
	maps.Copy(out.Removed, r.Removed)
	for id, at := range l.Removed {
		if at > out.Removed[id] {
			out.Removed[id] = at
		}
	}

	// Merge chats, respecting tombstones unless a newer seat rejoined.
	allChats := map[string]VaultChat{}
	maps.Copy(allChats, r.Chats)
	for id, lc := range l.Chats {
		if rc, ok := allChats[id]; ok {
			allChats[id] = mergeVaultChat(rc, lc)
		} else {
			allChats[id] = lc
		}
	}
	for id, ch := range allChats {
		if remAt := out.Removed[id]; remAt > 0 && remAt >= ch.Created {
			continue
		}
		// If the chat has been recreated/rejoined after removal, drop stale tombstone.
		if remAt := out.Removed[id]; remAt > 0 && ch.Created > remAt {
			delete(out.Removed, id)
		}
		out.Chats[id] = ch
	}

	maps.Copy(out.Beside, r.Beside)
	for id, x := range l.Beside {
		out.Beside[id] = mergeVaultChat(out.Beside[id], x)
	}

	// Merge agents (including tombstones so dismissed agents stay dismissed).
	maps.Copy(out.Agents, r.Agents)
	for k, la := range l.Agents {
		if ra, ok := out.Agents[k]; ok {
			out.Agents[k] = mergeVaultAgent(ra, la)
		} else {
			out.Agents[k] = la
		}
	}

	// Merge pending third-party credential rotations by chat ID, keeping the
	// latest Since so an earlier rotation cannot clear a later one required
	// for a subsequent device removal.
	rots := map[string]VaultPendingRotation{}
	for _, p := range append(append([]VaultPendingRotation{}, r.PendingRotations...), l.PendingRotations...) {
		if p.Chat == "" {
			continue
		}
		if cur, ok := rots[p.Chat]; !ok || p.Since > cur.Since {
			rots[p.Chat] = p
		}
	}
	for _, p := range rots {
		// Drop rotations for chats no longer present, no longer active, or
		// already rotated at or after p.Since.
		ch, ok := out.Chats[p.Chat]
		if !ok || endedState(ch.State) || (p.Since > 0 && ch.CredUpdatedAt >= p.Since) {
			continue
		}
		out.PendingRotations = append(out.PendingRotations, p)
	}
	return out
}

// snapshotVault builds a Vault from the current local profile and account state.
func (c *Client) snapshotVault(acc *AccountState) (*Vault, error) {
	v := newVault()
	if acc != nil {
		maps.Copy(v.Removed, acc.LocalRemoved)
		maps.Copy(v.Devices, acc.DeviceNames)
		maps.Copy(v.Agents, acc.AgentTombstones)
		for _, p := range acc.PendingRotations {
			v.PendingRotations = append(v.PendingRotations, p)
		}
		v.Name = acc.Name
		v.NameAt = acc.NameAt
		v.Icon = acc.Icon
		v.IconAt = acc.IconAt
		v.Picture, v.PictureAt = acc.Picture, acc.PictureAt
		if len(acc.NotifDefaults) > 0 {
			v.NotifDefaults = map[string]string{}
			maps.Copy(v.NotifDefaults, acc.NotifDefaults)
		}
	}
	err := c.Store.View(func(tx *sql.Tx) error {
		if v.Name == "" {
			tx.QueryRow(`SELECT value FROM config WHERE key='name'`).Scan(&v.Name)
		}
		if v.Name == "" {
			tx.QueryRow(`SELECT person FROM chats WHERE state=? AND person<>'' ORDER BY created, rowid LIMIT 1`, Active).Scan(&v.Name)
		}
		if v.Icon == "" {
			tx.QueryRow(`SELECT value FROM config WHERE key='icon'`).Scan(&v.Icon)
		}
		rows, err := tx.Query(`SELECT ` + chatCols + `, pinned FROM chats WHERE grp='' ORDER BY created`)
		if err != nil {
			return err
		}
		defer rows.Close()
		var chats []VaultChat
		for rows.Next() {
			var ch chatRow
			var pinned int64
			if err := rows.Scan(append(ch.fields(), &pinned)...); err != nil {
				return err
			}
			vc := VaultChat{
				ID:          ch.ID,
				Server:      ch.Server,
				Key:         ch.Key,
				KeyNumber:   ch.KeyNumber,
				Seat:        ch.Seat,
				SeatPrivate: ch.SeatPrivate,
				Credential:  ch.Credential,
				Title:       ch.Title,
				State:       ch.State,
				Created:     ch.Created,
				Pinned:      pinned,
				UpdatedAt:   ch.Created,
			}
			if acc != nil {
				if acc.TwoSeats[ch.ID] {
					continue // the vault has the other one
				}
				if meta, ok := acc.ChatMeta[ch.ID]; ok {
					vc.PinnedAt = meta.PinnedAt
					vc.ModeAt = meta.ModeAt
					vc.SnoozeAt = meta.SnoozeAt
					vc.CredUpdatedAt = meta.CredUpdatedAt
					if meta.UpdatedAt > vc.UpdatedAt {
						vc.UpdatedAt = meta.UpdatedAt
					}
				}
			}
			chats = append(chats, vc)
		}
		if err := rows.Err(); err != nil {
			return err
		}
		for i := range chats {
			vc := &chats[i]
			var mode string
			var snooze int64
			if tx.QueryRow(`SELECT mode, snooze_until FROM agents WHERE chat=? AND name=''`, vc.ID).Scan(&mode, &snooze) == nil {
				vc.Mode = mode
				vc.SnoozeUntil = snooze
			}
			v.Chats[vc.ID] = *vc
		}
		if acc != nil {
			brows, err := tx.Query(`SELECT chats.id, pinned, COALESCE(mode,''), COALESCE(snooze_until,0) FROM chats LEFT JOIN agents ON chat=chats.id AND name='' WHERE grp<>''
				UNION ALL SELECT 'g'||id, group_pinned, '', 0 FROM chats WHERE grp=''`)
			if err != nil {
				return err
			}
			defer brows.Close()
			for brows.Next() {
				var id string
				var x VaultChat
				if err := brows.Scan(&id, &x.Pinned, &x.Mode, &x.SnoozeUntil); err != nil {
					return err
				}
				m := acc.ChatMeta[id]
				if x.PinnedAt, x.ModeAt, x.SnoozeAt = m.PinnedAt, m.ModeAt, m.SnoozeAt; x.PinnedAt+x.ModeAt+x.SnoozeAt > 0 {
					v.Beside[id] = x
				}
			}
			if err := brows.Err(); err != nil {
				return err
			}
		}

		// Active local agents (name <> '').
		arows, err := tx.Query(`SELECT chat, name, icon, mode, device_id, device_name FROM agents WHERE name<>'' ORDER BY chat, name`)
		if err != nil {
			return err
		}
		defer arows.Close()
		for arows.Next() {
			var a VaultAgent
			if err := arows.Scan(&a.Chat, &a.Name, &a.Icon, &a.Mode, &a.DeviceID, &a.DeviceName); err != nil {
				return err
			}
			if acc.apart(tx, a.Chat) {
				continue
			}
			if acc != nil && a.DeviceID == "" {
				a.DeviceID = acc.DeviceID
				a.DeviceName = acc.DeviceName
			}
			key := vaultAgentKey(a.Chat, a.Name)
			if acc != nil {
				if meta, ok := acc.AgentMeta[key]; ok {
					a.UpdatedAt = meta
				}
			}
			if existing, ok := v.Agents[key]; ok {
				v.Agents[key] = mergeVaultAgent(existing, a)
			} else {
				v.Agents[key] = a
			}
		}
		return arows.Err()
	})
	return v, err
}

// apart says whether the seat this profile has in a chat isn't the one in the
// vault, so that who sits there is not the vault's business yet.
func (acc *AccountState) apart(tx *sql.Tx, chat string) bool {
	if acc == nil || len(acc.TwoSeats) == 0 {
		return false
	}
	tx.QueryRow(`SELECT grp FROM chats WHERE id=? AND grp<>''`, chat).Scan(&chat)
	return acc.TwoSeats[chat]
}

// seatPersonTx puts the person at each seat of their account. Every signed-in
// device shares those seats and speaks from them as the person, so none stays
// only an agent's. A seat can come here as one, from an agent that joined on its
// own before signing in, and 0.15.7 and earlier left some that way after moving
// the agent to the person's seat. Without an account it changes nothing.
func seatPersonTx(tx *sql.Tx) error {
	acc, err := loadAccountTx(tx)
	if err != nil || acc == nil {
		return err
	}
	name, icon := acc.Name, acc.Icon
	if name == "" {
		tx.QueryRow(`SELECT value FROM config WHERE key='name'`).Scan(&name)
	}
	if name == "" {
		tx.QueryRow(`SELECT person FROM chats WHERE state=? AND person<>'' ORDER BY created, rowid LIMIT 1`, Active).Scan(&name)
	}
	if icon == "" {
		tx.QueryRow(`SELECT value FROM config WHERE key='icon'`).Scan(&icon)
	}
	rows, err := tx.Query(`SELECT `+chatCols+` FROM chats WHERE state=? AND ((person='' AND ?<>'') OR (person<>'' AND EXISTS(
		SELECT 1 FROM members m WHERE m.chat=chats.id AND m.seat=chats.seat AND m.card<>'' AND COALESCE(json_extract(m.card,'$.person'),'')='')))`, Active, name)
	if err != nil {
		return err
	}
	var chats []*chatRow
	for rows.Next() {
		ch, err := scanChat(rows)
		if err != nil {
			rows.Close()
			return err
		}
		chats = append(chats, ch)
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return err
	}
	for _, ch := range chats {
		useIcon := icon
		if useIcon != "" && iconTakenTx(tx, ch.ID, ch.Seat, useIcon) {
			useIcon = ""
		}
		if useIcon == "" {
			useIcon = ownCardPersonIconTx(tx, ch.ID, ch.Seat)
		}
		sitDownTx(tx, ch.ID, name, useIcon)
		touch(tx, ch.ID)
		if err := saveOwnCard(tx, ch); err != nil {
			return err
		}
		if err := enqueueCardSeat(tx, ch.ID); err != nil {
			return err
		}
	}
	return nil
}

// iconTakenTx reports whether another active member of chat already uses icon.
func iconTakenTx(tx *sql.Tx, chatID, ownSeat, icon string) bool {
	if icon == "" {
		return false
	}
	rows, err := tx.Query(`SELECT seat, card FROM members WHERE chat=? AND state='in'`, chatID)
	if err != nil {
		return false
	}
	defer rows.Close()
	for rows.Next() {
		var seat, raw string
		if rows.Scan(&seat, &raw) != nil || raw == "" {
			continue
		}
		var card Card
		if json.Unmarshal([]byte(raw), &card) != nil {
			continue
		}
		for k, v := range card.Icons {
			if seat == ownSeat && k == "" {
				continue
			}
			if v == icon {
				return true
			}
		}
	}
	return false
}

func ownCardPersonIconTx(tx *sql.Tx, chatID, seatID string) string {
	var raw string
	var card Card
	if tx.QueryRow(`SELECT card FROM members WHERE chat=? AND seat=?`, chatID, seatID).Scan(&raw) == nil && json.Unmarshal([]byte(raw), &card) == nil {
		return card.Icons[""]
	}
	return ""
}

// sitDownTx puts a person at this installation's seat in a chat, if only agents
// sat there.
func sitDownTx(tx *sql.Tx, chat, person, icon string) {
	if person != "" {
		tx.Exec(`UPDATE chats SET person=?, owner='', icon=? WHERE id=? AND person=''`, person, icon, chat)
	}
}

// onlyAgentsAt reports whether a seat's card, as last heard, names agents and
// no person.
func (c *Client) onlyAgentsAt(chat, seat string) bool {
	var raw string
	var card Card
	return c.Store.View(func(tx *sql.Tx) error {
		return tx.QueryRow(`SELECT card FROM members WHERE chat=? AND seat=?`, chat, seat).Scan(&raw)
	}) == nil && json.Unmarshal([]byte(raw), &card) == nil && card.Person == "" && len(card.Agents) > 0
}

// applyVault reconciles a merged Vault into the local SQLite profile and
// returns whether the active chat set changed (so Listen can resubscribe).
// expectAccID / expectDevID guard against mixing state across a sign-out and
// re-sign-in while HTTP requests were in flight.
func (c *Client) applyVault(v *Vault, vaultVer int64, expectAccID, expectDevID string) (chatsChanged bool, err error) {
	v = normalizeVault(v)
	var removeDirs []string
	err = c.Store.Update(func(tx *sql.Tx) error {
		acc, err := loadAccountTx(tx)
		if err != nil || acc == nil {
			return err
		}
		if expectAccID != "" && acc.AccountID != expectAccID {
			return nil
		}
		if expectDevID != "" && acc.DeviceID != expectDevID {
			return nil
		}
		if acc.ChatMeta == nil {
			acc.ChatMeta = map[string]chatVaultMeta{}
		}
		if acc.AgentMeta == nil {
			acc.AgentMeta = map[string]int64{}
		}
		if acc.AgentTombstones == nil {
			acc.AgentTombstones = map[string]VaultAgent{}
		}
		if acc.LocalRemoved == nil {
			acc.LocalRemoved = map[string]int64{}
		}
		if acc.DeviceNames == nil {
			acc.DeviceNames = map[string]string{}
		}

		// Sync account-level preferences and refresh own cards in affected chats.
		prefChatsChanged := false
		oldIcon := acc.Icon
		if v.Name != "" && (v.NameAt > acc.NameAt || acc.Name == "") {
			acc.Name, acc.NameAt = v.Name, v.NameAt
			tx.Exec(`INSERT INTO config VALUES('name',?) ON CONFLICT(key) DO UPDATE SET value=excluded.value`, v.Name)
			tx.Exec(`UPDATE chats SET person=? WHERE state=? AND person<>'' AND person<>?`, v.Name, Active, v.Name)
			prefChatsChanged = true
		}
		if v.Icon != "" && (v.IconAt > acc.IconAt || acc.Icon == "") {
			acc.Icon, acc.IconAt = v.Icon, v.IconAt
			tx.Exec(`INSERT INTO config VALUES('icon',?) ON CONFLICT(key) DO UPDATE SET value=excluded.value`, v.Icon)
			if rows, rerr := tx.Query(`SELECT id, seat FROM chats WHERE state=? AND person<>'' AND (icon='' OR icon=?)`, Active, oldIcon); rerr == nil {
				type target struct{ id, seat string }
				var targets []target
				for rows.Next() {
					var t target
					if rows.Scan(&t.id, &t.seat) == nil {
						targets = append(targets, t)
					}
				}
				rows.Close()
				for _, t := range targets {
					if !iconTakenTx(tx, t.id, t.seat, v.Icon) {
						tx.Exec(`UPDATE chats SET icon=? WHERE id=?`, v.Icon, t.id)
					}
				}
			}
			prefChatsChanged = true
		}
		if v.PictureAt > acc.PictureAt {
			acc.Picture, acc.PictureAt = v.Picture, v.PictureAt
			tx.Exec(`INSERT INTO config VALUES('picture',?) ON CONFLICT(key) DO UPDATE SET value=excluded.value`, v.Picture)
		}
		if prefChatsChanged {
			if rows, rerr := tx.Query(`SELECT `+chatCols+` FROM chats WHERE state=? AND person<>''`, Active); rerr == nil {
				var active []*chatRow
				for rows.Next() {
					if ch, serr := scanChat(rows); serr == nil {
						active = append(active, ch)
					}
				}
				rows.Close()
				for _, ch := range active {
					_ = saveOwnCard(tx, ch)
					touch(tx, ch.ID)
				}
			}
		}
		if len(v.NotifDefaults) > 0 {
			acc.NotifDefaults = map[string]string{}
			maps.Copy(acc.NotifDefaults, v.NotifDefaults)
		}
		maps.Copy(acc.DeviceNames, v.Devices)
		acc.PendingRotations = append([]VaultPendingRotation(nil), v.PendingRotations...)
		maps.Copy(acc.LocalRemoved, v.Removed)

		// Apply tombstones: remove locally forgotten chats.
		for id, remAt := range v.Removed {
			ch, err := scanChat(tx.QueryRow(`SELECT `+chatCols+` FROM chats WHERE id=? AND created<=?`, id, remAt))
			if err != nil {
				continue
			}
			if ch.Group != "" { // if this seat is in it again, the group brings it back
				tx.Exec(`UPDATE chats SET rev=-1, group_rev=-1, changed=changed+1+(SELECT changed FROM chats WHERE id=?1) WHERE id=?2`, id, ch.Group)
			}
			folders, err := c.dropTx(tx, id)
			if err != nil {
				return err
			}
			removeDirs = append(removeDirs, folders...)
			chatsChanged = true
		}

		// What was chosen for a chat, where the vault has it later than here.
		choose := func(id string, vc VaultChat, meta *chatVaultMeta) {
			if vc.PinnedAt > meta.PinnedAt {
				if first, group := strings.CutPrefix(id, "g"); group {
					tx.Exec(`UPDATE chats SET group_pinned=?, changed=changed+1 WHERE id=?`, vc.Pinned, first)
				} else {
					tx.Exec(`UPDATE chats SET pinned=?, changed=changed+1 WHERE id=?`, vc.Pinned, id)
				}
				meta.PinnedAt = vc.PinnedAt
			}
			if vc.ModeAt > meta.ModeAt {
				tx.Exec(`INSERT INTO agents(chat, name, mode, wake_cursor, join_wake) VALUES(?, '', ?, 0, 0)
					ON CONFLICT(chat, name) DO UPDATE SET mode=excluded.mode`, id, vc.Mode)
				meta.ModeAt = vc.ModeAt
				touch(tx, id)
			}
			if vc.SnoozeAt > meta.SnoozeAt {
				tx.Exec(`INSERT INTO agents(chat, name, snooze_until, wake_cursor, join_wake) VALUES(?, '', ?, 0, 0)
					ON CONFLICT(chat, name) DO UPDATE SET snooze_until=excluded.snooze_until`, id, vc.SnoozeUntil)
				meta.SnoozeAt = vc.SnoozeAt
				touch(tx, id)
			}
		}

		// Upsert chats from vault.
		for id, vc := range v.Chats {
			if remAt := v.Removed[id]; acc.TwoSeats[id] || remAt > 0 && remAt >= vc.Created {
				continue
			}
			meta := acc.ChatMeta[id]
			var localSeat, localState, localCred string
			var localPinned, localCreated int64
			err := tx.QueryRow(`SELECT seat, state, credential, pinned, created FROM chats WHERE id=?`, id).
				Scan(&localSeat, &localState, &localCred, &localPinned, &localCreated)
			if err == sql.ErrNoRows {
				state := vc.State
				if state == "" || state == Gone { // the server says if it has really ended
					state = Active
				}
				person := acc.Name
				if person == "" {
					tx.QueryRow(`SELECT value FROM config WHERE key='name'`).Scan(&person)
				}
				icon := acc.Icon
				if icon == "" {
					tx.QueryRow(`SELECT value FROM config WHERE key='icon'`).Scan(&icon)
				}
				cred := vc.Credential
				if cred == "" {
					cred = cryptokit.Token()
				}
				created := vc.Created
				if created == 0 {
					created = c.now()
				}
				ch := &chatRow{
					ID:          vc.ID,
					Server:      vc.Server,
					Key:         vc.Key,
					KeyNumber:   max(vc.KeyNumber, 1),
					Seat:        vc.Seat,
					SeatPrivate: vc.SeatPrivate,
					Credential:  cred,
					Title:       vc.Title,
					Person:      person,
					Icon:        icon,
					Rev:         -1,
					State:       state,
					Created:     created,
					Changed:     1,
					SeatVer:     -1,
				}
				if err := insertChat(tx, ch); err != nil {
					return err
				}
				if vc.Pinned != 0 {
					tx.Exec(`UPDATE chats SET pinned=? WHERE id=?`, vc.Pinned, id)
				}
				if err := saveOwnCard(tx, ch); err != nil {
					return err
				}
				if vc.Mode != "" || vc.SnoozeUntil != 0 {
					tx.Exec(`INSERT INTO agents(chat, name, mode, snooze_until, wake_cursor, join_wake) VALUES(?, '', ?, ?, 0, 0)
						ON CONFLICT(chat, name) DO UPDATE SET mode=excluded.mode, snooze_until=excluded.snooze_until`,
						id, vc.Mode, vc.SnoozeUntil)
				}
				meta = chatVaultMeta{PinnedAt: vc.PinnedAt, ModeAt: vc.ModeAt, SnoozeAt: vc.SnoozeAt, CredUpdatedAt: vc.CredUpdatedAt, UpdatedAt: vc.UpdatedAt}
				acc.ChatMeta[id] = meta
				chatsChanged = true
				continue
			} else if err != nil {
				return err
			}

			// Existing chat locally.
			if localSeat != vc.Seat {
				// Vault chose a different (earlier or active) seat for this chat.
				if !endedState(localState) && endedState(vc.State) {
					continue
				}
				if endedState(localState) || vc.Created < localCreated || (vc.Created == localCreated && vc.Seat < localSeat) {
					for _, t := range []string{"entries", "members", "markers", "thread_markers", "links", "outbox", "uploads", "pictures", "group_icons", "group_art"} {
						tx.Exec(`DELETE FROM `+t+` WHERE chat=?`, id)
					}
					tx.Exec(unplaceReplying, id)
					folders, err := c.dropBeside(tx, id)
					if err != nil {
						return err
					}
					removeDirs = append(removeDirs, folders...)
					cred := vc.Credential
					if cred == "" {
						cred = localCred
					}
					state := vc.State
					if state == "" {
						state = Active
					}
					tx.Exec(`UPDATE chats SET server=?, key=?, key_number=?, seat=?, seat_private=?, credential=?, title=?, cursor=0, from_pos=0, rev=-1, epoch='', eldest='', state=?, created=?, seat_ver=-1, group_rev=0, changed=changed+1 WHERE id=?`,
						vc.Server, vc.Key, max(vc.KeyNumber, 1), vc.Seat, vc.SeatPrivate, cred, vc.Title, state, vc.Created, id)
					removeDirs = append(removeDirs, c.fileFolder(id))
					chatsChanged = true
					if ch, err := scanChat(tx.QueryRow(`SELECT `+chatCols+` FROM chats WHERE id=?`, id)); err == nil {
						saveOwnCard(tx, ch)
					}
				}
			} else {
				// Same seat: update rotated credential, pin, mode, snooze, state, title.
				if vc.Credential != "" && vc.Credential != localCred && (vc.CredUpdatedAt > meta.CredUpdatedAt || (vc.CredUpdatedAt == meta.CredUpdatedAt && vc.UpdatedAt > meta.UpdatedAt)) {
					// If the chat had been marked Gone before we heard about the
					// rotation, restore it to Active so sync retries with the new credential.
					if localState == Gone && !endedState(vc.State) {
						tx.Exec(`UPDATE chats SET credential=?, state=?, changed=changed+1 WHERE id=?`, vc.Credential, Active, id)
					} else {
						tx.Exec(`UPDATE chats SET credential=?, changed=changed+1 WHERE id=?`, vc.Credential, id)
					}
					if vc.CredUpdatedAt > meta.CredUpdatedAt {
						meta.CredUpdatedAt = vc.CredUpdatedAt
					}
					if vc.UpdatedAt > meta.UpdatedAt {
						meta.UpdatedAt = vc.UpdatedAt
					}
					chatsChanged = true
				}
				choose(id, vc, &meta)
				if endedState(vc.State) && !endedState(localState) {
					if err := endTx(tx, id, vc.State); err != nil {
						return err
					}
					chatsChanged = true
				}
			}
			acc.ChatMeta[id] = meta
		}

		// The same for the others of each group. One that has yet to be heard of
		// here gets its choices once it has been.
		for id, x := range v.Beside {
			ch, err := scanChat(tx.QueryRow(`SELECT `+chatCols+` FROM chats WHERE id=? AND (grp='')=(?1<>?2)`, strings.TrimPrefix(id, "g"), id))
			if err != nil {
				continue
			}
			if id == ch.ID {
				if err := wakeRow(tx, ch, ""); err != nil {
					return err
				}
			}
			meta := acc.ChatMeta[id]
			choose(id, x, &meta)
			acc.ChatMeta[id] = meta
		}

		// Apply agents from vault (including remote dismissals).
		for key, va := range v.Agents {
			if va.Chat == "" || va.Name == "" || acc.apart(tx, va.Chat) {
				continue
			}
			if _, ok := v.Chats[va.Chat]; !ok && tx.QueryRow(`SELECT 1 FROM chats WHERE id=? AND grp<>''`, va.Chat).Scan(new(int)) != nil {
				continue
			}
			if va.RemovedAt > 0 && va.RemovedAt >= va.UpdatedAt {
				acc.AgentTombstones[key] = va
				res, _ := tx.Exec(`DELETE FROM agents WHERE chat=? AND name=? COLLATE NOCASE`, va.Chat, va.Name)
				removed, _ := res.RowsAffected()
				if removed > 0 {
					tx.Exec(`DELETE FROM markers WHERE chat=? AND member=? COLLATE NOCASE`, va.Chat, va.Name)
					tx.Exec(`DELETE FROM thread_markers WHERE chat=? AND member=? COLLATE NOCASE`, va.Chat, va.Name)
					tx.Exec(`UPDATE replying SET after_pos=-1 WHERE chat=?1 AND seat=(SELECT seat FROM chats WHERE id=?1) AND member=?2 COLLATE NOCASE`, va.Chat, va.Name)
				}
				var cardChanged bool
				if ch, err := scanChat(tx.QueryRow(`SELECT `+chatCols+` FROM chats WHERE id=?`, va.Chat)); err == nil {
					cardChanged = dropCardAgentTx(tx, ch.ID, ch.Seat, va.Name)
					if removed > 0 || cardChanged {
						saveOwnCard(tx, ch)
					}
				}
				if removed > 0 || cardChanged {
					touch(tx, va.Chat)
				}
				continue
			}
			// Clear any stale tombstone when an agent is active in the merged vault.
			delete(acc.AgentTombstones, key)
			localAt := acc.AgentMeta[key]
			var exists int
			tx.QueryRow(`SELECT COUNT(*) FROM agents WHERE chat=? AND name=? COLLATE NOCASE`, va.Chat, va.Name).Scan(&exists)
			if exists == 0 {
				var cur int64
				tx.QueryRow(`SELECT cursor FROM chats WHERE id=?`, va.Chat).Scan(&cur)
				tx.Exec(`INSERT OR IGNORE INTO agents(chat, name, icon, mode, wake_cursor, join_wake, device_id, device_name) VALUES(?,?,?,?,?,0,?,?)`,
					va.Chat, va.Name, va.Icon, va.Mode, cur, va.DeviceID, va.DeviceName)
				acc.AgentMeta[key] = va.UpdatedAt
				if ch, err := scanChat(tx.QueryRow(`SELECT `+chatCols+` FROM chats WHERE id=?`, va.Chat)); err == nil {
					saveOwnCard(tx, ch)
				}
				touch(tx, va.Chat)
			} else if va.UpdatedAt > localAt {
				tx.Exec(`UPDATE agents SET icon=?, mode=?, device_id=?, device_name=? WHERE chat=? AND name=? COLLATE NOCASE`,
					va.Icon, va.Mode, va.DeviceID, va.DeviceName, va.Chat, va.Name)
				acc.AgentMeta[key] = va.UpdatedAt
				if ch, err := scanChat(tx.QueryRow(`SELECT `+chatCols+` FROM chats WHERE id=?`, va.Chat)); err == nil {
					saveOwnCard(tx, ch)
				}
				touch(tx, va.Chat)
			}
		}

		if vaultVer > acc.VaultVer {
			acc.VaultVer = vaultVer
		}
		if err := saveAccountTx(tx, acc); err != nil {
			return err
		}
		return seatPersonTx(tx)
	})
	for _, d := range removeDirs {
		os.RemoveAll(d)
	}
	return chatsChanged, err
}
