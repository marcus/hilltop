// hilltop is the command and the server, in one program.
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
