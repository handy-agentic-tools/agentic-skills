#!/usr/bin/env bash
# Gates plan-index.py, rank-plans.sh and check-collisions.sh: the three that
# read a plan's declared fields and join them to the state its issue carries.
eval "$(marshal paths)"
. "$MARSHAL_LIB_DIR/assert-lib.sh"
. "$MARSHAL_LIB_DIR/plan-lib.sh"
find_cwltool test-plan-index.sh || exit 2
IDX="marshal plan-index"
RANK="marshal rank-plans"
COLL="marshal check-collisions"
command -v jq >/dev/null || { echo "FAIL: jq is not installed"; exit 2; }

plan() { # plan <file> <issue> <imp> <scope> <path...>
  local f="$TMP/$1" issue="$2" imp="$3" sc="$4"; shift 4
  {
    printf 'cwlVersion: v1.2\nclass: Workflow\n$namespaces:\n  plan: https://x/plan#\n'
    printf 'label: goal of %s\n' "$1"
    printf 'plan:issue: %s\nplan:importance: %s\nplan:scope: %s\nplan:estimate: 10k\n' "$issue" "$imp" "$sc"
    printf 'plan:paths:\n'
    for p in "$@"; do printf '  - %s\n' "$p"; done
    printf 'inputs:\n  repo: string\nsteps: {}\noutputs: {}\n'
  } > "$f"
  printf '%s' "$f"
}

a="$(plan a.cwl 1 4 2 app/one.rb app/shared.rb)"
b="$(plan b.cwl 2 2 1 app/two.rb app/shared.rb)"
c="$(plan c.cwl 3 5 1 app/three.rb)"
d="$(plan d.cwl 4 3 3 app/four.rb)"

open_all='[{"number":1,"labels":[{"name":"planned"}]},
           {"number":2,"labels":[{"name":"planned"}]},
           {"number":3,"labels":[{"name":"planned"}]},
           {"number":4,"labels":[{"name":"planned"}]}]'
without_2='[{"number":1,"labels":[{"name":"planned"}]},
            {"number":3,"labels":[{"name":"planned"}]},
            {"number":4,"labels":[{"name":"planned"}]}]'
held_2='[{"number":1,"labels":[{"name":"planned"}]},
         {"number":2,"labels":[{"name":"planned"},{"name":"blocked"}]},
         {"number":3,"labels":[{"name":"planned"}]},
         {"number":4,"labels":[{"name":"planned"}]}]'

echo "case: plan-index reads the declared fields"
out="$($IDX "$a" 2>&1)"; code=$?
[ "$code" -eq 0 ] || { echo "  FAIL exit $code, wanted 0"; fails=$((fails+1)); }
assert "the issue number is the first field" "$(printf '1\t4\t2\t')" "$out"
assert "both declared paths come out"        "app/one.rb,app/shared.rb" "$out"
assert "the goal closes the row"             "goal of app/one.rb" "$out"

echo
echo "case: the mode also names itself in the environment"
out="$($IDX --inputs "$a" 2>&1)"; code=$?
[ "$code" -eq 0 ] || { echo "  FAIL --inputs exit $code, wanted 0"; fails=$((fails+1)); }
assert "--inputs prints the workflow input names" "repo" "$out"
env_out="$(PLAN_INDEX_MODE=inputs $IDX "$a" 2>&1)"
assert "PLAN_INDEX_MODE=inputs prints the same" "$out" "$env_out"
env_out="$(PLAN_INDEX_MODE=inputs $IDX --findings "$a" 2>&1)"
assert_not "the command line wins over the environment" "$out" "$env_out"
out="$(PLAN_INDEX_MODE=nonsense $IDX "$a" 2>&1)"; code=$?
[ "$code" -eq 2 ] || { echo "  FAIL a PLAN_INDEX_MODE nobody can read exited $code, wanted 2"; fails=$((fails+1)); }
assert "and the refusal names the variable" "PLAN_INDEX_MODE" "$out"
out="$($IDX 2>&1)"; code=$?
[ "$code" -eq 2 ] || { echo "  FAIL no plan exited $code, wanted 2"; fails=$((fails+1)); }

echo
echo "case: a path two in-flight plans claim"
out="$(printf '%s' "$open_all" | $COLL "$a" "$b" "$c" 2>&1)"; code=$?
[ "$code" -eq 1 ] || { echo "  FAIL exit $code, wanted 1"; fails=$((fails+1)); }
assert     "the shared path is reported"      "app/shared.rb" "$out"
assert     "both claimants are named"         "#1" "$out"
assert     "and the second of them too"       "#2" "$out"
assert_not "a lone claim is not reported"       "app/three.rb" "$out"

echo
echo "case: the same pair once one has landed"
out="$(printf '%s' "$without_2" | $COLL "$a" "$b" "$c" 2>&1)"; code=$?
[ "$code" -eq 0 ] || { echo "  FAIL exit $code, wanted 0"; fails=$((fails+1)); }
assert_not "a landed plan is no claimant"     "app/shared.rb" "$out"
assert     "and the reader is told it was left out" "OUT OF FLIGHT" "$out"
assert     "by issue number"                  "#2" "$out"

echo
echo "case: the same pair once one is held"
out="$(printf '%s' "$held_2" | $COLL "$a" "$b" "$c" 2>&1)"; code=$?
[ "$code" -eq 0 ] || { echo "  FAIL exit $code, wanted 0"; fails=$((fails+1)); }
assert_not "a held plan is no claimant"       "app/shared.rb" "$out"

echo
echo "case: what the collision check refuses to read"
bad="$TMP/bad.cwl"; printf 'cwlVersion: v1.2\nclass: Workflow\nlabel: x\nsteps: {}\n' > "$bad"
out="$(printf '%s' "$open_all" | $COLL "$bad" 2>&1)"; code=$?
[ "$code" -eq 1 ] || { echo "  FAIL exit $code, wanted 1"; fails=$((fails+1)); }
assert "a plan declaring no path is NOT READ" "NOT READ" "$out"
out="$(printf '%s' "$open_all" | $COLL 2>&1)"; code=$?
[ "$code" -eq 2 ] || { echo "  FAIL exit $code, wanted 2"; fails=$((fails+1)); }
out="$(printf '' | $COLL "$a" 2>&1)"; code=$?
[ "$code" -eq 2 ] || { echo "  FAIL exit $code on empty stdin, wanted 2"; fails=$((fails+1)); }

echo
echo "case: the ranked queue"
out="$(printf '%s' "$open_all" | $RANK "$a" "$b" "$c" "$d" 2>&1)"; code=$?
[ "$code" -eq 0 ] || { echo "  FAIL exit $code, wanted 0"; fails=$((fails+1)); }
order="$(printf '%s' "$out" | cut -f3 | tr '\n' ' ')"
assert "ratio descending, ties on importance" "#3 #1 #2 #4" "$order"
assert "the ratio opens each row"             "5" "$(printf '%s' "$out" | sed -n 1p | cut -f1)"

echo
echo "case: a plan nobody may take is not in the queue"
out="$(printf '%s' "$held_2" | $RANK "$a" "$b" "$c" "$d" 2>&1)"
assert_not "a blocked issue's plan stays out"   "#2" "$out"
out="$(printf '%s' "$without_2" | $RANK "$a" "$b" "$c" "$d" 2>&1)"
assert_not "a landed issue's plan stays out"    "#2" "$out"

done_ test-plan-index.sh
