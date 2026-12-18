GOMAXPROCS ?= 3
export GOMAXPROCS
BINDIR ?= $(HOME)/.local/bin

.PHONY: bridge wake next scenario build test vet test-local cross-build install install-local clean
build:
	CGO_ENABLED=0 go build -p 2 -trimpath -o bin/hilltop ./cmd/hilltop

# The meeting place core, beside the 0.7.0 command until it replaces it.
next:
	CGO_ENABLED=0 go build -p 2 -trimpath -o bin/hilltop-next ./cmd/hilltop-next

scenario: next
	HILLTOP_NEXT=$(CURDIR)/bin/hilltop-next ./scripts/meeting-scenario.sh

# Backups of a meeting place server. Both need age and leave nothing behind.
.PHONY: backup-test restore-rehearsal
backup-test: next
	HILLTOP_NEXT=$(CURDIR)/bin/hilltop-next PYTHONDONTWRITEBYTECODE=1 python3 scripts/test_server_backup.py

restore-rehearsal: next
	HILLTOP_NEXT=$(CURDIR)/bin/hilltop-next ./scripts/restore-rehearsal.sh

bridge:
	CGO_ENABLED=0 go build -p 2 -trimpath -buildvcs=false -o bin/hilltop-clara ./cmd/hilltop-clara

wake:
	CGO_ENABLED=0 go build -p 2 -trimpath -buildvcs=false -o bin/hilltop-wake ./cmd/hilltop-wake

test:
	go test -p 2 ./...

vet:
	go vet -p 2 ./...

test-local:
	./scripts/test-local.sh

cross-build:
	CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -p 2 -trimpath -o dist/hilltop-linux-amd64 ./cmd/hilltop
	CGO_ENABLED=0 GOOS=darwin GOARCH=arm64 go build -p 2 -trimpath -o dist/hilltop-darwin-arm64 ./cmd/hilltop
	CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -p 2 -trimpath -o dist/hilltop-next-linux-amd64 ./cmd/hilltop-next
	CGO_ENABLED=0 GOOS=darwin GOARCH=arm64 go build -p 2 -trimpath -o dist/hilltop-next-darwin-arm64 ./cmd/hilltop-next

install: install-local
install-local: build
	install -d "$(BINDIR)"
	install -m 755 bin/hilltop "$(BINDIR)/hilltop"

clean:
	rm -f bin/hilltop bin/hilltop-clara bin/hilltop-next dist/hilltop-linux-amd64 dist/hilltop-darwin-arm64 dist/hilltop-next-linux-amd64 dist/hilltop-next-darwin-arm64

# macOS bundle commands never install or publish. See the distribution guide.
.PHONY: mac-local mac-release mac-cask mac-test-package mac-sparkle mac-appcast mac-test-updates
mac-local:
	./scripts/mac-package.sh local

mac-release:
	./scripts/mac-package.sh release

mac-cask:
	./scripts/mac-cask.sh --archive "$(ARCHIVE)" --homepage "$(HOMEPAGE)" $(if $(URL),--url "$(URL)")

mac-test-package:
	./scripts/mac-test-package.sh

mac-sparkle:
	./scripts/mac-sparkle.sh "$(SPARKLE_OUTPUT)"

mac-appcast:
	./scripts/mac-appcast.sh --archive "$(ARCHIVE)" --tools "$(SPARKLE_TOOLS)" --output "$(FEED_OUTPUT)"

mac-test-updates:
	./scripts/mac-test-updates.sh "$(SPARKLE_TOOLS)"
