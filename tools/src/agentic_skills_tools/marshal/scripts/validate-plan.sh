#!/usr/bin/env bash
# Both halves of what makes a plan runnable: the standard accepts the document,
# and this skill's own rules hold over it. Either one alone passes a plan the
# other refuses, so nothing dispatches a plan that has not been through both.
set -uo pipefail
me=validate-plan.sh
. "$MARSHAL_LIB_DIR/plan-lib.sh"

read_plan_files "$me" "$@" || exit 2
find_cwltool "$me" || exit 2

# The standard is shown a staged plan, the same one the runner dispatches: a
# bare `run:` resolving to nothing is what the standard refuses, and staging is
# what makes it resolve. The directory is temporary because a read leaves
# nothing behind, which is the difference between this and a run.
stage="$(mktemp -d)" || exit 1
trap 'rm -rf "$stage"' EXIT

rc=0
n=0
for p in "$@"; do
  n=$((n + 1))
  staged="$(stage_plan "$p" "$stage/$n")" || { echo "$me: could not stage $p" >&2; exit 1; }
  # The line names the plan as it was authored, because that is the file whose
  # reader has to change something.
  if ! out="$("$CWLTOOL" --validate "$staged" 2>&1)"; then
    printf 'NOT READ  %s  the standard refuses it:\n' "$p"
    printf '%s\n' "$out" | sed 's/^/          /'
    rc=1
  fi
done

"$PLAN_PY" -m agentic_skills_tools.marshal.check_plan "$@" || rc=1
exit $rc
