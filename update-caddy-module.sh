#!/usr/bin/env bash
set -euo pipefail

FILE="${1:-caddy-build.json}"
TMP_FILE="$(mktemp)"
trap 'rm -f "$TMP_FILE"' EXIT

for cmd in jq go; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "Error: '$cmd' is required but not installed." >&2
    exit 1
  fi
done

if [[ ! -f "$FILE" ]]; then
  echo "Error: JSON file '$FILE' not found." >&2
  exit 1
fi

CROWDSEC_ROOT="github.com/hslatman/caddy-crowdsec-bouncer"
crowdsec_latest="$(go list -m -f '{{.Version}}' "${CROWDSEC_ROOT}@latest" 2>/dev/null || true)"

updates_json='{}'

while IFS= read -r mod; do
  [[ -z "$mod" ]] && continue
  current_ver="$(jq -r --arg m "$mod" '.modules[] | select(.module == $m) | .version' "$FILE")"

  if [[ "$mod" == "${CROWDSEC_ROOT}/"* && -n "$crowdsec_latest" ]]; then
    resolved_ver="$crowdsec_latest"
  else
    resolved_ver="$(go list -m -f '{{.Version}}' "${mod}@latest" 2>/dev/null || true)"
  fi

  if [[ -n "$resolved_ver" ]]; then
    updates_json="$(jq --arg m "$mod" --arg v "$resolved_ver" '. + {($m): $v}' <<<"$updates_json")"
    echo "$mod -> $resolved_ver" >&2
  else
    updates_json="$(jq --arg m "$mod" --arg v "$current_ver" '. + {($m): $v}' <<<"$updates_json")"
    echo "$mod -> failed; keeping '$current_ver'" >&2
  fi
done < <(jq -r '.modules[].module' "$FILE")

# Latest stable Caddy release tag (skips beta and prerelease tags).
caddy_latest="$(curl -fsSL https://api.github.com/repos/caddyserver/caddy/tags \
  | jq -r '.[].name' | sort -Vr | grep -vE 'beta|prerelease' | head -n 1 || true)"

if [[ -n "$caddy_latest" ]]; then
  echo "caddy -> $caddy_latest" >&2
else
  echo "caddy -> failed; keeping existing version" >&2
fi

jq --argjson updates "$updates_json" --arg caddy "$caddy_latest" '
  (if $caddy != "" then .caddy = $caddy else . end)
  | .modules |= map(
    if ($updates[.module] // null) != null then
      .version = $updates[.module]
    else
      .
    end
  )
' "$FILE" > "$TMP_FILE"

mv "$TMP_FILE" "$FILE"
echo "Updated $FILE"
