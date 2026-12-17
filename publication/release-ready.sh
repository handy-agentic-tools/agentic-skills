#!/usr/bin/env bash
# The release gate: a fresh venv with ./tools[all], `<group> --help` and
# `<group> doctor` for every group, then tools/tests/run-all.sh with STRICT=1.
# Exits non-zero on any failure.
#
# usage: bash publication/release-ready.sh [SKILL_MAKER_DIR]
#   SKILL_MAKER_DIR  argument or env var, passed on to run-all.sh.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export USER="${USER:-$(id -un 2>/dev/null || echo tester)}"
SKILL_MAKER_DIR="${1:-${SKILL_MAKER_DIR:-}}"
[ -n "$SKILL_MAKER_DIR" ] && export SKILL_MAKER_DIR

VENV="$(mktemp -d)/venv"
echo "== fresh venv at $VENV"
python3 -m venv "$VENV" || exit 1
"$VENV/bin/pip" install --quiet --disable-pip-version-check "$ROOT/tools[all]" || { echo "FAIL install"; exit 1; }
export PATH="$VENV/bin:$PATH"

failed=()
for g in marshal skill-maker docs-keeper guild design-maker wiki-keeper memory-archiver cli-watcher; do
  for sub in --help doctor; do
    echo "== $g $sub"
    "$g" "$sub" || failed+=("$g $sub")
  done
done

echo "== tools/tests/run-all.sh (STRICT=1)"
NO_INSTALL=1 STRICT=1 bash "$ROOT/tools/tests/run-all.sh" ${SKILL_MAKER_DIR:+"$SKILL_MAKER_DIR"} || failed+=("run-all.sh")

echo
if [ "${#failed[@]}" -gt 0 ]; then
  echo "NOT RELEASE-READY:"; for f in "${failed[@]}"; do echo "  FAIL $f"; done; exit 1
fi
echo "RELEASE-READY"
