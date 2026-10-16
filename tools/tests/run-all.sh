#!/usr/bin/env bash
# Creates a fresh venv, installs the package with its extras, and runs every
# test of the groups against the INSTALLED commands.
# usage: bash tools/tests/run-all.sh   (VENV=<dir> keeps the venv; default is temporary)
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
PKG="$(cd "$HERE/.." && pwd)"
VENV="${VENV:-$(mktemp -d)/venv}"

python3 -m venv "$VENV" || exit 1
"$VENV/bin/pip" install --quiet --disable-pip-version-check "$PKG[marshal]" || exit 1
export PATH="$VENV/bin:$PATH"

rc=0
for group in "$HERE"/*/; do
  name="$(basename "$group")"
  for t in "$group"test-*.sh; do
    [ -e "$t" ] || continue
    echo "== $name/$(basename "$t")"
    bash "$t"; code=$?
    case "$code" in
      0) ;;
      2) echo "SKIPPED/REFUSED (exit 2): $name/$(basename "$t")"; rc=1 ;;
      *) rc=1 ;;
    esac
  done
done
echo "== marshal validate-examples"
marshal validate-examples || rc=1
exit "$rc"
