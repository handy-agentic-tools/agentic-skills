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
  # The installed virtualenv, found rather than exported: a Bash tool call is a
  # new shell, so an export the installer prints is gone by the next call. The
  # location install-runner.sh builds is a fixed one, so the scripts read it.
  [ -x "$found" ] || found="${PLAN_VENV:-${XDG_DATA_HOME:-$HOME/.local/share}/flp-docs-plan/venv}/bin/cwltool"
  [ -x "$found" ] || found=""
  if [ -z "$found" ]; then
    cat >&2 <<EOF
$me: no cwltool, and this skill runs nothing without it.

  marshal install-runner

It builds a virtualenv of the machine's own, outside every repository, installs
cwltool $PIN - the pin in $HERE/cwltool.pin - and the scripts find it there with
nothing exported. Nothing is installed into the system.
EOF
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

# A plan names the three tools by their bare names, and CWL resolves a `run:`
# from the directory the document it is in sits in. So nothing dispatches or
# validates the authored plan: it is staged into a directory of its own first,
# and that directory is what the bare names resolve against.
#
# What goes in: every `*.cwl` beside the authored plan, so a sub-plan `run:`
# still finds the file it names, and a link to each of this skill's own three
# tool files, so a bare `run:` finds the one the skill ships. Nothing is written
# into the repository, which is what makes a stale copy of a tool impossible
# rather than merely unlikely.
#
# Prints the staged plan's path, which is the one to hand cwltool. The plan's
# own hash pin stays over the authored file, not the staged copy: stage_plan
# copies the plan byte for byte, so a pin over either file hashes the same and
# refuses the same runs. The authored file is the one a reader edits, not the
# copy every run rebuilds.
stage_plan() { # stage_plan <plan file> <stage directory>
  local plan="$1" dir="$2" src name
  src="$(cd -P "$(dirname "$plan")" && pwd -P)" || return 1
  rm -rf "$dir" || return 1
  mkdir -p "$dir" || return 1
  cp "$src"/*.cwl "$dir/" || return 1
  # After the copy, so a repository still holding a file of one of these names
  # beside its plans gets the skill's, rather than its own, under that name.
  for name in plan-shell.cwl plan-verdict.cwl plan-build.cwl; do
    ln -sf "$HERE/../tools/$name" "$dir/$name" || return 1
  done
  printf '%s' "$dir/$(basename "$plan")"
}

# Every path this skill prints is relative to the repository root, so each
# script fixes the root once rather than each caller guessing at it.
# A run's directory is keyed on the plan's path below the repository root, not
# on its basename: `plan.cwl` is a legal name once a plan lives in its unit's own
# folder, so every unit would otherwise share one directory. The separators
# become hyphens rather than a hash, because a refused resume names the directory
# and somebody has to find it by eye.
# Both paths resolve physically: git prints a repository under /private/var with
# that prefix and a shell that walked there through /var keeps the symlink, so a
# logical `pwd` leaves two spellings of one directory and the strip below misses.
run_key() {
  local root plan rel
  root="$(cd -P "$1" && pwd -P)" || return 1
  plan="$(cd -P "$(dirname "$2")" && pwd -P)/$(basename "$2")" || return 1
  rel="${plan#"$root"/}"
  rel="${rel%.cwl}"
  printf '%s' "${rel//\//-}"
}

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
