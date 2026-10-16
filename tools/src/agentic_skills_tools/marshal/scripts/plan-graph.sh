#!/usr/bin/env bash
# Draws a plan as a graph: cwltool --print-dot for the shape, then a rewrite
# that puts each step's own identity on its node - id, label, in and out ports -
# because what --print-dot writes on every node is the doc of the tool the step
# runs, so a plan rendered as-is is boxes that all say the same thing.
#
# The rewritten dot and the svg land beside the plan, never in a directory of
# their own: a rendered graph is a file the reader opens next to what it draws.
# Only the staging copy and the raw dot stay under .plan-run/.
set -uo pipefail
me=plan-graph.sh
. "$MARSHAL_LIB_DIR/plan-lib.sh"

usage() { echo "usage: bash $me <plan.cwl> [--open]" >&2; }

open=0
case "${2:-}" in
  --open) open=1 ;;
  "") ;;
  *) usage; exit 2 ;;
esac
[ "$#" -ge 1 ] || { usage; exit 2; }

find_cwltool "$me" || exit 2
command -v dot >/dev/null || {
  echo "$me: no graphviz dot, and the svg is rendered by it." >&2
  echo "  brew install graphviz" >&2
  exit 2
}

plan="$1"
[ -r "$plan" ] || { echo "$me: cannot read $plan" >&2; exit 2; }
root="$(repo_root "$me")" || exit 2
name="$(run_key "$root" "$plan")" || exit 2
outdir="${PLAN_RUN_DIR:-$root/.plan-run}/graph-$name"
mkdir -p "$outdir"
stem="$(cd -P "$(dirname "$plan")" && pwd -P)/$(basename "${plan%.cwl}")"

# The plan names its tools by their bare names, and they resolve from the
# directory the plan sits in - which is a repository's plans/, not this skill's
# tools/. Staging is what run-plan does before a run; here it is what makes
# --print-dot resolve the plan at all.
staged="$(stage_plan "$plan" "$outdir/stage")" || { echo "$me: could not stage $plan" >&2; exit 2; }

"$CWLTOOL" --print-dot "$staged" > "$outdir/raw.dot" 2>/dev/null || {
  echo "$me: cwltool --print-dot refused $plan" >&2; exit 1; }

"$PLAN_PY" - "$staged" "$outdir/raw.dot" "$stem.dot" <<'PY' || { echo "$me: could not rewrite node labels" >&2; exit 1; }
import re, sys
from ruamel.yaml import YAML

plan_path, raw_path, out_path = sys.argv[1:4]
steps = YAML(typ="safe").load(open(plan_path)).get("steps") or {}

def escape(text):
    return text.replace("\\", "\\\\").replace('"', '\\"')

labels = {}
for sid, step in steps.items():
    ports_in = ",".join((step.get("in") or {}).keys())
    ports_out = ",".join(step.get("out") or [])
    labels[sid] = "\\n".join([
        sid,
        escape(str(step.get("label", sid))),
        f"in: {ports_in}  out: {ports_out}",
    ])

dot = open(raw_path).read()
node = re.compile(r'"([A-Za-z0-9_]+)" \[([^\]]*)\]')
def fix(match):
    sid, attrs = match.group(1), match.group(2)
    if sid not in labels:
        return match.group(0)
    return f'"{sid}" [{re.sub(r"label=\"[^\"]*\"", lambda m: f"label=\"{labels[sid]}\"", attrs, count=1)}]'
open(out_path, "w").write(node.sub(fix, dot))
PY

dot -Tsvg "$stem.dot" -o "$stem.svg" || { echo "$me: dot refused the graph" >&2; exit 1; }

svg="$stem.svg"
echo "$svg"
if [ "$open" -eq 1 ]; then
  opener="$(command -v xdg-open || command -v open)" && "$opener" "$svg"
fi
exit 0
