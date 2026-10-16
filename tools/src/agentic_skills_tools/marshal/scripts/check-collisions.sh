#!/usr/bin/env bash
# Which plans may not run at once: a path claimed by two units that could both
# be in flight. The paths come from each plan's `plan:paths`, and whether a unit
# is in flight comes from its issue's labels, because the plan file carries no
# state - a landed plan would otherwise collide with everything for ever.
set -uo pipefail
me=check-collisions.sh
. "$MARSHAL_LIB_DIR/plan-lib.sh"

read_plan_files "$me" "$@" || exit 2
find_cwltool "$me" || exit 2
raw="$(read_gh_issues "$me")" || exit 2
flight="$(printf '%s' "$raw" | in_flight | tr '\n' ' ')"

index="$("$PLAN_PY" -m agentic_skills_tools.marshal.plan_index "$@")"; idx=$?

printf '%s\n' "$index" \
| awk -F'\t' -v flight="$flight" -v idx="$idx" '
    BEGIN { n = split(flight, f, " "); for (i = 1; i <= n; i++) if (f[i] != "") open[f[i]] = 1 }
    $1 == "NOT READ" { printf "NOT READ  %s  %s\n", $2, $3; hit = 1; next }
    {
      issue = $1; paths = $5; file = $6
      if (!(issue in open)) { printf "OUT OF FLIGHT  #%s  %s\n", issue, file; next }
      k = split(paths, p, ",")
      for (i = 1; i <= k; i++) {
        if (!((p[i] SUBSEP issue) in seen)) {
          seen[p[i], issue]; claim[p[i]] = claim[p[i]] "  #" issue; count[p[i]]++
        }
      }
    }
    END {
      for (x in claim) if (count[x] > 1) { printf "%-44s%s\n", x, claim[x]; hit = 1 }
      if (hit || idx != 0) exit 1
      print "no path is claimed by more than one in-flight plan"
    }'
