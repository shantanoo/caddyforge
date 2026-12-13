MANIFEST    ?= xcaddy-modules.json
OUTPUT      ?= bin/caddy
CONFIG      ?= Caddyfile

CADDY_VERSION := $(shell jq -r .caddy $(MANIFEST))
MODULE_FLAGS  := $(shell jq -r '.modules[] | "--with \(.module)@\(.version)"' $(MANIFEST))

.PHONY: check-tools build validate modules clean

check-tools:
	@command -v xcaddy >/dev/null || { echo "xcaddy not found: go install github.com/caddyserver/xcaddy/cmd/xcaddy@latest"; exit 1; }
	@command -v jq >/dev/null || { echo "jq not found"; exit 1; }

build: check-tools
	xcaddy build $(CADDY_VERSION) $(MODULE_FLAGS) --output $(OUTPUT)

validate: build
	$(OUTPUT) validate --config $(CONFIG)

modules: build
	$(OUTPUT) list-modules

clean:
	rm -rf bin
