package cli

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"time"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/meet/client"
	"github.com/marcus/hilltop/internal/meet/proto"
	"github.com/marcus/hilltop/internal/meet/server"
)

func pushCommand(ctx context.Context, c *client.Client, a *args, stdout io.Writer, show func(any, func()) error) error {
	if err := a.need(1, "push register|unregister|sync|wake|read-marks"); err != nil {
		return err
	}
	state := func(v *client.PushView, err error) error {
		if err != nil {
			return err
		}
		return show(v, func() {
			if !v.Registered {
				fmt.Fprintln(stdout, "This device gets no push notifications.")
			} else {
				fmt.Fprintf(stdout, "Chats with push notifications: %d.\n", v.Chats)
			}
			if v.Off > 0 {
				fmt.Fprintf(stdout, "You chose nothing in %d more.\n", v.Off)
			}
			if v.Unavailable > 0 {
				fmt.Fprintf(stdout, "%d are on a server that cannot send them.\n", v.Unavailable)
			}
			if v.Waiting > 0 {
				fmt.Fprintf(stdout, "%d wait for their server to be told.\n", v.Waiting)
			}
		})
	}
	switch a.pos[1] {
	case "register":
		if a.flags["token"] == "" || a.flags["env"] == "" {
			return usage("Usage: push register --token TOKEN --env production|sandbox|android.")
		}
		return state(c.RegisterPush(ctx, a.flags["token"], a.flags["env"]))
	case "unregister":
		return state(c.UnregisterPush(ctx))
	case "sync":
		return state(c.SyncPush(ctx))
	case "wake":
		if a.flags["tag"] == "" {
			return usage("Usage: push wake --tag HEX [--background].")
		}
		wake := c.PushWake
		if a.flags["background"] != "" {
			wake = c.PushBackground
		}
		v, err := wake(ctx, a.flags["tag"])
		if err != nil {
			return err
		}
		return show(v, func() {
			switch {
			case v.DeviceRemoved:
				fmt.Fprintln(stdout, "This device was removed from the account.")
			case !v.Found:
				fmt.Fprintln(stdout, "No chat here has that tag.")
			case len(v.Invitations) > 0:
				for _, i := range v.Invitations {
					fmt.Fprintln(stdout, invited(i))
				}
			case v.Wake != nil:
				fmt.Fprintf(stdout, "%s: %d new.\n", one(v.Title), len(v.Wake.Messages))
			case v.ShouldNotify:
				fmt.Fprintln(stdout, "New message. The server could not be reached.")
			default:
				fmt.Fprintln(stdout, "Nothing to notify you of.")
			}
		})
	case "read-marks":
		read := c.SyncReadMarks
		if a.flags["publish"] != "" {
			read = c.PublishReadMark
		}
		v, err := read(ctx)
		if err != nil {
			return err
		}
		return show(v, func() {
			switch {
			case v.Published:
				fmt.Fprintln(stdout, "Told your other devices what you have read.")
			case a.flags["publish"] != "":
				fmt.Fprintln(stdout, "Nothing new to tell your other devices.")
			default:
				fmt.Fprintf(stdout, "Chats your other devices mentioned: %d. Unread messages: %d.\n", len(v.ChatsRead), v.UnreadTotal)
			}
		})
	}
	return usage("There is no push command called " + a.pos[1] + ".")
}

// pushTest sends one push by hand, so an operator can see what Apple or Google says.
func pushTest(ctx context.Context, a *args, stdout io.Writer) error {
	env, ok2 := proto.PushEnvironment(a.flags["env"])
	token, ok := proto.PushToken(a.flags["token"], env)
	if !ok || !ok2 {
		return usage("Usage: server push-test --token TOKEN --env production|sandbox|android [--data DIR] [--tag HEX] [--background].")
	}
	tag := a.flags["tag"]
	if tag == "" && a.flags["background"] == "" {
		tag = cryptokit.ID()
	} else if tag != "" && !proto.ValidPushTag(tag) {
		return usage("--tag takes 32 lowercase hex digits.")
	}
	push := server.Push{Token: token, Environment: env, Tag: tag, Background: a.flags["background"] != ""}
	started := time.Now().UnixMilli()
	var delivery server.Delivery
	if env == proto.PushAndroid {
		fcm, err := server.FCMFromEnv()
		if err != nil {
			return &client.Error{Code: "push_config", Message: err.Error()}
		}
		if fcm == nil {
			return &client.Error{Code: "push_config", Message: "Android push is not set up. Set " + server.EnvFCMKey + "."}
		}
		delivery = fcm.Send(ctx, push)
	} else {
		apns, err := server.APNsFromEnv()
		if err != nil {
			return &client.Error{Code: "push_config", Message: err.Error()}
		}
		if apns == nil {
			return &client.Error{Code: "push_config", Message: "Push is not set up. Set " + server.EnvAPNsProductionKey + " or " + server.EnvAPNsSandboxKey + ", and " + server.EnvAppleTeamID + "."}
		}
		delivery = apns.Send(ctx, push)
	}
	out := struct {
		server.Delivery
		Environment string `json:"environment"`
		Forgotten   bool   `json:"forgotten,omitempty"`
	}{Delivery: delivery, Environment: env}
	if dir := a.flags["data"]; dir != "" && out.Outcome == server.PushDead {
		db, err := server.Open(dir)
		if err != nil {
			return err
		}
		defer db.Close()
		if err := db.ForgetPushToken(token, env, started); err != nil {
			return err
		}
		out.Forgotten = true
	}
	json.NewEncoder(stdout).Encode(out)
	if out.Outcome != server.PushSent {
		return errNotSent
	}
	return nil
}
