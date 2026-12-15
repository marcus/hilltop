package app

import (
	"errors"
	"unicode"
	"unicode/utf8"
)

// ChatLabelInput updates only fields explicitly supplied by the caller.
type ChatLabelInput struct {
	LocalTitle    *string `json:"localTitle"`
	InvitationFor *string `json:"invitationFor"`
}

func validLabel(s string) bool {
	if !utf8.ValidString(s) || len(s) > 64 {
		return false
	}
	for _, r := range s {
		if unicode.IsControl(r) {
			return false
		}
	}
	return true
}
func (s *Service) ChatLabel(id string, in ChatLabelInput) (View, error) {
	var out View
	err := s.update(func(st *State) error {
		c, err := lookup(st, id)
		if err != nil {
			return err
		}
		if in.LocalTitle == nil && in.InvitationFor == nil {
			return errors.New("supply localTitle or invitationFor")
		}
		for _, v := range []*string{in.LocalTitle, in.InvitationFor} {
			if v != nil && !validLabel(*v) {
				return errors.New("labels must be at most 64 UTF-8 bytes without controls")
			}
		}
		if in.LocalTitle != nil {
			c.LocalTitle = *in.LocalTitle
		}
		if in.InvitationFor != nil {
			c.InvitationFor = *in.InvitationFor
		}
		out = s.view(c)
		return nil
	})
	return out, err
}
func inboxView(c *Conversation, v View) View {
	v.LocalTitle, v.InvitationFor = c.LocalTitle, c.InvitationFor
	for _, m := range c.Messages {
		if m.Time > v.LastActivity {
			v.LastActivity = m.Time
		}
		// Closed and legacy chats cannot acknowledge reads, so no badge can clear.
		if !v.SupportsReads || v.Status != "connected" || m.Canceled || m.Outgoing && m.Author == "user" {
			continue
		}
		read := false
		for _, r := range m.Reads {
			if r.Local && r.Role == "user" {
				read = true
				break
			}
		}
		if !read {
			v.UnreadCount++
		}
	}
	return v
}
