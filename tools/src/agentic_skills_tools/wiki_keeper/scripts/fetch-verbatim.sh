#!/usr/bin/env bash
set -euo pipefail

URL="${1:?usage: fetch-verbatim.sh <url> [collected-date]}"
COLLECTED="${2:-$(date +%F)}"

TMP="$(mktemp)"
trap 'rm -f "$TMP"' EXIT

STATUS="$(curl -sSL --max-time 60 -o "$TMP" -w '%{http_code}' "$URL" 2>/dev/null || echo 000)"

if [ "$STATUS" != "200" ]; then
  echo "HTTP $STATUS for $URL" >&2
  exit 3
fi

grep -q '[^[:space:]]' "$TMP" || { echo "empty body for $URL" >&2; exit 1; }

if grep -qi -m1 -E '^[[:space:]]*<(!doctype[[:space:]]+html|html[[:space:]>])' "$TMP"; then
  echo "$URL serves HTML; use defuddle-fetch.sh instead" >&2
  exit 4
fi

TITLE="$(grep -m1 '^#\{1,6\} ' "$TMP" | sed 's/^#\{1,6\}[[:space:]]*//' || true)"
if [ -z "$TITLE" ]; then
  TITLE="$(basename "${URL%%\?*}")"
  TITLE="${TITLE%.*}"
fi

printf '# %s\n\n> Source: %s\n> Collected: %s\n> Published: Unknown\n\n' \
  "$TITLE" "$URL" "$COLLECTED"
cat "$TMP"
echo
