#!/usr/bin/env bash
# The index, for a repository whose units live on disk rather than in a tracker.
# It prints the same JSON an issue tracker's own listing prints, so the ranking
# and the collision check read one shape whatever produced it.
#
# A unit's state is read rather than written down: a plan the rules pass is
# `planned`, a plan with a `<stem>.blocked` file beside it is held, and a unit
# that is finished has had its plan deleted, so nothing here can name it.
set -uo pipefail
me=scan-plans.sh
. "$MARSHAL_LIB_DIR/plan-lib.sh"

read_plan_files "$me" "$@" || exit 2
find_cwltool "$me" || exit 2

rc=0
first=1
printf '[\n'
for p in "$@"; do
  issue="$("$PLAN_PY" - "$p" <<'PY'
import sys
try:
    import ruamel.yaml as _y
    doc = _y.YAML(typ="safe").load(open(sys.argv[1]))
except Exception:
    try:
        import yaml
        doc = yaml.safe_load(open(sys.argv[1]))
    except Exception:
        doc = None
print((doc or {}).get("plan:issue", ""))
PY
)"
  case "$issue" in
    ''|*[!0-9]*)
      printf '%s: %s declares no plan:issue, so nothing can join it to a unit\n' "$me" "$p" >&2
      rc=1; continue ;;
  esac

  labels=""
  if "$MARSHAL_PY" -m agentic_skills_tools.marshal.validate_plan "$p" >/dev/null 2>&1; then
    labels='{"name": "planned"}'
  else
    printf '%s: %s does not pass the rules, so it is not marked planned\n' "$me" "$p" >&2
    rc=1
  fi

  hold="${p%.cwl}.blocked"
  if [ -r "$hold" ]; then
    [ -n "$labels" ] && labels="$labels, "
    labels="$labels{\"name\": \"blocked\"}"
  fi

  [ "$first" -eq 1 ] || printf ',\n'
  first=0
  printf '  {"number": %s, "labels": [%s]}' "$issue" "$labels"
done
printf '\n]\n'
exit $rc
