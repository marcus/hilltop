// hilltop-next is the meeting place core, reachable beside the 0.7.0 hilltop
// command until it replaces it.
package main

import (
	"context"
	"os"
	"path/filepath"

	"github.com/marcus/hilltop/internal/meet/cli"
)

func main() {
	os.Exit(cli.Run(context.Background(), filepath.Base(os.Args[0]), os.Args[1:], os.Stdin, os.Stdout, os.Stderr))
}
