#!/usr/bin/env bash
# Runs every group's tests (test-*.sh suites and test_*.py files) against the
# INSTALLED commands and prints a pass/fail/skip summary. Exits non-zero on any failure.
#
# usage: bash tools/tests/run-all.sh [SKILL_MAKER_DIR]
#   SKILL_MAKER_DIR  the skill-maker skill directory from the private repo, which the
#                    skill-maker content tests read. Taken from the argument, else the
#                    SKILL_MAKER_DIR env var, else
#                    /home/user/agentic-skills-private/flp-skill-maker/skills/skill-maker
#                    if it exists. Without it those tests report as skipped.
#   NO_INSTALL=1     use the commands already on PATH instead of a fresh venv.
#   VENV=<dir>       keep the venv there (default: temporary).
#   EXTRAS=<list>    extras to install (default: all).
#   STRICT=1         count skips as failures.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
PKG="$(cd "$HERE/.." && pwd)"
export USER="${USER:-$(id -un 2>/dev/null || echo tester)}"

DEFAULT_SM=/home/user/agentic-skills-private/flp-skill-maker/skills/skill-maker
SKILL_MAKER_DIR="${1:-${SKILL_MAKER_DIR:-}}"
[ -z "$SKILL_MAKER_DIR" ] && [ -d "$DEFAULT_SM" ] && SKILL_MAKER_DIR="$DEFAULT_SM"
if [ -n "$SKILL_MAKER_DIR" ]; then
  [ -d "$SKILL_MAKER_DIR" ] || { echo "SKILL_MAKER_DIR is not a directory: $SKILL_MAKER_DIR"; exit 1; }
  export SKILL_MAKER_DIR
  echo "SKILL_MAKER_DIR=$SKILL_MAKER_DIR"
else
  echo "SKILL_MAKER_DIR unset: the skill-maker content tests will skip"
fi

if [ "${NO_INSTALL:-}" != 1 ]; then
  VENV="${VENV:-$(mktemp -d)/venv}"
  python3 -m venv "$VENV" || exit 1
  "$VENV/bin/pip" install --quiet --disable-pip-version-check "$PKG[${EXTRAS:-all}]" || exit 1
  export PATH="$VENV/bin:$PATH"
fi
PY="$(command -v python3)"

pass=0 fail=0 skip=0 failed=() skipped=()
record() { # name exit-code log
  local inner
  inner="$(grep -c '^ *SKIPPED' "$3" || true)"
  case "$2" in
    0) pass=$((pass+1))
       if [ "$inner" -gt 0 ]; then skipped+=("$1 (passed, $inner case(s) skipped inside)"); fi ;;
    2) skip=$((skip+1)); skipped+=("$1 (exit 2: not run)") ;;
    *) fail=$((fail+1)); failed+=("$1 (exit $2)") ;;
  esac
}

for group in "$HERE"/*/; do
  name="$(basename "$group")"
  for t in "$group"test-*.sh "$group"test_*.py; do
    [ -e "$t" ] || continue
    id="$name/$(basename "$t")"; log="$(mktemp)"
    echo "== $id"
    case "$t" in
      *.sh) bash "$t" 2>&1 | tee "$log"; code=${PIPESTATUS[0]} ;;
      *.py) "$PY" "$t" 2>&1 | tee "$log"; code=${PIPESTATUS[0]} ;;
    esac
    record "$id" "$code" "$log"; rm -f "$log"
  done
done

if [ -d "$HERE/marshal" ]; then
  log="$(mktemp)"; echo "== marshal validate-examples"
  marshal validate-examples 2>&1 | tee "$log"; record "marshal/validate-examples" "${PIPESTATUS[0]}" "$log"; rm -f "$log"
fi

echo
echo "SUMMARY: $pass passed, $fail failed, $skip skipped"
for l in "${failed[@]+"${failed[@]}"}"; do echo "  FAIL $l"; done
for l in "${skipped[@]+"${skipped[@]}"}"; do echo "  SKIP $l"; done
[ "$fail" -eq 0 ] || exit 1
[ "${STRICT:-}" = 1 ] && [ "$skip" -gt 0 ] && exit 1
exit 0
