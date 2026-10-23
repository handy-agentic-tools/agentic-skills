#!/usr/bin/env bash
set -euo pipefail

URL="${1:?usage: defuddle-fetch.sh <url> [collected-date]}"
COLLECTED="${2:-$(date +%F)}"

BIN="${DEFUDDLE_BIN:-$(command -v defuddle || true)}"
if [ -z "$BIN" ] && command -v npm >/dev/null 2>&1; then
  NPM_PREFIX="$(npm prefix -g 2>/dev/null || true)"
  if [ -n "$NPM_PREFIX" ] && [ -x "$NPM_PREFIX/bin/defuddle" ]; then
    BIN="$NPM_PREFIX/bin/defuddle"
  fi
fi
[ -n "$BIN" ] && [ -x "$BIN" ] || {
  echo "defuddle not found. Install it with:" >&2
  echo "    npm i -g defuddle-cli" >&2
  echo "or point DEFUDDLE_BIN at an existing binary." >&2
  exit 2
}

TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
"$BIN" parse "$URL" -j   -o "$TMP/meta.json" >/dev/null 2>&1 || true
"$BIN" parse "$URL" --md -o "$TMP/body.md"   >/dev/null 2>&1 || true
[ -f "$TMP/meta.json" ] || : > "$TMP/meta.json"
[ -f "$TMP/body.md" ]   || : > "$TMP/body.md"

if ! grep -q '[^[:space:]]' "$TMP/body.md"; then
  STATUS="$(curl -sSL --max-time 30 -o /dev/null -w '%{http_code}' "$URL" 2>/dev/null || echo 000)"
  if [ "$STATUS" != "200" ]; then
    echo "HTTP $STATUS for $URL" >&2
    exit 3
  fi
  echo "empty extraction for $URL" >&2
  exit 1
fi

HEADER="$(node -e '
  const url = process.argv[1], collected = process.argv[2];
  const fs = require("fs");
  const read = p => { try { return fs.readFileSync(p, "utf8"); } catch (e) { return ""; } };
  let j = {}; try { j = JSON.parse(read(process.argv[3])); } catch (e) {}
  const h1 = (read(process.argv[4]).match(/^#\s+(.+)$/m) || [])[1] || "";
  const title = (j.title || h1 || "Untitled").replace(/\s+/g, " ").trim();
  const pub   = (j.published || "").trim() || "Unknown";
  process.stdout.write(
    "# " + title +
    "\n\n> Source: " + url +
    "\n> Collected: " + collected +
    "\n> Published: " + pub + "\n");
' "$URL" "$COLLECTED" "$TMP/meta.json" "$TMP/body.md")"

printf '%s\n\n' "$HEADER"
cat "$TMP/body.md"
