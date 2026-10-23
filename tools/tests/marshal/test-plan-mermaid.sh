#!/usr/bin/env bash
# Gates plan-mermaid.py: the mermaid index it writes lands beside the plans it
# reads, one fenced flowchart per plan ordered by issue number, with the after
# edges drawn and the step labels sanitised for a mermaid string.
eval "$(marshal paths)"
. "$MARSHAL_LIB_DIR/assert-lib.sh"
. "$MARSHAL_LIB_DIR/plan-lib.sh"
find_cwltool test-plan-mermaid.sh || exit 2

repo="$TMP/repo"
mkdir -p "$repo/plans"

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
steps:
  make:
    label: made.txt exists and is committed
    run: plan-shell.cwl
    in:
      repo: repo
    out: [log]
  exact:
    label: '[1] made.txt reads exactly "made"'
    plan:tier: 1
    run: plan-shell.cwl
    in:
      repo: repo
      after: make/log
    out: [log]
outputs:
  made: {type: File, outputSource: exact/log}
CWL

cat > "$repo/plans/2-more.cwl" <<'CWL'
cwlVersion: v1.2
class: Workflow
$namespaces:
  plan: https://x/plan#
label: Write two, then check both.
plan:issue: 2
plan:importance: 3
plan:scope: 1
plan:paths:
  - two.txt
plan:estimate: 5k
inputs:
  repo: string
steps:
  one:
    run: plan-shell.cwl
    in:
      repo: repo
    out: [log]
  two:
    run: plan-shell.cwl
    in:
      repo: repo
    out: [log]
  both:
    label: '[1] both files read back'
    plan:tier: 1
    run: plan-shell.cwl
    in:
      repo: repo
      after: [one/log, two/log]
    out: [log]
outputs:
  done: {type: File, outputSource: both/log}
CWL

cat > "$repo/plans/10-later.cwl" <<'CWL'
cwlVersion: v1.2
class: Workflow
$namespaces:
  plan: https://x/plan#
label: The tenth plan lands after the second.
plan:issue: 10
plan:importance: 3
plan:scope: 1
plan:paths:
  - ten.txt
plan:estimate: 5k
inputs:
  repo: string
steps:
  ten:
    label: 'check hash #10 renders'
    run: plan-shell.cwl
    in:
      repo: repo
    out: [log]
outputs:
  done: {type: File, outputSource: ten/log}
CWL

out="$(cd "$repo" && marshal plan-mermaid plans)" \
  || { echo "FAIL: plan-mermaid.py exited non-zero"; exit 1; }
readme="$repo/plans/README.md"
[ -f "$readme" ] && echo "  ok   $readme exists" || { echo "  FAIL: no $readme"; fails=$((fails+1)); }

readme_text="$(cat "$readme" 2>/dev/null)"
assert "reports what it wrote" "plans/README.md written from 3 plan(s)" "$out"
assert "names the tool that generated it" 'plan-mermaid.py' "$readme_text"
assert "opens with one heading" "# Plans" "$readme_text"
assert "one section per plan, by issue number" "## #1: Write one file" "$readme_text"
assert "second plan follows the first" "## #2: Write two" "$readme_text"
two_line="$(printf '%s\n' "$readme_text" | grep -n '^## #2:' | cut -d: -f1)"
ten_line="$(printf '%s\n' "$readme_text" | grep -n '^## #10:' | cut -d: -f1)"
assert "plans order by issue number, not filename" "yes" \
  "$([ -n "$two_line" ] && [ -n "$ten_line" ] && [ "$ten_line" -gt "$two_line" ] && echo yes || echo no)"
assert "a hash in a label is escaped for mermaid" 'check hash #35;10 renders' "$readme_text"
assert "one mermaid fence per plan" "3" "$(printf '%s' "$readme_text" | grep -c '^```mermaid$')"
assert "each graph is a flowchart" "flowchart TD" "$readme_text"
assert "a step without label falls back to its id" 'one["one: one"' "$readme_text"
assert "a step label is sanitised for the mermaid string" \
  "exact[\"exact: (1) made.txt reads exactly 'made'\"]" "$readme_text"
assert "a single after source is an edge" 'make --> exact' "$readme_text"
assert "a list of after sources draws one edge each" 'two --> both' "$readme_text"
assert "one --> both" 'one --> both' "$readme_text"

assert "nothing lands in the repository root" "no README.md" \
  "$(ls "$repo" | grep -x README.md || echo no README.md)"
assert "no directory is created beside the plans" "plans" \
  "$(ls -F "$repo/plans" | grep '/$' || echo plans)"

before="$(cat "$readme")"
out2="$(cd "$repo" && marshal plan-mermaid plans)" \
  || { echo "FAIL: rerun exited non-zero"; exit 1; }
assert "rerun writes the same file" "$before" "$(cat "$readme")"

empty="$TMP/empty"
mkdir -p "$empty"
(cd "$empty" && marshal plan-mermaid plans) 2>"$TMP/err"; code=$?
[ "$code" -ne 0 ] || { echo "  FAIL: empty plans dir exited 0"; fails=$((fails+1)); }
assert "empty plans dir refuses" 'no plans found' "$(cat "$TMP/err")"

done_ test-plan-mermaid.sh
