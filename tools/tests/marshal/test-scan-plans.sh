#!/usr/bin/env bash
# Gates scan-plans.sh: the index a repository with no issue tracker produces
# from its own plan files, in the shape the ranking and the collision check
# already read off stdin.
eval "$(marshal paths)"
. "$MARSHAL_LIB_DIR/assert-lib.sh"
. "$MARSHAL_LIB_DIR/plan-lib.sh"
find_cwltool test-scan-plans.sh || exit 2
SCAN="marshal scan-plans"
command -v jq >/dev/null || { echo "FAIL: jq is not installed"; exit 2; }

# A plan names its tools by their bare names, so these fixtures need nothing
# beside them: the runner is what puts the three tool files where a bare name
# resolves, and a scan reads the plan rather than running it.
plan() { # plan <file> <issue>
  local f="$TMP/$1" issue="$2"
  {
    printf 'cwlVersion: v1.2\nclass: Workflow\n$namespaces:\n  plan: https://x/plan#\n'
    printf 'requirements:\n  - class: MultipleInputFeatureRequirement\n'
    printf 'label: the goal of issue %s, written so every later field of this plan has something to be checked against\n' "$issue"
    printf 'plan:issue: %s\nplan:importance: 4\nplan:scope: 2\nplan:estimate: 10k\n' "$issue"
    printf 'plan:paths:\n  - app/file%s.rb\n  - app/shared%s.rb\n' "$issue" "$issue"
    printf 'inputs:\n  repo: string\n'
    printf 'steps:\n'
    printf '  work:\n    label: write the line the check below counts\n    run: plan-shell.cwl\n'
    printf '    in:\n      repo: repo\n'
    printf '      done_when: {default: "test -f out.txt"}\n'
    printf '      command:\n        default: |\n          printf one > out.txt\n    out: [log]\n'
    printf '  check:\n'
    printf "    label: '[1] out.txt holds exactly one line'\n"
    printf '    plan:tier: 1\n    run: plan-shell.cwl\n'
    printf '    in:\n      repo: repo\n      after: work/log\n'
    printf '      command:\n        default: |\n          test "$(wc -l < out.txt)" -eq 1\n    out: [log]\n'
    printf 'outputs:\n  log: {type: File, outputSource: check/log}\n'
  } > "$f"
  printf '%s' "$f"
}

echo
echo "case: a plan with nothing holding it"
one="$(plan one.cwl 1)"
out="$($SCAN "$one" 2>/dev/null)"
assert "it is in the index by its plan:issue" '"number": 1' "$out"
assert "and marked planned"                  '"name": "planned"' "$out"
assert_not "with no hold on it"              '"blocked"' "$out"

echo
echo "case: the index is the shape the queue reads"
assert "it is a JSON array"     'true' "$(printf '%s' "$out" | jq 'type == "array"')"
assert "of one entry"           '1'    "$(printf '%s' "$out" | jq 'length')"
assert "the ranking accepts it" '#1'   "$(printf '%s' "$out" | marshal rank-plans "$one" 2>&1)"

echo
echo "case: a plan a sibling marker holds"
two="$(plan two.cwl 2)"
printf 'the colour ruling has to arrive first, from Filip\n' > "$TMP/two.blocked"
out2="$($SCAN "$two" 2>/dev/null)"
assert "it is still in the index" '"number": 2' "$out2"
assert "and carries the hold"     '"name": "blocked"' "$out2"
assert "and it is still planned"  '"name": "planned"' "$out2"
assert "the ranking drops it"     '' "$(printf '%s' "$out2" | marshal rank-plans "$two" 2>&1 | grep '#2' || true)"

echo
echo "case: a plan the rules refuse"
bad="$TMP/bad.cwl"
printf 'cwlVersion: v1.2\nclass: Workflow\nplan:issue: 9\nlabel: short\nsteps: {}\noutputs: {}\n' > "$bad"
out3="$($SCAN "$bad" 2>&1)"
assert_not "it is not marked planned" '"name": "planned"' "$out3"
assert "and it says which plan"       'bad.cwl' "$out3"
assert "but it is still listed"       '"number": 9' "$out3"

echo
echo "case: a plan that names no unit"
none="$TMP/none.cwl"
printf 'cwlVersion: v1.2\nclass: Workflow\nlabel: names no issue\nsteps: {}\noutputs: {}\n' > "$none"
out5="$($SCAN "$none" 2>&1)"
assert "it says the join cannot be made" 'declares no plan:issue' "$out5"

echo
echo "case: what it refuses to do"
out4="$($SCAN 2>&1)"; rc4=$?
assert "no plan file is an error" 'name at least one plan file' "$out4"
assert "and the status says so"   '2' "$rc4"

done_ test-scan-plans.sh
