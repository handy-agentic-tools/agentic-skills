#!/usr/bin/env bash
# Every plan this skill ships, checked the way a repo's own plans are checked.
# The plans are read where they sit: a plan names its tools by their bare names
# and validate-plan resolves them from the package's own tools/ directory, so
# nothing has to be copied into a directory first for the names to resolve.
set -uo pipefail
me=validate-examples.sh
. "$MARSHAL_LIB_DIR/plan-lib.sh"

find_cwltool "$me" || exit 2

rc=0
seen=0
for dir in "$HERE"/../examples/*/plans; do
  [ -d "$dir" ] || continue
  name="$(basename "$(dirname "$dir")")"
  set -- "$dir"/[0-9]*.cwl
  [ -e "$1" ] || { echo "NOT READ  examples/$name  holds no plan"; rc=1; continue; }
  seen=$((seen + $#))
  printf '%s:\n' "$name"
  "$MARSHAL_PY" -m agentic_skills_tools.marshal.validate_plan "$@" | sed 's/^/  /' || rc=1
done

# A clean line over nothing is the failure this whole skill is about: it asserts
# a check that never ran.
if [ "$seen" -eq 0 ]; then
  echo "$me: validated no plan at all - examples/*/plans matched nothing" >&2
  exit 1
fi
echo "$seen example plan(s) checked"
exit $rc
