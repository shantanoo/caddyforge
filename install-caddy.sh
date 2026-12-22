#!/usr/bin/env bash
# Install the caddyforge build as a systemd service, following the manual
# installation steps in https://caddyserver.com/docs/running#manual-installation
#
# Usage:
#   sudo ./install-caddy.sh [path/to/caddy-binary | https://url/to/caddy]
#
# If no binary is given, the script uses dist/caddy-linux-<arch> when it
# exists, and otherwise bin/caddy. Build one first with `make build` or
# `make cross PLATFORM=linux-<arch>`.
#
# A URL (http:// or https://) is downloaded to a temporary file first, e.g.
#   sudo ./install-caddy.sh https://example.com/downloads/caddy-linux-amd64
# The download is not checked against a checksum or signature, so only use
# URLs you trust.
#
# What it does:
#   1. Installs the binary to /usr/bin/caddy.
#   2. Creates the `caddy` system group and user (no login shell).
#   3. Creates /etc/caddy/Caddyfile if it does not exist. An existing file is never overwritten.
#      Also writes /etc/caddy/Caddyfile.sample (a commented CrowdSec/AppSec example), overwritten on each run.
#   4. Writes /etc/systemd/system/caddy.service (the unit from caddyserver/dist),
#      enables it, and starts it, or restarts it if it is already running.
set -euo pipefail

BIN_DEST="/usr/bin/caddy"
CONFIG_DIR="/etc/caddy"
CONFIG_FILE="${CONFIG_DIR}/Caddyfile"
DATA_DIR="/var/lib/caddy"
UNIT_FILE="/etc/systemd/system/caddy.service"
SERVICE="caddy"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

die() {
  echo "Error: $*" >&2
  exit 1
}

log() {
  echo "==> $*"
}

if [[ "$(uname -s)" != "Linux" ]]; then
  die "this script installs a systemd service and only runs on Linux."
fi

if [[ "${EUID}" -ne 0 ]]; then
  die "run as root, e.g. sudo $0"
fi

for cmd in install systemctl getent groupadd useradd; do
  command -v "$cmd" >/dev/null 2>&1 || die "'$cmd' is required but not installed."
done

if [[ ! -d /run/systemd/system ]]; then
  die "systemd is not running on this host."
fi

# Map uname -m to the arch suffix used by the Makefile (dist/caddy-linux-<arch>).
case "$(uname -m)" in
  x86_64|amd64)   ARCH="amd64" ;;
  aarch64|arm64)  ARCH="arm64" ;;
  armv7l|armv7*)  ARCH="arm7" ;;
  riscv64)        ARCH="riscv64" ;;
  *)              ARCH="" ;;
esac

DOWNLOAD_DIR=""
cleanup() {
  if [[ -n "$DOWNLOAD_DIR" ]]; then
    rm -rf "$DOWNLOAD_DIR"
  fi
}
trap cleanup EXIT

if [[ "${1:-}" =~ ^https?:// ]]; then
  URL="$1"
  command -v curl >/dev/null 2>&1 || die "'curl' is required to download ${URL}."
  DOWNLOAD_DIR="$(mktemp -d)"
  SRC_BIN="${DOWNLOAD_DIR}/caddy"
  log "Downloading binary: ${URL}"
  curl -fsSL --retry 3 -o "$SRC_BIN" "$URL" || die "download failed: ${URL}"
  [[ -s "$SRC_BIN" ]] || die "downloaded file is empty: ${URL}"
  chmod 0755 "$SRC_BIN"
elif [[ -n "${1:-}" ]]; then
  SRC_BIN="$1"
elif [[ -n "$ARCH" && -f "${SCRIPT_DIR}/dist/caddy-linux-${ARCH}" ]]; then
  SRC_BIN="${SCRIPT_DIR}/dist/caddy-linux-${ARCH}"
else
  SRC_BIN="${SCRIPT_DIR}/bin/caddy"
fi

[[ -f "$SRC_BIN" ]] || die "binary not found: $SRC_BIN (build it first with make build, or pass a path or URL)."
[[ -x "$SRC_BIN" ]] || die "binary is not executable: $SRC_BIN"

log "Installing binary: ${SRC_BIN} -> ${BIN_DEST}"
install -m 0755 -o root -g root "$SRC_BIN" "$BIN_DEST"

if ! getent group caddy >/dev/null; then
  log "Creating group 'caddy'"
  groupadd --system caddy
else
  log "Group 'caddy' already exists"
fi

if ! id -u caddy >/dev/null 2>&1; then
  log "Creating user 'caddy'"
  useradd --system --gid caddy --home-dir "$DATA_DIR" --create-home \
    --shell /usr/sbin/nologin --comment "Caddy web server" caddy
else
  log "User 'caddy' already exists"
fi

install -d -m 0750 -o caddy -g caddy "$DATA_DIR"
install -d -m 0755 -o root -g root "$CONFIG_DIR"

if [[ ! -e "$CONFIG_FILE" ]]; then
  log "Creating placeholder config: ${CONFIG_FILE}"
  tmp_cfg="$(mktemp)"
  cat >"$tmp_cfg" <<'EOF'
# Placeholder created by install-caddy.sh. Replace it with your own config.
# See the Caddyfile in the caddyforge repo for a full example.
:80 {
	respond "Caddy is running"
}
EOF
  install -m 0644 -o root -g root "$tmp_cfg" "$CONFIG_FILE"
  rm -f "$tmp_cfg"
else
  log "Keeping existing config: ${CONFIG_FILE}"
fi

log "Writing sample config: ${CONFIG_DIR}/Caddyfile.sample"
tmp_sample="$(mktemp)"
cat >"$tmp_sample" <<'SAMPLE_EOF'
# Example: CrowdSec, AppSec, and Cloudflare trusted proxies.

{
	order crowdsec first
	order appsec after crowdsec

	crowdsec {
		api_url http://127.0.0.1:8080
		api_key _change_me_
		ticker_interval 15s
		appsec_url http://127.0.0.1:7422
		appsec_max_body_bytes 51200
		enable_caddy_error
		#disable_streaming
	}

	servers {
		trusted_proxies static private_ranges 173.245.48.0/20 103.21.244.0/22 103.22.200.0/22 103.31.4.0/22 141.101.64.0/18 108.162.192.0/18 190.93.240.0/20 188.114.96.0/20 197.234.240.0/22 198.41.128.0/17 162.158.0.0/15 104.16.0.0/13 104.24.0.0/14 172.64.0.0/13 131.0.72.0/22 2400:cb00::/32 2606:4700::/32 2803:f800::/32 2405:b500::/32 2405:8100::/32 2a06:98c0::/29 2c0f:f248::/32
		client_ip_headers Cf-Connecting-Ip X-Forwarded-For
	}
}

(protect) {
	route {
		crowdsec
		appsec
		reverse_proxy {args[0]}
	}
	handle_errors {
		@crowdsec_block expression `{http.vars.crowdsec.module} != ""`
		redir @crowdsec_block {args[1]} 302
	}
}

:80 {
	handle /.well-known/acme-challenge/* {
		reverse_proxy 127.0.0.1:8089
	}
}
SAMPLE_EOF
install -m 0644 -o root -g root "$tmp_sample" "${CONFIG_DIR}/Caddyfile.sample"
rm -f "$tmp_sample"

log "Validating config"
if ! "$BIN_DEST" validate --config "$CONFIG_FILE"; then
  die "config failed validation: ${CONFIG_FILE} (the service was not started)."
fi

log "Writing systemd unit: ${UNIT_FILE}"
tmp_unit="$(mktemp)"
cat >"$tmp_unit" <<'EOF'
[Unit]
Description=Caddy
Documentation=https://caddyserver.com/docs/
After=network.target network-online.target
Requires=network-online.target

[Service]
Type=notify
User=caddy
Group=caddy
ExecStart=/usr/bin/caddy run --environ --config /etc/caddy/Caddyfile
ExecReload=/usr/bin/caddy reload --config /etc/caddy/Caddyfile --force
TimeoutStopSec=5s
LimitNOFILE=1048576
LimitNPROC=512
PrivateTmp=true
ProtectSystem=full
AmbientCapabilities=CAP_NET_ADMIN CAP_NET_BIND_SERVICE

[Install]
WantedBy=multi-user.target
EOF
install -m 0644 -o root -g root "$tmp_unit" "$UNIT_FILE"
rm -f "$tmp_unit"

log "Reloading systemd and enabling ${SERVICE}"
systemctl daemon-reload
systemctl enable "$SERVICE"

if systemctl is-active --quiet "$SERVICE"; then
  log "Restarting ${SERVICE} to pick up the new binary"
  systemctl restart "$SERVICE"
else
  log "Starting ${SERVICE}"
  systemctl start "$SERVICE"
fi

log "Done. Check status with: systemctl status ${SERVICE}"
