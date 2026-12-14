#!/bin/sh
# Runs the actual single binary as independent clients and a restarted relay.
# All keys and queues are in Go test temporary directories and removed on exit.
set -eu
cd "$(dirname "$0")/.."
export GOMAXPROCS=3
CGO_ENABLED=0 go test -p 2 ./internal/cli -run '^TestCLIJourney$' -count=1 -v
