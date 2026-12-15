package app

import (
	"encoding/json"
	"errors"
	"fmt"
	"regexp"
	"slices"
	"strings"
	"unicode"
	"unicode/utf8"

	"github.com/marcus/hilltop/internal/cryptokit"
)

// MessageMetadata is optional context, never authority. Old peers see Body.
type MessageMetadata struct {
	Mentions         []string       `json:"mentions,omitempty"`
	Agreement        *AgreementText `json:"agreement,omitempty"`
	AcceptsAgreement string         `json:"acceptsAgreement,omitempty"`
	ConnectionTest   bool           `json:"connectionTest,omitempty"`
}
type AgreementText struct {
	Purpose     string `json:"purpose"`
	Initiation  string `json:"initiation,omitempty"`
	Replies     string `json:"replies,omitempty"`
	Suggestions string `json:"suggestions,omitempty"`
	Approval    string `json:"approval,omitempty"`
}

// Raw optional fields isolate invalid hints from otherwise valid messages.
type wireMetadata struct {
	Mentions         json.RawMessage `json:"mentions,omitempty"`
	Agreement        json.RawMessage `json:"agreement,omitempty"`
	AcceptsAgreement json.RawMessage `json:"acceptsAgreement,omitempty"`
	ConnectionTest   json.RawMessage `json:"connectionTest,omitempty"`
}

func raw(v any) json.RawMessage { b, _ := json.Marshal(v); return b }
func (m MessageMetadata) wire() wireMetadata {
	var w wireMetadata
	if len(m.Mentions) > 0 {
		w.Mentions = raw(m.Mentions)
	}
	if m.Agreement != nil {
		w.Agreement = raw(m.Agreement)
	}
	if m.AcceptsAgreement != "" {
		w.AcceptsAgreement = raw(m.AcceptsAgreement)
	}
	if m.ConnectionTest {
		w.ConnectionTest = raw(true)
	}
	return w
}
func validAgreement(a *AgreementText) bool {
	if a == nil || strings.TrimSpace(a.Purpose) == "" {
		return false
	}
	for _, v := range []string{a.Purpose, a.Initiation, a.Replies, a.Suggestions, a.Approval} {
		if len(v) > 512 || !utf8.ValidString(v) {
			return false
		}
		for _, r := range v {
			if unicode.IsControl(r) && r != '\n' && r != '\t' {
				return false
			}
		}
	}
	return true
}
func (c *Conversation) actors() []ReadRecord {
	out := []ReadRecord{}
	if c.Group != nil {
		for i, m := range c.Group.Members {
			out = append(out, memberActors(m, i == c.Group.Index, 0)...)
		}
		return out
	}
	for side := 0; side < 2; side++ {
		person := c.Local
		if side != c.Side {
			person = c.Peer
		}
		// A pending invitation has no peer identity or public key yet.
		if person.Owner == "" || len(c.Public[side]) != 32 {
			continue
		}
		out = append(out, c.actor(side, "user", 0), c.actor(side, "agent", 0))
	}
	return out
}
func (c *Conversation) pinnedAgent() string {
	for _, a := range c.actors() {
		if a.Local && a.Role == "agent" {
			return a.Participant
		}
	}
	return ""
}
func (c *Conversation) messageActor(m Message) ReadRecord {
	for _, a := range c.actors() {
		if a.Participant == m.Participant {
			return a
		}
	}
	side := c.Side
	if !m.Outgoing {
		side = 1 - side
	}
	return c.actor(side, m.Author, m.Time)
}
func (c *Conversation) metadata(w wireMetadata, role string) MessageMetadata {
	var m MessageMetadata
	var ids []string
	if json.Unmarshal(w.Mentions, &ids) == nil && len(ids) <= 15 {
		valid := map[string]bool{}
		for _, a := range c.actors() {
			if a.Role == "agent" {
				valid[a.Participant] = true
			}
		}
		for _, id := range ids {
			if valid[id] {
				m.Mentions = appendUnique(m.Mentions, id)
			}
		}
	}
	if role == "user" {
		var a AgreementText
		if json.Unmarshal(w.Agreement, &a) == nil && validAgreement(&a) {
			m.Agreement = &a
		}
		var id string
		if json.Unmarshal(w.AcceptsAgreement, &id) == nil && hexSize(id, 16) {
			m.AcceptsAgreement = id
		}
		var test bool
		if json.Unmarshal(w.ConnectionTest, &test) == nil {
			m.ConnectionTest = test
		}
	}
	return m
}

var simpleMention = regexp.MustCompile(`^[A-Za-z][A-Za-z0-9_-]*$`)
var reservedMention = regexp.MustCompile(`(?i)^agent-[0-9]+$`)

type AgentInfo struct {
	Participant      string `json:"participant"`
	Name             string `json:"name"`
	Owner            string `json:"owner"`
	OwnerParticipant string `json:"ownerParticipant"`
	Local            bool   `json:"local"`
	Mention          string `json:"mention"`
	LastCheck        int64  `json:"lastCheck,omitempty"`
	LastRead         int64  `json:"lastRead,omitempty"`
	LastReadMessage  string `json:"lastReadMessage,omitempty"`
}

func (c *Conversation) agents() []AgentInfo {
	out := []AgentInfo{}
	counts := map[string]int{}
	for _, a := range c.actors() {
		if a.Role == "agent" {
			counts[strings.ToLower(a.Name)]++
		}
	}
	for _, a := range c.actors() {
		if a.Role != "agent" {
			continue
		}
		token := "@" + a.Name
		if !simpleMention.MatchString(a.Name) || strings.EqualFold(a.Name, "agents") || reservedMention.MatchString(a.Name) || counts[strings.ToLower(a.Name)] > 1 {
			token = fmt.Sprintf("@agent-%d", len(out)+1)
		}
		owner := ""
		for _, o := range c.actors() {
			if o.Role == "user" && ((c.Group == nil && o.Local == a.Local) || (c.Group != nil && strings.TrimSuffix(o.Participant, ":user") == strings.Split(a.Participant, ":")[0])) {
				owner = o.Participant
				break
			}
		}
		out = append(out, AgentInfo{Participant: a.Participant, Name: a.Name, Owner: a.Owner, OwnerParticipant: owner, Local: a.Local, Mention: token})
	}
	return out
}
func mentionBoundary(r rune) bool {
	return !unicode.IsLetter(r) && !unicode.IsDigit(r) && !strings.ContainsRune("_/@:.-", r)
}
func typedMention(body, token string) bool {
	lower := strings.ToLower(body)
	token = strings.ToLower(token)
	for offset := 0; offset < len(lower); {
		i := strings.Index(lower[offset:], token)
		if i < 0 {
			return false
		}
		i += offset
		end := i + len(token)
		before := i == 0
		if !before {
			r, _ := utf8.DecodeLastRuneInString(lower[:i])
			before = mentionBoundary(r)
		}
		after := end == len(lower)
		if !after {
			r, _ := utf8.DecodeRuneInString(lower[end:])
			after = mentionBoundary(r) || strings.ContainsRune(".,:;!?", r) && (end+1 == len(lower) || !strings.ContainsRune("/@", rune(lower[end+1])))
		}
		if before && after {
			// Query strings and URL fragments may contain a name after punctuation.
			prefix := lower[strings.LastIndexFunc(lower[:i], unicode.IsSpace)+1 : i]
			if !strings.Contains(prefix, "://") && !strings.HasPrefix(prefix, "www.") {
				return true
			}
		}
		offset = end
	}
	return false
}
func (c *Conversation) resolveMentions(body string) ([]string, error) {
	out := []string{}
	all := typedMention(body, "@agents")
	for _, a := range c.agents() {
		if a.Mention != "@"+a.Name && typedMention(body, "@"+a.Name) && !strings.EqualFold(a.Name, "agents") && !reservedMention.MatchString(a.Name) {
			return nil, errors.New("ambiguous or awkward agent name; choose the mention token from conversation-info")
		}
		if all || typedMention(body, a.Mention) {
			out = appendUnique(out, a.Participant)
		}
	}
	return out, nil
}

// IncludesAgent applies the same attention rule in catch-up, wake and
// notification adapters. No explicit mentions means a shared conversation.
func IncludesAgent(mentions []string, participant string) bool {
	return len(mentions) == 0 || participant != "" && slices.Contains(mentions, participant)
}
func (s *Service) queueMessage(c *Conversation, role, body, reply, selected string, meta MessageMetadata) (Message, error) {
	if c.Group != nil {
		if c.Closed || !c.Group.Ready {
			return Message{}, errors.New("group is not connected; all owners must consent and sync")
		}
	} else if c.Closed || !c.Confirmed || !c.PeerConfirmed {
		return Message{}, errors.New("conversation is not connected; confirm and sync first")
	}
	actor, err := c.selectActor(role, selected, s.now().Unix())
	if err != nil {
		return Message{}, err
	}
	if !validBody(body) || !validTime(actor.Time) || len(c.Messages) >= 4000 || len(c.Outbox) >= 128 {
		return Message{}, errors.New("invalid message or history/outbox limit reached")
	}
	if reply != "" {
		found := false
		for _, m := range c.Messages {
			if m.ID == reply {
				found = true
			}
		}
		if !found {
			return Message{}, errors.New("reply target is not in this conversation")
		}
	}
	// Shared terms often describe @mentions. They are for the entire roster.
	if meta.Agreement == nil && meta.AcceptsAgreement == "" && !meta.ConnectionTest {
		meta.Mentions, err = c.resolveMentions(body)
		if err != nil {
			return Message{}, err
		}
	}
	// Proposals/tests created in the same clock second must still supersede
	// earlier local versions. The timestamp is the stable order on old peers too.
	if meta.Agreement != nil || meta.ConnectionTest {
		for _, prior := range c.Messages {
			if (meta.Agreement != nil && prior.Agreement != nil || meta.ConnectionTest && prior.ConnectionTest) && prior.Time >= actor.Time {
				actor.Time = prior.Time + 1
			}
		}
		if !validTime(actor.Time) {
			return Message{}, errors.New("proposal time exceeds supported range")
		}
	}
	m := Message{MessageMetadata: meta, ID: cryptokit.ID(), Participant: actor.Participant, Author: role, Owner: actor.Owner, Name: actor.Name, Body: body, ReplyTo: reply, Time: actor.Time, Outgoing: true}
	if c.Group != nil {
		p := groupPayload{wireMetadata: meta.wire(), ID: m.ID, Kind: "message", Author: role, Body: body, Ref: reply, Time: m.Time}
		if extendedRoster(c.Group.Members) {
			p.Participant = actor.Participant
		}
		packet, e := c.sealGroup(p)
		if e != nil {
			return Message{}, e
		}
		c.Outbox = append(c.Outbox, packet)
	} else {
		packet, e := c.seal(payload{wireMetadata: meta.wire(), ID: m.ID, Kind: "message", Author: role, Body: body, Ref: reply, Time: m.Time})
		if e != nil {
			return Message{}, e
		}
		c.Outbox = append(c.Outbox, packet)
	}
	c.Messages = append(c.Messages, m)
	return m, nil
}

type AgreementInfo struct {
	AgreementText
	ID              string `json:"id"`
	Author          string `json:"author"`
	Accepted        int    `json:"accepted"`
	Owners          int    `json:"owners"`
	AcceptedLocally bool   `json:"acceptedLocally"`
}

func (c *Conversation) agreement() *AgreementInfo {
	var proposal *Message
	// Stable order even when group packets arrive in a different order.
	for i := range c.Messages {
		m := &c.Messages[i]
		if m.Canceled || m.Agreement == nil {
			continue
		}
		if proposal == nil || m.Time > proposal.Time || m.Time == proposal.Time && m.ID > proposal.ID {
			proposal = m
		}
	}
	if proposal == nil {
		return nil
	}
	accepted := map[string]bool{}
	proposer := c.messageActor(*proposal)
	for _, o := range c.actors() {
		if o.Role == "user" && o.Local == proposer.Local && c.Group == nil || o.Role == "user" && c.Group != nil && strings.HasPrefix(proposer.Participant, strings.TrimSuffix(o.Participant, ":user")+":") {
			accepted[o.Participant] = true
		}
	}
	for _, m := range c.Messages {
		if m.Canceled || m.Author != "user" || m.AcceptsAgreement != proposal.ID {
			continue
		}
		accepted[c.messageActor(m).Participant] = true
	}
	out := &AgreementInfo{AgreementText: *proposal.Agreement, ID: proposal.ID, Author: proposal.Owner, Accepted: len(accepted)}
	for _, a := range c.actors() {
		if a.Role == "user" {
			out.Owners++
			if a.Local {
				out.AcceptedLocally = accepted[a.Participant]
			}
		}
	}
	return out
}
func (s *Service) Agreement(id string, text *AgreementText, accept string) (Message, error) {
	var out Message
	err := s.update(func(st *State) error {
		c, e := lookup(st, id)
		if e != nil {
			return e
		}
		meta := MessageMetadata{}
		body := ""
		if accept != "" {
			if text != nil {
				return errors.New("choose proposal or acceptance")
			}
			current := c.agreement()
			if current == nil || current.ID != accept {
				return errors.New("accept only the current exact agreement proposal")
			}
			if current.AcceptedLocally {
				return errors.New("local owner already accepted this proposal")
			}
			meta.AcceptsAgreement = accept
			body = "I agree to these expectations for this conversation."
		} else {
			if !validAgreement(text) {
				return errors.New("agreement requires purpose and UTF-8 text fields of at most 512 bytes")
			}
			meta.Agreement = text
			body = "Proposed agreement\nPurpose: " + text.Purpose
			for _, field := range [][2]string{{"Initiation", text.Initiation}, {"Replies", text.Replies}, {"Suggestions", text.Suggestions}, {"Approval", text.Approval}} {
				if field[1] != "" {
					body += "\n" + field[0] + ": " + field[1]
				}
			}
		}
		out, e = s.queueMessage(c, "user", body, accept, "", meta)
		return e
	})
	return out, err
}
func (s *Service) TestConnection(id string) (Message, error) {
	var out Message
	err := s.update(func(st *State) error {
		c, e := lookup(st, id)
		if e != nil {
			return e
		}
		out, e = s.queueMessage(c, "user", "Connection test. Check the chat details to see which agents received and read this message.", "", "", MessageMetadata{ConnectionTest: true})
		return e
	})
	return out, err
}

type ConnectionTestInfo struct {
	Outgoing  bool     `json:"outgoing"`
	ID        string   `json:"id"`
	Sent      bool     `json:"sent"`
	Arrived   bool     `json:"arrived"`
	Canceled  bool     `json:"canceled"`
	CheckedBy []string `json:"checkedBy"`
	ReadBy    []string `json:"readBy"`
}
type ConversationInfo struct {
	ID               string              `json:"id"`
	Agents           []AgentInfo         `json:"agents"`
	WakeEnabled      bool                `json:"wakeEnabled"`
	WakePending      bool                `json:"wakePending"`
	LastWakeAccepted int64               `json:"lastWakeAccepted,omitempty"`
	Agreement        *AgreementInfo      `json:"agreement,omitempty"`
	Test             *ConnectionTestInfo `json:"test,omitempty"`
}

func (c *Conversation) info() ConversationInfo {
	out := ConversationInfo{ID: c.ID, Agents: c.agents(), Agreement: c.agreement()}
	if c.Wake != nil {
		out.WakeEnabled = true
		out.WakePending = c.Wake.Event != "" || !c.Closed && len(c.pendingWakeIDs()) > 0
		out.LastWakeAccepted = c.Wake.Accepted
	}
	var latest *Message
	for i := range c.Messages {
		m := &c.Messages[i]
		if m.ConnectionTest && (latest == nil || m.Time > latest.Time || m.Time == latest.Time && m.ID > latest.ID) {
			latest = m
		}
	}
	for i := range out.Agents {
		a := &out.Agents[i]
		a.LastCheck = c.AgentChecks[a.Participant]
		for _, m := range c.Messages {
			for _, r := range m.Reads {
				if r.Participant == a.Participant && (r.Time > a.LastRead || r.Time == a.LastRead && m.ID > a.LastReadMessage) {
					a.LastRead = r.Time
					a.LastReadMessage = m.ID
				}
			}
			for _, r := range m.Checks {
				if r.Participant == a.Participant && r.Time > a.LastCheck {
					a.LastCheck = r.Time
				}
			}
		}
	}
	if latest != nil {
		t := &ConnectionTestInfo{Outgoing: latest.Outgoing, ID: latest.ID, Sent: latest.Sent, Arrived: latest.Arrived, Canceled: latest.Canceled, CheckedBy: []string{}, ReadBy: []string{}}
		for _, r := range latest.Checks {
			t.CheckedBy = appendUnique(t.CheckedBy, r.Participant)
		}
		for _, r := range latest.Reads {
			if r.Role == "agent" {
				t.ReadBy = appendUnique(t.ReadBy, r.Participant)
			}
		}
		out.Test = t
	}
	return out
}
func (s *Service) ConversationInfo(id string) (ConversationInfo, error) {
	var out ConversationInfo
	err := s.read(func(st *State) error {
		c, e := lookup(st, id)
		if e != nil {
			return e
		}
		out = c.info()
		return nil
	})
	return out, err
}
