package cli

import (
	"context"
	"fmt"
	"io"
	"strings"

	"github.com/marcus/hilltop/internal/meet/client"
)

func inviteUserCommand(ctx context.Context, c *client.Client, a *args, as string, stdout io.Writer, show func(any, func()) error) error {
	if as != "" {
		return client.ErrPeopleOnly
	}
	v, err := c.InviteUserWith(ctx, a.pos[1], a.flags["username"], client.Inviting{History: a.flags["history"], OnlyChat: a.flags["only-chat"] != ""})
	if err != nil {
		return err
	}
	return show(v, func() { fmt.Fprintln(stdout, "Sent to "+one(v.Username)+". They choose whether to join.") })
}

func onlyChatCommand(ctx context.Context, c *client.Client, a *args, stdout io.Writer, show func(any, func()) error) error {
	if err := a.need(2, "only-chat CHAT NAME [--off]"); err != nil {
		return err
	}
	who, on := strings.Join(a.pos[2:], " "), a.flags["off"] == ""
	v, err := c.OnlyChat(ctx, a.pos[1], who, on)
	if err != nil {
		return err
	}
	var all any = v
	if g, err := c.Group(v.ID); err == nil {
		all = g
	}
	return show(all, func() {
		if !on {
			fmt.Fprintln(stdout, one(who)+" can do everything here again.")
			return
		}
		fmt.Fprintln(stdout, one(who)+" can only chat here now. Links they made are closed.")
		links, _ := c.Links(v.ID)
		n := 0
		for _, l := range links {
			if l.Mine && l.State == "open" && !l.OnlyChat && l.History != "seat" {
				n++
			}
		}
		if n > 0 {
			fmt.Fprintf(stdout, "You have %s here that would let someone in to do everything. See links, and revoke what you don't need.\n", count(n, "open link"))
		}
	})
}

func invitationCommand(ctx context.Context, c *client.Client, a *args, as string, stdout io.Writer, show func(any, func()) error) error {
	if as != "" {
		return client.ErrPeopleOnly
	}
	switch cmd := a.pos[0]; cmd {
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
	case v.OpenToInvitations != nil && *v.OpenToInvitations:
		fmt.Fprintln(w, "People who know your username can invite you.")
	case v.AskInvitations:
		fmt.Fprintln(w, "People can't invite you by username yet. Choose with `account invitations on` or `off`.")
	default:
		fmt.Fprintln(w, "People can't invite you by username.")
	}
}
