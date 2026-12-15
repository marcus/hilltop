// Command hilltop-clara links local agents to individual Hilltop conversations.
package main

import (
	"encoding/json"
	"errors"
	"flag"
	"io"
	"os"
	"path/filepath"

	"github.com/marcus/hilltop/internal/storage"
)

const help = `hilltop-clara --dir PRIVATE_DIR [--state HILLTOP_DIR] COMMAND [--json]

  prepare ID NAME  Pin an agent for a pending introduction, before either side sends
  bind ID NAME     Link a connected conversation to a local Clara agent
  list | status    Show pins, progress and last errors without syncing
  unbind ID        Remove one link and its progress
  deliver --as ID  Notify from committed local messages after an event, without syncing
  once --as ID     Sync linked chats and notify as the dedicated Comms sender

Use a separate private directory per Hilltop profile. Provision its sender.json
as the Comms context before running once. All results and errors are JSON.
`

func main() {
	result, err := run(os.Args[1:])
	if err != nil {
		result.Error = err.Error()
	}
	if json.NewEncoder(os.Stdout).Encode(result) != nil || err != nil {
		os.Exit(1)
	}
}

type report struct {
	Help      string         `json:"help,omitempty"`
	Links     map[string]pin `json:"links"`
	Delivered map[string]int `json:"delivered,omitempty"`
	Error     string         `json:"error,omitempty"`
}

func run(args []string) (report, error) {
	fs := flag.NewFlagSet("hilltop-clara", flag.ContinueOnError)
	fs.SetOutput(io.Discard)
	dir := fs.String("dir", "", "")
	home, _ := os.UserHomeDir()
	defaultProfile := ""
	if home != "" {
		defaultProfile = filepath.Join(home, ".local", "state", "hilltop")
	}
	profile := fs.String("state", defaultProfile, "")
	sender := fs.String("as", "", "")
	fs.Bool("json", true, "")
	var pos []string
	for len(args) > 0 {
		err := fs.Parse(args)
		if errors.Is(err, flag.ErrHelp) {
			return report{Help: help}, nil
		}
		if err != nil {
			return report{}, errors.New("invalid options, see --help")
		}
		args = fs.Args()
		if len(args) > 0 {
			pos = append(pos, args[0])
			args = args[1:]
		}
	}
	if len(pos) == 0 || pos[0] == "help" {
		return report{Help: help}, nil
	}
	if *dir == "" {
		return report{}, errors.New("--dir must name a dedicated private directory")
	}
	if *profile == "" {
		return report{}, errors.New("specify a nonempty Hilltop --state directory")
	}
	root, err := filepath.Abs(*dir)
	state, stateErr := filepath.Abs(*profile)
	if err != nil || stateErr != nil || root == state {
		return report{}, errors.New("choose separate adapter and Hilltop directories")
	}
	contextFile := filepath.Join(root, "sender.json")
	b := bridge{store: storage.File{Dir: root}, profile: state, call: process(contextFile), sender: *sender}
	switch {
	case len(pos) == 3 && pos[0] == "prepare" && *sender == "":
		return b.link(pos[1], pos[2], true)
	case len(pos) == 3 && pos[0] == "bind" && *sender == "":
		return b.bind(pos[1], pos[2])
	case len(pos) == 2 && pos[0] == "unbind" && *sender == "":
		return b.unbind(pos[1])
	case len(pos) == 1 && (pos[0] == "list" || pos[0] == "status") && *sender == "":
		return b.list()
	case len(pos) == 1 && (pos[0] == "once" || pos[0] == "deliver"):
		b.localOnly = pos[0] == "deliver"
		if err := storage.PrivateDir(root); err != nil {
			return report{}, err
		}
		var context struct {
			AgentID string `json:"agent_id"`
		}
		data, err := storage.ReadPrivate(contextFile)
		if err != nil || json.Unmarshal(data, &context) != nil || !agentID.MatchString(*sender) || context.AgentID != *sender {
			return report{}, errors.New("delivery needs --as with the stable agent ID from private sender.json")
		}
		return b.once()
	default:
		return report{}, errors.New("invalid command or arguments, see --help")
	}
}
