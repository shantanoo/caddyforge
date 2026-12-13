MANIFEST    ?= xcaddy-modules.json
OUTPUT      ?= bin/caddy
DIST        ?= dist
CONFIG      ?= Caddyfile

CADDY_VERSION := $(shell jq -r .caddy $(MANIFEST))
MODULE_FLAGS  := $(shell jq -r '.modules[] | "--with \(.module)@\(.version)"' $(MANIFEST))

# Cross-compile matrix. arm7 is GOARCH=arm with GOARM=7.
# darwin has no 32-bit ARM target, so it only gets amd64 and arm64.
OSES          := linux windows freebsd openbsd netbsd
ARCHES        := amd64 arm64 arm7
PLATFORMS     := $(foreach os,$(OSES),$(foreach arch,$(ARCHES),$(os)-$(arch))) \
                 darwin-amd64 darwin-arm64

.PHONY: check-tools build validate modules clean build-all cross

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
	ext=""; if [ "$$os" = windows ]; then ext=.exe; fi; \
	mkdir -p $(DIST); \
	echo "building $$os/$$arch -> $(DIST)/caddy-$(PLATFORM)$$ext"; \
	CGO_ENABLED=0 GOOS=$$os GOARCH=$$goarch GOARM=7 \
		xcaddy build $(CADDY_VERSION) $(MODULE_FLAGS) --output $(DIST)/caddy-$(PLATFORM)$$ext

# Build a single platform, e.g. make build-linux-arm7
build-%: check-tools
	$(MAKE) --no-print-directory cross PLATFORM=$*

# Build every platform in the matrix that the installed Go toolchain supports.
# Platforms missing from `go tool dist list` are skipped, not failed.
build-all: check-tools
	@dist_list=$$(go tool dist list); \
	for p in $(PLATFORMS); do \
		os=$${p%%-*}; arch=$${p#*-}; goarch=$$arch; \
		if [ "$$arch" = arm7 ]; then goarch=arm; fi; \
		if echo "$$dist_list" | grep -qx "$$os/$$goarch"; then \
			$(MAKE) --no-print-directory cross PLATFORM=$$p || exit 1; \
		else \
			echo "skipping $$p: $$os/$$goarch not in go tool dist list"; \
		fi; \
	done

clean:
	rm -rf bin $(DIST)
