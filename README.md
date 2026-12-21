# caddyforge

Custom [Caddy](https://caddyserver.com) build made with [xcaddy](https://github.com/caddyserver/xcaddy).
The Caddy version and the plugin modules are pinned in `xcaddy-modules.json`, and the build is driven by a `Makefile`.

## Included modules

| Module | Provides |
| --- | --- |
| `github.com/caddy-dns/cloudflare` | `dns cloudflare` for ACME DNS challenges |
| `github.com/caddy-dns/godaddy` | `dns godaddy` for ACME DNS challenges |
| `github.com/mholt/caddy-ratelimit` | `rate_limit` directive |
| `github.com/porech/caddy-maxmind-geolocation` | `maxmind_geolocation` request matcher (country, subdivision, ASN) |
| `github.com/hslatman/caddy-crowdsec-bouncer/http` | `crowdsec` directive, which blocks requests using CrowdSec decisions |
| `github.com/hslatman/caddy-crowdsec-bouncer/appsec` | `appsec` directive, the CrowdSec AppSec WAF |
| `github.com/hslatman/caddy-crowdsec-bouncer/layer4` | `crowdsec` connection matcher for layer4 (TCP/UDP) routes |
| `github.com/mholt/caddy-l4` | `layer4` app for raw TCP/UDP proxying |
| `github.com/caddyserver/transform-encoder` | `transform` log encoder for custom access-log formats |

The exact versions are in `xcaddy-modules.json`.

## Requirements

- Go (the version needed by Caddy v2.11 and the modules)
- `xcaddy`: `go install github.com/caddyserver/xcaddy/cmd/xcaddy@latest`
- `jq`, used by the Makefile to read the manifest

## Build

```sh
make build                       # bin/caddy for the local platform
make modules                     # list compiled-in modules
make cross PLATFORM=linux-amd64  # one cross-compiled binary into dist/
make -j4 build-all               # all platforms into dist/
make clean
```

Supported cross-compile platforms are linux, windows, freebsd, openbsd, and netbsd on amd64, arm64, and arm7 (`GOARCH=arm`, `GOARM=7`), darwin on amd64 and arm64, plus linux on riscv64. `build-all` skips any platform that `go tool dist list` doesn't include. With the current toolchain, that means `windows-arm7` is skipped.

To build only some platforms, set `PLATFORMS` in the environment (space-separated). If it is unset or empty, the full matrix is used:

```sh
PLATFORMS="linux-amd64 freebsd-arm64" make -j2 build-all
```

Build temp files and caches can go to another disk:

```sh
make BUILD_TMP=/path/to/tmp BUILD_CACHE=/path/to/gocache -j4 build-all
```

`BUILD_TMP` sets `TMPDIR` and `GOTMPDIR`. `BUILD_CACHE` sets `GOCACHE`. Both are optional.

## Install as a service

`install-caddy.sh` follows the [manual installation steps](https://caddyserver.com/docs/running#manual-installation) for Linux with systemd. It installs the binary, creates a `caddy` system user, writes `/etc/caddy/Caddyfile` if it is missing, and enables the service.

```sh
make cross PLATFORM=linux-amd64        # or make build on the target host
sudo ./install-caddy.sh                # uses dist/caddy-linux-<arch>, else bin/caddy
sudo ./install-caddy.sh path/to/caddy  # or pass the binary explicitly
sudo ./install-caddy.sh https://example.com/caddy-linux-amd64  # or download it
```

A URL is downloaded with `curl` to a temporary file. The script does not check a checksum or signature, so only use URLs you trust.

An existing `/etc/caddy/Caddyfile` is never overwritten. The script validates the config before it starts or restarts the service.

## Adding or updating modules

1. Edit `xcaddy-modules.json`. Use tagged versions when they exist. If a module has no tags, pin a full commit hash.
2. Commit the change. The Makefile reads the manifest on every run, so no other file needs to change.

## Runtime requirements

The modules need external services or files before the config will work:

- **Cloudflare / GoDaddy DNS:** API credentials in `CLOUDFLARE_API_TOKEN` or `GODADDY_API_TOKEN`. The GoDaddy token has the form `<key>:<secret>`.
- **GeoIP:** a MaxMind GeoLite2 database file, such as `GeoLite2-Country.mmdb`, at the path in `db_path`. Download it from MaxMind with a free account. The file isn't in the repo.
- **CrowdSec:** a running CrowdSec Local API (LAPI) with a bouncer key, and an AppSec endpoint if you use `appsec`. Set `CROWDSEC_API_URL`, `CROWDSEC_API_KEY`, and `CROWDSEC_APPSEC_URL`.
- **layer4:** the upstream services listed in the `proxy` blocks.

## Sample configuration

`Caddyfile` is a working example that uses every module in the manifest:

- a site with a GeoIP allow-list, rate limiting, CrowdSec and AppSec, and a Cloudflare DNS challenge
- a wildcard site with a GoDaddy DNS challenge
- a layer4 TCP proxy protected by CrowdSec
- an access log that uses the `transform` encoder

Replace the example domains and upstreams before using it. Then run:

```sh
make validate CONFIG=Caddyfile   # checks the config against the built binary
bin/caddy run --config Caddyfile
```

`make validate` depends on `make build`, so it builds the binary first.

## Notes

- The Caddyfile was written from the modules' documentation and has not been run against this build yet. Run `make validate` after building to check it.
- The `transform` encoder module and the `transform-encoder` version are pinned to a commit, because the module has no tagged releases.
