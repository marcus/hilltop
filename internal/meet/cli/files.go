package cli

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"slices"
	"strconv"
	"strings"
	"time"

	"github.com/marcus/hilltop/internal/meet/client"
	"github.com/marcus/hilltop/internal/meet/server"
)

// moving is how long a command may take that carries files. Each piece has a
// limit of its own, so this only ends one that would never finish.
const moving = 24 * time.Hour

// outgoing is the message box, including the optional mark on each picture.
type outgoing struct {
	ID     string          `json:"id"`
	Text   string          `json:"text"`
	Files  []string        `json:"files"`
	Frames []*client.Frame `json:"frames"`
}

func what(a *args, stdin io.Reader) (out outgoing, err error) {
	const howto = "send CHAT TEXT [--file PATH] [--reply ID]"
	if err := a.need(1, howto); err != nil {
		return out, err
	}
	if a.flags["from-json"] != "" {
		if json.NewDecoder(io.LimitReader(stdin, 8<<20)).Decode(&out) != nil {
			return out, usage(`--from-json reads {"text":"…","files":["PATH"]} from standard input.`)
		}
		return out, nil
	}
	if len(a.files) == 0 {
		if err := a.need(2, howto); err != nil {
			return out, err
		}
	}
	out.Files = a.files
	out.Text, err = words(a.pos[2:], stdin)
	return out, err
}

// words is a message's text as given, or from standard input when that is -.
func words(given []string, stdin io.Reader) (string, error) {
	text := strings.Join(given, " ")
	if text != "-" {
		return text, nil
	}
	b, err := io.ReadAll(io.LimitReader(stdin, 1<<20))
	return string(b), err
}

func fetch(ctx context.Context, c *client.Client, a *args, stdout io.Writer, show func(any, func()) error) error {
	if err := a.need(2, "fetch CHAT MESSAGE [FILE] [--to DIR]"); err != nil {
		return err
	}
	c, done, err := c.Reading(ctx, a.pos[1])
	if err != nil {
		return err
	}
	defer done()
	which := strings.Join(a.pos[3:], " ")
	var tell func(client.Progress)
	if a.flags["progress"] != "" {
		enc := json.NewEncoder(stdout)
		tell = func(p client.Progress) { enc.Encode(map[string]any{"progress": p}) }
	}
	if size := a.flags["preview"]; size != "" {
		if size != "small" && size != "large" {
			return usage("--preview is small or large.")
		}
		p, err := c.Preview(ctx, a.pos[1], a.pos[2], which, size == "large", tell)
		if err != nil {
			return err
		}
		return show(p, func() { fmt.Fprintln(stdout, one(p.Path)) })
	}
	files, err := c.Fetch(ctx, a.pos[1], a.pos[2], which, a.flags["to"], tell)
	if err != nil {
		return err
	}
	return show(files, func() {
		for _, f := range files {
			fmt.Fprintln(stdout, one(f.Path))
		}
	})
}

// errNotSent ends a command that has already said why, and which message it was.
var errNotSent = errors.New("not sent")

func sent(m *client.Message, err error) error {
	if err == nil && m.Failed != "" {
		return errNotSent
	}
	return err
}

func said(w io.Writer, m *client.Message) {
	switch {
	case m.Failed != "":
		fmt.Fprintln(w, "Not sent. "+one(m.Failed))
		fmt.Fprintln(w, "Try again with `retry`, or drop it with `take-back`. The message is "+short(m.ID)+".")
	case m.Pending && len(m.Files) > 0:
		fmt.Fprintln(w, "Waiting to send. It will go when the server can be reached, after any files you sent before it.")
	case m.Pending:
		fmt.Fprintln(w, "Waiting to send. It will go when the server can be reached.")
	case slices.ContainsFunc(m.Files, func(f client.File) bool { return f.Straight }):
		fmt.Fprintln(w, "Sent. A file over 100 MB goes straight from this computer when someone opens it, while Hilltop or `listen` runs here.")
	case !m.InChat:
		fmt.Fprintln(w, "Sent in the thread.")
	case m.ReplyTo != nil:
		fmt.Fprintln(w, "Sent in the thread and to the chat.")
	default:
		fmt.Fprintln(w, "Sent.")
	}
}

// printPreview says what a link leads to, on one line.
func printPreview(w io.Writer, p *client.LinkPreview) {
	if p != nil {
		fmt.Fprintln(w, "    Preview: "+one(strings.Trim(p.Title+". "+p.Text, ". ")))
	}
}

// printFiles lists what a message carries and how to get it.
func printFiles(w io.Writer, m client.Message) {
	for i, f := range m.Files {
		kind := "File"
		if f.Picture {
			kind = "Picture"
		}
		if len(m.Files) > 1 {
			kind += fmt.Sprintf(" %d of %d", i+1, len(m.Files)) // photos from a phone share a name
		}
		line := "    " + kind + ": " + one(f.Name) + ", " + client.SizeText(f.Size)
		if frame := f.Frame; frame != nil {
			line += fmt.Sprintf(", at %d:%02d.%03d in the video (fetch %s %s %s)", frame.MS/60000, frame.MS/1000%60, frame.MS%1000, short(m.Chat), short(frame.Message), frame.File)
		}
		switch {
		case f.Path != "":
			line += ", at " + one(f.Path)
		case f.Gone:
			line += ", no longer on the server"
		case f.Straight:
			line += ", straight from a computer that has it"
		}
		fmt.Fprintln(w, line)
	}
	if words := strings.Fields(m.Fetch); len(words) == 3 {
		fmt.Fprintf(w, "    To get it: %s %s %s\n", words[0], short(words[1]), short(words[2]))
	}
}

// space reads an amount such as 20GB.
func space(s string) (int64, error) {
	num := strings.TrimSpace(strings.ToUpper(s))
	unit := int64(1)
	for _, u := range []struct {
		end  string
		size int64
	}{{"TB", 1 << 40}, {"GB", 1 << 30}, {"MB", 1 << 20}} {
		if rest, ok := strings.CutSuffix(num, u.end); ok {
			num, unit = strings.TrimSpace(rest), u.size
			break
		}
	}
	n, err := strconv.ParseFloat(num, 64)
	if err != nil || !(n >= 0 && n*float64(unit) < 1<<60) || unit == 1 && n != 0 {
		return 0, usage("--files-space takes an amount such as 20GB, or 0 to take no files.")
	}
	return int64(n * float64(unit)), nil
}

func deleteFiles(a *args, stdout io.Writer, show func(any, func()) error) error {
	if len(a.pos) < 3 {
		return usage("Usage: server delete-files CHAT --data DIR.")
	}
	n, err := server.DeleteChatFiles(a.flags["data"], a.pos[2])
	if err != nil {
		return err
	}
	return show(map[string]int64{"deleted": n}, func() {
		switch n {
		case 0:
			fmt.Fprintln(stdout, "That chat has no files on the server.")
		case 1:
			fmt.Fprintln(stdout, "Deleted 1 file. The chat carries on.")
		default:
			fmt.Fprintf(stdout, "Deleted %d files. The chat carries on.\n", n)
		}
	})
}
