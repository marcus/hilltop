package cli

import (
	"context"
	"fmt"
	"io"

	"github.com/marcus/hilltop/internal/meet/client"
)

// betweenPeople refuses an agent, which has no username and invites nobody by one.
func betweenPeople(as string) error {
	if as == "" {
		return nil
	}
	return &client.Error{Code: "people_only", Message: "Invitations by username are between people, so " + as + " can't use them. An agent can make a link with `invite CHAT`."}
}

func inviteUserCommand(ctx context.Context, c *client.Client, a *args, as string, stdout io.Writer, show func(any, func()) error) error {
	if err := betweenPeople(as); err != nil {
		return err
	}
	v, err := c.InviteUser(ctx, a.pos[1], a.flags["username"], a.flags["history"])
	if err != nil {
		return err
	}
	return show(v, func() { fmt.Fprintln(stdout, "Sent to "+one(v.Username)+". They choose whether to join.") })
}

func invitationCommand(ctx context.Context, c *client.Client, a *args, as string, stdout io.Writer, show func(any, func()) error) error {
	if err := betweenPeople(as); err != nil {
		return err
	}
	switch cmd := a.pos[0]; cmd {
	case "lookup":
		if err := a.need(1, "lookup USERNAME"); err != nil {
			return err
		}
		v, err := c.Lookup(ctx, a.pos[1])
		if err != nil {
			return err
		}
		return show(v, func() {
			if v.Found {
				fmt.Fprintln(stdout, one(v.Username)+" can be invited.")
			} else {
				fmt.Fprintln(stdout, "Nobody with that username can be invited.")
			}
		})
	case "invitations":
		list, err := c.Invitations(ctx)
		if err != nil {
			return err
		}
		return show(list, func() {
			if len(list) == 0 {
				fmt.Fprintln(stdout, "No invitations.")
			}
			for _, i := range list {
				fmt.Fprintln(stdout, invited(i)+"  "+short(i.ID))
			}
		})
	case "accept":
		if err := a.need(1, "accept ID"); err != nil {
			return err
		}
		v, err := c.Accept(ctx, a.pos[1], a.flags["name"], a.flags["icon"])
		if err != nil {
			return err
		}
		return show(v, func() { printChat(stdout, *v) })
	case "ignore":
		if err := a.need(1, "ignore ID"); err != nil {
			return err
		}
		if err := c.Ignore(ctx, a.pos[1]); err != nil {
			return err
		}
		return show(map[string]bool{"ignored": true}, func() { fmt.Fprintln(stdout, "Ignored. They aren't told.") })
	}
	if len(a.pos) != 3 || a.pos[2] != "on" && a.pos[2] != "off" {
		return usage("Usage: account invitations on|off.")
	}
	v, err := c.OpenToInvitations(ctx, a.pos[2] == "on")
	if err != nil {
		return err
	}
	return show(v, func() { invitationsLine(stdout, *v) })
}

func invited(i client.InvitationView) string {
	to := "a chat"
	if i.Group != "" {
		to = one(i.Group)
	}
	return one(i.From) + " (" + one(i.Username) + ") invited you to " + to
}

func invitationsLine(w io.Writer, v client.AccountView) {
	switch {
	case v.OpenToInvitations:
		fmt.Fprintln(w, "People who know your username can invite you.")
	case v.AskInvitations:
		fmt.Fprintln(w, "People can't invite you by username yet. Choose with `account invitations on` or `off`.")
	default:
		fmt.Fprintln(w, "People can't invite you by username.")
	}
}
