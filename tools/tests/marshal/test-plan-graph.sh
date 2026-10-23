#!/usr/bin/env bash
# Gates plan-graph.sh: the graph it draws carries each step's own identity -
# id, label, in and out ports - rather than the tool doc cwltool --print-dot
# puts on every node by default, and a label holding a double quote survives
# the round trip through DOT.
eval "$(marshal paths)"
. "$MARSHAL_LIB_DIR/assert-lib.sh"
. "$MARSHAL_LIB_DIR/plan-lib.sh"
find_cwltool test-plan-graph.sh || exit 2
command -v dot >/dev/null || { echo "test-plan-graph.sh: no graphviz dot, nothing to render" >&2; exit 2; }

repo="$TMP/repo"
mkdir -p "$repo/plans"
git -C "$repo" init -q
git -C "$repo" config user.email t@example.com
git -C "$repo" config user.name Test
git -C "$repo" config commit.gpgsign false

cat > "$repo/plans/1-demo.cwl" <<'CWL'
cwlVersion: v1.2
class: Workflow
$namespaces:
  plan: https://x/plan#
label: Write one file, then assert its exact contents.
plan:issue: 1
plan:importance: 4
plan:scope: 2
plan:paths:
  - made.txt
plan:estimate: 10k
inputs:
  repo: string
  looked:
    type: string
    default: ""
steps:
  make:
    label: made.txt exists and is committed
    run: plan-shell.cwl
    in:
      repo: repo
      done_when: {default: "git ls-files --error-unmatch made.txt"}
      command:
        default: |
          printf 'made\n' > made.txt
          git add made.txt
          git commit -qm 'add made.txt'
    out: [log]
  exact:
    label: '[1] made.txt reads exactly "made"'
    plan:tier: 1
    run: plan-shell.cwl
    in:
      repo: repo
      after: make/log
      command:
        default: |
          test "$(cat made.txt)" = made
    out: [log]
outputs:
  made: {type: File, outputSource: exact/log}
CWL

out="$(cd "$repo" && marshal plan-graph plans/1-demo.cwl)" || { echo "FAIL: plan-graph.sh exited non-zero"; exit 1; }
key="plans-1-demo"
dotfile="$repo/plans/1-demo.dot"
svgfile="$repo/plans/1-demo.svg"

assert "prints the svg path, beside the plan" "$svgfile" "$out"
[ -f "$dotfile" ] && echo "  ok   $dotfile exists" || { echo "  FAIL: no $dotfile"; fails=$((fails+1)); }
[ -f "$svgfile" ] && echo "  ok   $svgfile exists" || { echo "  FAIL: no $svgfile"; fails=$((fails+1)); }

dotfile_text="$(cat "$dotfile" 2>/dev/null)"
assert "node label names the step id" 'label="exact' "$dotfile_text"
assert "node label carries the step label, not the tool doc" 'reads exactly' "$dotfile_text"
assert_not "no node label carries the tool doc" 'Run one command in the repository' "$dotfile_text"
assert "node label lists the in ports" 'in: repo,after,command' "$dotfile_text"
assert "node label lists the out ports" 'out: log' "$dotfile_text"
assert "quoted label text is escaped" '\"made\"' "$dotfile_text"
assert "record label keeps line breaks escaped for dot" 'exact\n[1] made.txt reads exactly' "$dotfile_text"
assert_not "record label holds no raw newline" 'make
made.txt' "$dotfile_text"
assert "order edge is drawn" '"make" -> "exact"' "$dotfile_text"

svg_text="$(cat "$svgfile" 2>/dev/null)"
assert "svg carries the step id" 'exact' "$svg_text"
assert "svg carries the label text with its quotes" 'made.txt reads exactly' "$svg_text"

rerun="$(cd "$repo" && marshal plan-graph plans/1-demo.cwl)" || { echo "FAIL: rerun exited non-zero"; exit 1; }
assert "rerun prints the same path" "$svgfile" "$rerun"

done_ test-plan-graph.sh
