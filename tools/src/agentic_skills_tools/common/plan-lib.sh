# Set by the marshal command (agentic_skills_tools.common.shell); see README.md.
HERE="${MARSHAL_SCRIPTS:?run this through the marshal command}"
PIN="$(tr -d '[:space:]' < "$HERE/cwltool.pin")"

# The one predicate for "this unit could be in flight": the ranking and the
# collision check must agree about it, so neither carries its own copy.
ELIGIBLE='select(($l|index("planned")) and ($l|index("blocked"))==null
        and ($l|index("needs-client"))==null and ($l|index("external"))==null
        and ($l|index("planning"))==null)'

# Prints the issue numbers a queue on stdin says are in flight, one per line.
in_flight() {
  jq -r '.[] | . as $i | ((.labels // []) | map(.name)) as $l | '"$ELIGIBLE"' | $i.number'
}

# Resolves the reference runner and the interpreter that ships with it. Every
# bundled script goes through this, so a machine without cwltool gets one
# message naming the pinned version rather than a different failure per script.
find_cwltool() {
  local me="$1" found version
  found="${CWLTOOL:-}"
  [ -x "$found" ] || found="$(command -v cwltool 2>/dev/null)" || true
  [ -x "$found" ] || found="$(command -v cwl-runner 2>/dev/null)" || true
  if [ -z "$found" ]; then
    cat >&2 <<MSG
$me: no cwltool, and this skill runs nothing without it.

  pip install 'agentic-skills-tools[marshal]'

The install is the project's: that line belongs in the repository's own
requirements.txt (pinned to cwltool $PIN, the pin in $HERE/cwltool.pin), or runs
once on the machine. Or name one already installed: CWLTOOL=<path>.
MSG
    return 2
  fi
  version="$("$found" --version 2>/dev/null | awk '{print $NF}')"
  if [ "$version" != "$PIN" ]; then
    echo "$me: $found is $version, and the pin is $PIN - results may differ" >&2
  fi
  CWLTOOL="$found"
  # cwltool's own interpreter carries the YAML parser the checker reads plans with.
  PLAN_PY="${MARSHAL_PY:-$(dirname "$found")/python3}"
  [ -x "$PLAN_PY" ] || PLAN_PY="$(command -v python3)"
  export CWLTOOL PLAN_PY
}

# Every path this skill prints is relative to the repository root, so each
# script fixes the root once rather than each caller guessing at it.
repo_root() {
  local me="$1" root
  root="$(git rev-parse --show-toplevel 2>/dev/null)" || {
    echo "$me: not inside a git repository" >&2; return 2; }
  printf '%s' "$root"
}

read_plan_files() {
  local me="$1"; shift
  [ "$#" -gt 0 ] || { echo "$me: name at least one plan file" >&2; return 2; }
  for f in "$@"; do
    [ -r "$f" ] || { echo "$me: cannot read $f" >&2; return 2; }
  done
}

read_gh_issues() {
  local me="$1" raw count
  raw="$(cat)"
  case "$raw" in
    *[![:space:]]*) ;;
    *) echo "$me: no JSON on stdin" >&2; return 2 ;;
  esac
  count="$(printf '%s' "$raw" | jq 'if type == "array" then length else -1 end')" || {
    echo "$me: stdin is not JSON" >&2; return 2; }
  [ "$count" -gt 0 ] || { echo "$me: stdin holds no issues" >&2; return 2; }
  printf '%s' "$raw" | jq -e 'all(type == "object" and (.number | type == "number")
                                  and ((.labels // []) | type == "array" and all(type == "object")))' >/dev/null || {
    echo "$me: stdin is not a list of {number, labels}" >&2; return 2; }
  printf '%s' "$raw"
}
