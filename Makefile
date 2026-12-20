MANIFEST    ?= xcaddy-modules.json
OUTPUT      ?= bin/caddy
DIST        ?= dist
CONFIG      ?= Caddyfile

# Optional: put build temp files on a larger disk, e.g.
#   make BUILD_TMP=/scratch/tmp -j4 build-all
# xcaddy and go build honor TMPDIR and GOTMPDIR.
ifneq ($(BUILD_TMP),)
export TMPDIR := $(BUILD_TMP)
export GOTMPDIR := $(BUILD_TMP)
$(shell mkdir -p $(BUILD_TMP))
endif

# Optional: put the Go build cache somewhere else, e.g.
#   make BUILD_CACHE=/path/to/gocache build-all
ifneq ($(BUILD_CACHE),)
export GOCACHE := $(BUILD_CACHE)
$(shell mkdir -p $(BUILD_CACHE))
endif

CADDY_VERSION := $(shell jq -r .caddy $(MANIFEST))
MODULE_FLAGS  := $(shell jq -r '.modules[] | "--with \(.module)@\(.version)"' $(MANIFEST))

# Cross-compile matrix. arm7 is GOARCH=arm with GOARM=7.
# darwin has no 32-bit ARM target, so it only gets amd64 and arm64.
# Set PLATFORMS in the environment to build only a subset, e.g.
#   PLATFORMS="linux-amd64 freebsd-arm64" make -j4 build-all
ALL_PLATFORMS := linux-amd64 linux-arm64 linux-arm7 linux-riscv64 \
                 windows-amd64 windows-arm64 windows-arm7 \
                 freebsd-amd64 freebsd-arm64 freebsd-arm7 \
                 openbsd-amd64 openbsd-arm64 netbsd-amd64 \
                 darwin-amd64 darwin-arm64

# Use the PLATFORMS env var if it is set and non-empty, else the full matrix.
ifeq ($(strip $(PLATFORMS)),)
PLATFORMS     := $(ALL_PLATFORMS)
endif

.PHONY: check-tools build validate modules clean build-all cross release

check-tools:
	@command -v xcaddy >/dev/null || { echo "xcaddy not found: go install github.com/caddyserver/xcaddy/cmd/xcaddy@latest"; exit 1; }
	@command -v jq >/dev/null || { echo "jq not found"; exit 1; }

build: check-tools
	xcaddy build $(CADDY_VERSION) $(MODULE_FLAGS) --output $(OUTPUT)

validate: build
	$(OUTPUT) validate --config $(CONFIG)

modules: build
	$(OUTPUT) list-modules

# Build one platform, e.g. make cross PLATFORM=windows-arm7
cross: check-tools
	@test -n "$(PLATFORM)" || { echo "set PLATFORM, e.g. PLATFORM=linux-amd64"; exit 1; }
	@case " $(PLATFORMS) " in *" $(PLATFORM) "*) ;; *) echo "unsupported platform: $(PLATFORM)"; echo "supported: $(PLATFORMS)"; exit 1;; esac
	@os=$$(echo "$(PLATFORM)" | cut -d- -f1); arch=$$(echo "$(PLATFORM)" | cut -d- -f2); \
	goarch=$$arch; \
	if [ "$$arch" = arm7 ]; then goarch=arm; fi; \
	if ! go tool dist list | grep -qx "$$os/$$goarch"; then \
		echo "skipping $(PLATFORM): $$os/$$goarch not in go tool dist list"; exit 0; \
	fi; \
	ext=""; if [ "$$os" = windows ]; then ext=.exe; fi; \
	mkdir -p $(DIST); \
	echo "building $$os/$$arch -> $(DIST)/caddy-$(PLATFORM)$$ext"; \
	CGO_ENABLED=0 GOOS=$$os GOARCH=$$goarch GOARM=7 \
		xcaddy build $(CADDY_VERSION) $(MODULE_FLAGS) --output $(DIST)/caddy-$(PLATFORM)$$ext

# Build a single platform, e.g. make build-linux-arm7
build-%: check-tools
	$(MAKE) --no-print-directory cross PLATFORM=$*

# Build every platform in the matrix. Each platform is its own target, so
# `make -j<n> build-all` builds them in parallel.
build-all: check-tools $(addprefix build-,$(PLATFORMS))

# Release tag defaults to the Caddy version from the manifest, e.g. v2.11.9.
RELEASE_TAG ?= $(CADDY_VERSION)
# Only the binaries that were actually built (skipped platforms are absent).
# Recursive on purpose: wildcard must run after build-all, not at parse time.
RELEASE_ASSETS = $(foreach p,$(PLATFORMS),$(wildcard $(DIST)/caddy-$(p) $(DIST)/caddy-$(p).exe))

# Build all platforms, then publish them as a GitHub release using gh.
# Creates the release if it doesn't exist; otherwise replaces the assets.
release: check-tools build-all
	@command -v gh >/dev/null || { echo "gh not found: https://cli.github.com"; exit 1; }
	@test -n "$(RELEASE_ASSETS)" || { echo "no binaries in $(DIST)/"; exit 1; }
	@mkdir -p $(DIST)
	@jq -r '"Caddy \(.caddy)\n\nCustom modules:\n" + ([.modules[] | "- \(.module)@\(.version)"] | join("\n")) + "\n"' $(MANIFEST) > $(DIST)/RELEASE_NOTES.md
	@if gh release view "$(RELEASE_TAG)" >/dev/null 2>&1; then \
		echo "release $(RELEASE_TAG) exists: replacing assets and notes"; \
		gh release upload "$(RELEASE_TAG)" $(RELEASE_ASSETS) --clobber; \
		gh release edit "$(RELEASE_TAG)" --notes-file $(DIST)/RELEASE_NOTES.md; \
	else \
		echo "creating release $(RELEASE_TAG)"; \
		gh release create "$(RELEASE_TAG)" $(RELEASE_ASSETS) \
			--draft=false \
			--title "$(RELEASE_TAG)" \
			--notes-file $(DIST)/RELEASE_NOTES.md; \
	fi

clean:
	rm -rf bin $(DIST)
