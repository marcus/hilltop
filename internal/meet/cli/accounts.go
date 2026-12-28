package cli

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"strings"
	"time"

	"github.com/marcus/hilltop/internal/meet/client"
)

func readPasswordStdin(stdin io.Reader) (string, error) {
	b, err := io.ReadAll(io.LimitReader(stdin, 4096))
	if err != nil {
		return "", err
	}
	return strings.TrimRight(string(b), "\r\n"), nil
}

func readJSONStdin(stdin io.Reader, dst any, what string) error {
	if err := json.NewDecoder(io.LimitReader(stdin, 64<<10)).Decode(dst); err != nil {
		return usage("--from-json reads " + what + " from standard input.")
	}
	return nil
}

func accountCommand(ctx context.Context, c *client.Client, a *args, as string, stdin io.Reader, stdout io.Writer, show func(any, func()) error) error {
	if len(a.pos) == 1 || a.pos[1] == "status" {
		v := c.Account()
		return show(v, func() {
			if !v.SignedIn {
				fmt.Fprintln(stdout, "Not signed in to an account.")
				return
			}
			line := fmt.Sprintf("Signed in as %s on %s", one(v.Username), one(v.HomeServer))
			if v.DeviceName != "" {
				line += " (" + one(v.DeviceName) + ")"
			}
			fmt.Fprintln(stdout, line+".")
			invitationsLine(stdout, v)
			if v.PendingRotations > 0 {
				fmt.Fprintf(stdout, "%d third-party chat(s) waiting to rotate credentials.\n", v.PendingRotations)
			}
		})
	}
	if a.pos[1] == "delete" {
		var in struct {
			Password string `json:"password"`
		}
		if a.flags["from-json"] != "" {
			if err := readJSONStdin(stdin, &in, `{"password":"…"}`); err != nil {
				return err
			}
		} else {
			pw, err := readPasswordStdin(stdin)
			if err != nil {
				return err
			}
			in.Password = pw
		}
		if in.Password == "" {
			return usage("Provide your password on standard input (with --from-json or --password-stdin).")
		}
		if err := c.DeleteAccount(ctx, in.Password); err != nil {
			return err
		}
		return show(map[string]bool{"deleted": true}, func() {
			fmt.Fprintln(stdout, "Account deleted. Local chats and account data were removed from this device.")
		})
	}
	if a.pos[1] != "create" {
		return usage("Usage: account [status | create [--username NAME] [--device NAME] [--kind KIND] [--server URL] --from-json | delete [--from-json | --password-stdin] | invitations on|off].")
	}
	var in struct {
		Username   string `json:"username"`
		Password   string `json:"password"`
		Server     string `json:"server"`
		DeviceName string `json:"device_name"`
		DeviceKind string `json:"device_kind"`
	}
	if a.flags["from-json"] != "" {
		if err := readJSONStdin(stdin, &in, `{"username":"…","password":"…","server":"…","device_name":"…","device_kind":"…"}`); err != nil {
			return err
		}
	} else {
		pw, err := readPasswordStdin(stdin)
		if err != nil {
			return err
		}
		in.Password = pw
	}
	if u := a.flags["username"]; u != "" {
		in.Username = u
	}
	if s := a.flags["server"]; s != "" {
		in.Server = s
	}
	if d := a.flags["device"]; d != "" {
		in.DeviceName = d
	}
	if k := a.flags["kind"]; k != "" {
		in.DeviceKind = k
	}
	if in.Username == "" {
		return usage("Provide a username with --username or in --from-json.")
	}
	if in.Password == "" {
		return usage("Provide a password on standard input (with --from-json or piped line).")
	}
	v, err := c.CreateAccount(ctx, client.CreateAccountOptions{
		Username:   in.Username,
		Password:   in.Password,
		Server:     in.Server,
		DeviceName: in.DeviceName,
		DeviceKind: in.DeviceKind,
		ForAgent:   as != "",
	})
	if err != nil {
		return err
	}
	return show(v, func() {
		fmt.Fprintf(stdout, "Created account %s on %s.\n", one(v.Username), one(v.HomeServer))
		if v.OpenToInvitations != nil && *v.OpenToInvitations {
			fmt.Fprintln(stdout, "People who know that username can invite you. Turn that off with `account invitations off`.")
		}
	})
}

func signInCommand(ctx context.Context, c *client.Client, a *args, stdin io.Reader, stdout io.Writer, show func(any, func()) error) error {
	var in struct {
		Username   string `json:"username"`
		Password   string `json:"password"`
		Server     string `json:"server"`
		DeviceName string `json:"device_name"`
		DeviceKind string `json:"device_kind"`
	}
	if a.flags["from-json"] != "" {
		if err := readJSONStdin(stdin, &in, `{"username":"…","password":"…","server":"…","device_name":"…","device_kind":"…"}`); err != nil {
			return err
		}
	} else {
		pw, err := readPasswordStdin(stdin)
		if err != nil {
			return err
		}
		in.Password = pw
	}
	if u := a.flags["username"]; u != "" {
		in.Username = u
	}
	if s := a.flags["server"]; s != "" {
		in.Server = s
	}
	if d := a.flags["device"]; d != "" {
		in.DeviceName = d
	}
	if k := a.flags["kind"]; k != "" {
		in.DeviceKind = k
	}
	if in.Username == "" {
		return usage("Provide a username with --username or in --from-json.")
	}
	if in.Password == "" {
		return usage("Provide a password on standard input (with --from-json or piped line).")
	}
	res, err := c.SignIn(ctx, client.SignInOptions{
		Username:   in.Username,
		Password:   in.Password,
		Server:     in.Server,
		DeviceName: in.DeviceName,
		DeviceKind: in.DeviceKind,
	})
	if err != nil {
		return err
	}
	return show(res, func() {
		fmt.Fprintf(stdout, "Signed in as %s on %s.\n", one(res.Account.Username), one(res.Account.HomeServer))
		if res.AddedChats > 0 || res.ClaimedChats > 0 || res.MergedChats > 0 {
			fmt.Fprintf(stdout, "Added %d, claimed %d, merged %d chat(s).\n", res.AddedChats, res.ClaimedChats, res.MergedChats)
		}
	})
}

func signOutCommand(ctx context.Context, c *client.Client, stdout io.Writer, show func(any, func()) error) error {
	res, err := c.SignOut(ctx)
	if err != nil {
		return err
	}
	return show(res, func() {
		if res.PendingRevocation {
			fmt.Fprintln(stdout, "Signed out. Local chats were deleted; this device will be revoked when the server is reachable.")
		} else {
			fmt.Fprintln(stdout, "Signed out. Local chats were deleted from this device.")
		}
	})
}

func devicesCommand(ctx context.Context, c *client.Client, stdout io.Writer, show func(any, func()) error) error {
	res, err := c.Devices(ctx)
	if err != nil {
		return err
	}
	return show(res, func() {
		if len(res.Devices) == 0 {
			fmt.Fprintln(stdout, "No devices.")
			return
		}
		for _, d := range res.Devices {
			label := one(d.Name)
			if label == "" {
				label = one(d.Kind)
			}
			if label == "" {
				label = "Device"
			}
			line := label
			if d.Current {
				line += " (this device)"
			}
			if d.Kind != "" && one(d.Name) != "" {
				line += " [" + one(d.Kind) + "]"
			}
			fmt.Fprintln(stdout, line+"  "+d.ID)
		}
	})
}

func readPairingTarget(a *args, posIdx int, stdin io.Reader) (string, error) {
	if len(a.pos) <= posIdx {
		return "", usage("Provide a pairing ID or URI (or - to read from standard input).")
	}
	val := a.pos[posIdx]
	if val == "-" {
		b, err := io.ReadAll(io.LimitReader(stdin, 4096))
		return strings.TrimSpace(string(b)), err
	}
	return val, nil
}

func pairCommand(ctx context.Context, c *client.Client, a *args, stdin io.Reader, stdout io.Writer, show func(any, func()) error) error {
	if err := a.need(1, "pair start | status ID | approve ID [--device NAME] | join [URI|-] [--device NAME] [--kind KIND]"); err != nil {
		return err
	}
	switch a.pos[1] {
	case "start":
		s, err := c.StartPairing(ctx)
		if err != nil {
			return err
		}
		return show(s, func() {
			fmt.Fprintf(stdout, "%s\n  Expires at %s. ID: %s\n", s.URL, time.UnixMilli(s.ExpiresAt).Format(time.RFC3339), s.ID)
		})
	case "status":
		target, err := readPairingTarget(a, 2, stdin)
		if err != nil {
			return err
		}
		st, err := c.PairingStatus(ctx, target)
		if err != nil {
			return err
		}
		return show(st, func() {
			line := one(st.State)
			if st.DeviceName != "" {
				line += " (" + one(st.DeviceName) + ")"
			} else if st.DeviceKind != "" {
				line += " (" + one(st.DeviceKind) + ")"
			}
			fmt.Fprintln(stdout, line+"  "+st.ID)
		})
	case "approve":
		var target string
		device := a.flags["device"]
		if a.flags["from-json"] != "" {
			var in struct {
				ID     string `json:"id"`
				URL    string `json:"url"`
				Device string `json:"device_name"`
			}
			if err := readJSONStdin(stdin, &in, `{"id":"…","url":"…","device_name":"…"}`); err != nil {
				return err
			}
			target = in.URL
			if target == "" {
				target = in.ID
			}
			if device == "" {
				device = in.Device
			}
		} else {
			var err error
			target, err = readPairingTarget(a, 2, stdin)
			if err != nil {
				return err
			}
		}
		if target == "" {
			return usage("Provide a pairing ID or URI.")
		}
		res, err := c.ApprovePairing(ctx, target, device)
		if err != nil {
			return err
		}
		return show(res, func() {
			fmt.Fprintf(stdout, "Approved device %s.\n", res.DeviceID)
		})
	case "join":
		var in struct {
			URL        string `json:"url"`
			DeviceName string `json:"device_name"`
			DeviceKind string `json:"device_kind"`
		}
		if a.flags["from-json"] != "" {
			if err := readJSONStdin(stdin, &in, `{"url":"…","device_name":"…","device_kind":"…"}`); err != nil {
				return err
			}
		} else {
			var err error
			in.URL, err = readPairingTarget(a, 2, stdin)
			if err != nil {
				return err
			}
		}
		if d := a.flags["device"]; d != "" {
			in.DeviceName = d
		}
		if k := a.flags["kind"]; k != "" {
			in.DeviceKind = k
		}
		if in.URL == "" {
			return usage("Provide a pairing URI (via - or --from-json).")
		}
		pctx := ctx
		if raw := a.flags["timeout"]; raw != "" {
			d, err := time.ParseDuration(raw)
			if err != nil || d <= 0 {
				return usage("--timeout takes a length of time such as 30s or 2m.")
			}
			var cancel context.CancelFunc
			pctx, cancel = context.WithTimeout(ctx, d)
			defer cancel()
		}
		res, err := c.PairWithURI(pctx, in.URL, client.PairOptions{
			DeviceName: in.DeviceName,
			DeviceKind: in.DeviceKind,
		})
		if err != nil {
			return err
		}
		return show(res, func() {
			fmt.Fprintf(stdout, "Paired with %s on %s.\n", one(res.Account.Username), one(res.Account.HomeServer))
			if res.AddedChats > 0 || res.ClaimedChats > 0 || res.MergedChats > 0 {
				fmt.Fprintf(stdout, "Added %d, claimed %d, merged %d chat(s).\n", res.AddedChats, res.ClaimedChats, res.MergedChats)
			}
		})
	}
	return usage("There is no pair subcommand called " + a.pos[1] + ".")
}

func removeDeviceCommand(ctx context.Context, c *client.Client, a *args, stdin io.Reader, stdout io.Writer, show func(any, func()) error) error {
	var in struct {
		DeviceID    string `json:"device_id"`
		Password    string `json:"password"`
		NewPassword string `json:"new_password"`
	}
	if a.flags["from-json"] != "" {
		if err := readJSONStdin(stdin, &in, `{"device_id":"…","password":"…","new_password":"…"}`); err != nil {
			return err
		}
	} else {
		if err := a.need(1, "remove-device DEVICE_ID [--from-json]"); err != nil {
			return err
		}
		pw, err := readPasswordStdin(stdin)
		if err != nil {
			return err
		}
		in.Password = pw
	}
	if len(a.pos) > 1 {
		in.DeviceID = a.pos[1]
	}
	if in.DeviceID == "" {
		return usage("Provide a device ID to remove.")
	}
	if in.Password == "" {
		return usage("Provide your password on standard input (with --from-json or piped line).")
	}
	res, err := c.RemoveDevice(ctx, client.RemoveDeviceOptions{
		DeviceID:    in.DeviceID,
		Password:    in.Password,
		NewPassword: in.NewPassword,
	})
	if err != nil {
		return err
	}
	return show(res, func() {
		line := "Removed device " + short(res.Removed) + "."
		if res.PasswordChanged {
			line += " Password changed."
		}
		if res.PendingRotations > 0 {
			line += fmt.Sprintf(" %d third-party chat(s) waiting to rotate credentials.", res.PendingRotations)
		}
		fmt.Fprintln(stdout, line)
	})
}

func passwordCommand(ctx context.Context, c *client.Client, a *args, stdin io.Reader, stdout io.Writer, show func(any, func()) error) error {
	var in struct {
		Password    string `json:"password"`
		NewPassword string `json:"new_password"`
	}
	if a.flags["from-json"] == "" {
		return usage(`Usage: password --from-json (reading {"password":"…","new_password":"…"} from stdin).`)
	}
	if err := readJSONStdin(stdin, &in, `{"password":"…","new_password":"…"}`); err != nil {
		return err
	}
	if in.Password == "" || in.NewPassword == "" {
		return usage("Provide both password and new_password in --from-json.")
	}
	if err := c.ChangePassword(ctx, in.Password, in.NewPassword, nil); err != nil {
		return err
	}
	return show(map[string]bool{"changed": true}, func() {
		fmt.Fprintln(stdout, "Password changed.")
	})
}

func emailCommand(ctx context.Context, c *client.Client, a *args, stdin io.Reader, stdout io.Writer, show func(any, func()) error) error {
	if len(a.pos) == 1 || a.pos[1] == "status" {
		v, err := c.EmailStatus(ctx)
		if err != nil {
			return err
		}
		return show(v, func() {
			switch {
			case v.Email != "":
				fmt.Fprintf(stdout, "Recovery email: %s.\n", one(v.Email))
			case !v.Enabled:
				fmt.Fprintln(stdout, "No recovery email set. This server does not have email recovery enabled.")
			default:
				fmt.Fprintln(stdout, "No recovery email set.")
			}
		})
	}
	switch a.pos[1] {
	case "add":
		if err := a.need(2, "email add EMAIL"); err != nil {
			return err
		}
		if err := c.StartAddEmail(ctx, a.pos[2]); err != nil {
			return err
		}
		return show(map[string]bool{"sent": true}, func() {
			fmt.Fprintln(stdout, "Sent a 6-digit verification code. Confirm it with `email confirm EMAIL`.")
		})
	case "confirm":
		var in struct {
			Email string `json:"email"`
			Code  string `json:"code"`
		}
		if a.flags["from-json"] != "" {
			if err := readJSONStdin(stdin, &in, `{"email":"…","code":"…"}`); err != nil {
				return err
			}
		} else {
			code, err := readPasswordStdin(stdin)
			if err != nil {
				return err
			}
			in.Code = code
		}
		if len(a.pos) > 2 {
			in.Email = a.pos[2]
		}
		if in.Email == "" {
			return usage("Provide an email address as an argument or in --from-json.")
		}
		if strings.TrimSpace(in.Code) == "" {
			return usage("Provide the 6-digit code on standard input (with --from-json or piped line).")
		}
		v, err := c.ConfirmAddEmail(ctx, in.Email, in.Code)
		if err != nil {
			return err
		}
		return show(v, func() {
			fmt.Fprintf(stdout, "Recovery email verified: %s.\n", one(v.Email))
		})
	case "remove":
		if err := c.RemoveEmail(ctx); err != nil {
			return err
		}
		return show(map[string]bool{"removed": true}, func() {
			fmt.Fprintln(stdout, "Recovery email removed.")
		})
	}
	return usage("There is no email subcommand called " + a.pos[1] + ".")
}

func resetPasswordCommand(ctx context.Context, c *client.Client, a *args, stdin io.Reader, stdout io.Writer, show func(any, func()) error) error {
	if err := a.need(1, "reset-password start --server URL IDENTIFIER | reset-password finish --server URL IDENTIFIER --from-json"); err != nil {
		return err
	}
	switch a.pos[1] {
	case "start":
		if err := a.need(2, "reset-password start --server URL IDENTIFIER"); err != nil {
			return err
		}
		if err := c.StartPasswordReset(ctx, a.flags["server"], a.pos[2]); err != nil {
			return err
		}
		return show(map[string]bool{"requested": true}, func() {
			fmt.Fprintln(stdout, "If that account has a recovery email, a 6-digit code is on its way.")
		})
	case "finish":
		var in struct {
			Server      string `json:"server"`
			Identifier  string `json:"identifier"`
			Code        string `json:"code"`
			NewPassword string `json:"new_password"`
			DeviceName  string `json:"device_name"`
			DeviceKind  string `json:"device_kind"`
		}
		if a.flags["from-json"] != "" {
			if err := readJSONStdin(stdin, &in, `{"code":"…","new_password":"…","server":"…","identifier":"…","device_name":"…","device_kind":"…"}`); err != nil {
				return err
			}
		} else {
			b, err := io.ReadAll(io.LimitReader(stdin, 4096))
			if err != nil {
				return err
			}
			lines := strings.SplitN(strings.TrimRight(string(b), "\r\n"), "\n", 2)
			if len(lines) < 2 {
				return usage("Provide the 6-digit code on line 1 and the new password on line 2, or use --from-json.")
			}
			in.Code = strings.TrimRight(lines[0], "\r")
			in.NewPassword = strings.TrimRight(lines[1], "\r\n")
		}
		if len(a.pos) > 2 {
			in.Identifier = a.pos[2]
		}
		if s := a.flags["server"]; s != "" {
			in.Server = s
		}
		if d := a.flags["device"]; d != "" {
			in.DeviceName = d
		}
		if k := a.flags["kind"]; k != "" {
			in.DeviceKind = k
		}
		if in.Identifier == "" {
			return usage("Provide your username or email as an argument or in --from-json.")
		}
		if strings.TrimSpace(in.Code) == "" || in.NewPassword == "" {
			return usage("Provide both the 6-digit code and new password on standard input.")
		}
		res, err := c.CompletePasswordReset(ctx, client.ResetPasswordOptions{
			Server:      in.Server,
			Identifier:  in.Identifier,
			Code:        in.Code,
			NewPassword: in.NewPassword,
			DeviceName:  in.DeviceName,
			DeviceKind:  in.DeviceKind,
		})
		if err != nil {
			return err
		}
		return show(res, func() {
			fmt.Fprintf(stdout, "Password reset. Signed in as %s on %s.\n", one(res.Account.Username), one(res.Account.HomeServer))
			if res.AddedChats > 0 || res.ClaimedChats > 0 || res.MergedChats > 0 {
				fmt.Fprintf(stdout, "Added %d, claimed %d, merged %d chat(s).\n", res.AddedChats, res.ClaimedChats, res.MergedChats)
			}
		})
	}
	return usage("There is no reset-password subcommand called " + a.pos[1] + ".")
}
