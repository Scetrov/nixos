#!/usr/bin/env bash
# Invoked by a root-owned systemd unit. Do not print or log the generated key.
set -euo pipefail
umask 077
: "${HEADPLANE_KEY_PATH:?}" "${HEADSCALE_BIN:?}" "${JQ_BIN:?}" "${SYSTEMCTL_BIN:?}"
key=$HEADPLANE_KEY_PATH
install -d -m 0700 -o "$(id -u)" -g "$(id -g)" "$(dirname "$key")"
if test -s "$key" && test -n "$(find "$key" -mtime -60 -print)"; then
    exit 0
fi
tmp=$(mktemp "$(dirname "$key")/.api-key.XXXXXXXX")
trap 'rm -f "$tmp"' EXIT
# Headscale is Type=simple; its socket may not yet accept requests.
created=false
for attempt in $(seq 1 30); do
    if "$HEADSCALE_BIN" apikeys create --expiration 2160h -o json \
        | "$JQ_BIN" -er 'if type == "string" and length > 0 then . else error("missing API key") end' > "$tmp"; then
        created=true
        break
    fi
    sleep 2
done
"$created" || { echo "Failed to create Headplane API credential" >&2; exit 1; }
chmod 0400 "$tmp"
mv -f "$tmp" "$key"
if "$SYSTEMCTL_BIN" is-active --quiet headplane.service; then
    "$SYSTEMCTL_BIN" try-restart --no-block headplane.service
fi
