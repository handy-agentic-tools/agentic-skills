#!/usr/bin/env bash
# Which unit to start: importance over scope, descending, ties on importance.
# Both figures are read off the plan, and whether the unit may be started at all
# is read off its issue's labels, so a queue never offers work nobody may take.
set -uo pipefail
me=rank-plans.sh
. "$MARSHAL_LIB_DIR/plan-lib.sh"

read_plan_files "$me" "$@" || exit 2
find_cwltool "$me" || exit 2
raw="$(read_gh_issues "$me")" || exit 2
flight="$(printf '%s' "$raw" | in_flight | tr '\n' ' ')"

index="$("$PLAN_PY" -m agentic_skills_tools.marshal.plan_index "$@")"; idx=$?

printf '%s\n' "$index" \
| awk -F'\t' -v flight="$flight" '
    BEGIN { n = split(flight, f, " "); for (i = 1; i <= n; i++) if (f[i] != "") open[f[i]] = 1 }
    $1 == "NOT READ" { printf "NOT READ\t%s\t%s\n", $2, $3; next }
    {
      if (!($1 in open)) next
      if ($2 == "" || $3 == "") { printf "NOT RANKED\t\t#%s\t%s\n", $1, $7; next }
      printf "%s\t%s\t#%s\t%s\n", $2 / $3, $2, $1, $7
    }' \
| LC_ALL=C sort -t$'\t' -k1,1gr -k2,2nr
exit $idx
