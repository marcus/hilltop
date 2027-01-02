GOMAXPROCS ?= 3
export GOMAXPROCS
BINDIR ?= $(HOME)/.local/bin

.PHONY: build scenario test vet cross-build install clean release publish-site testflight
build:
	CGO_ENABLED=0 go build -p 2 -trimpath -o bin/hilltop ./cmd/hilltop

# A whole meeting with real processes and made-up people.
scenario: build
	HILLTOP_BIN=$(CURDIR)/bin/hilltop ./scripts/meeting-scenario.sh

# Backups of a server. Both need age and leave nothing behind.
.PHONY: backup-test restore-rehearsal
backup-test: build
	HILLTOP_BIN=$(CURDIR)/bin/hilltop PYTHONDONTWRITEBYTECODE=1 python3 scripts/test_server_backup.py

restore-rehearsal: build
	HILLTOP_BIN=$(CURDIR)/bin/hilltop ./scripts/restore-rehearsal.sh

test:
	go test -p 2 ./...

vet:
	go vet -p 2 ./...

cross-build:
	CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -p 2 -trimpath -o dist/hilltop-linux-amd64 ./cmd/hilltop
	CGO_ENABLED=0 GOOS=linux GOARCH=arm64 go build -p 2 -trimpath -o dist/hilltop-linux-arm64 ./cmd/hilltop
	CGO_ENABLED=0 GOOS=darwin GOARCH=arm64 go build -p 2 -trimpath -o dist/hilltop-darwin-arm64 ./cmd/hilltop

install: build
	install -d "$(BINDIR)"
	install -m 755 bin/hilltop "$(BINDIR)/hilltop"

clean:
	rm -f bin/hilltop dist/hilltop-linux-amd64 dist/hilltop-linux-arm64 dist/hilltop-darwin-arm64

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

# The shared Swift code has to build for the iPhone too. Takes seconds.
.PHONY: ios-check
ios-check:
	./scripts/ios-check.sh
	./scripts/ios-writing-check.sh

# Build, test and publish what is on main: make release, or make release V=minor.
release:
	@./scripts/release.py $(V)

# All platforms, including TestFlight. Rehearse with make release-all-dry-run.
.PHONY: release-all release-all-dry-run
release-all release-all-dry-run:
	@python3 -B scripts/release-all.py $(if $(filter release-all-dry-run,$@),--dry-run) $(V) $(if $(filter undefined,$(origin ONLY)),,--only $(ONLY))

# The same for Linux, in its own time.
.PHONY: linux-release
linux-release:
	@python3 -B scripts/linux-release.py

# And for Windows.
.PHONY: windows-release
windows-release:
	@python3 -B scripts/windows-release.py

# And for Android.
.PHONY: android-release
android-release:
	@python3 -B scripts/android-release.py

# Publish just the website with the current signed update feed.
publish-site:
	@python3 -B scripts/publish-site.py

# Put what is on main in TestFlight for iPhone.
testflight:
	@./scripts/testflight.py
