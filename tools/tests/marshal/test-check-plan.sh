#!/usr/bin/env bash
# Gates check-plan.py and validate-plan.sh: what a plan owes beyond being CWL.
# Each case starts from a plan that passes and breaks exactly one thing, so a
# complaint can only come from what the case broke.
eval "$(marshal paths)"
. "$MARSHAL_LIB_DIR/assert-lib.sh"
. "$MARSHAL_LIB_DIR/plan-lib.sh"
find_cwltool test-check-plan.sh || exit 2
CHECK="marshal check-plan"

good="$TMP/good.cwl"
cat > "$good" <<'CWL'
cwlVersion: v1.2
class: Workflow
$namespaces:
  plan: https://x/plan#
label: Write one file and have somebody read what it says.
plan:issue: 1
plan:importance: 4
plan:scope: 2
plan:paths:
  - made.txt
plan:estimate: 10k
inputs:
  repo: string
  looked: {type: string, default: ""}
steps:
  make:
    label: made.txt exists and is committed
    run: plan-shell.cwl
    in:
      repo: repo
      command: {default: "printf made > made.txt && git add -A && git commit -m made"}
    out: [log]
  exact:
    label: '[1] made.txt reads exactly "made"'
    plan:tier: 1
    run: plan-shell.cwl
    in:
      repo: repo
      after: make/log
      command: {default: "test \"$(cat made.txt)\" = made"}
    out: [log]
  look:
    label: '[4] the file reads the way it was meant to'
    plan:tier: 4
    plan:runner: the user
    plan:because: nothing can assert whether a wording is the one that was meant
    run: plan-verdict.cwl
    in:
      after: exact/log
      verdict: looked
      name: {default: looked}
      runner: {default: the user}
      criterion: {default: open made.txt and confirm it reads as intended}
    out: [log]
outputs:
  made: {type: File, outputSource: look/log}
CWL

# Copies the good plan and applies one edit.
broken() { # broken <sed-expression>
  local f="$TMP/broken.cwl"
  sed "$1" "$good" > "$f"
  printf '%s' "$f"
}

echo "case: a plan that carries everything"
out="$($CHECK "$good" 2>&1)"; code=$?
[ "$code" -eq 0 ] || { echo "  FAIL exit $code, wanted 0"; fails=$((fails+1)); }
assert "it is not reported" "every plan carries" "$out"

echo
echo "case: a criterion describing the tree it starts from"
# A plan is read after every landing and every landing moves the tree, so a
# count written into a criterion nothing re-runs is false by the second step.
out="$($CHECK "$(broken 's|criterion: {default: open made.txt and confirm it reads as intended}|criterion: {default: confirm the 128 hits across 14 files are all intended}|')" 2>&1)"
assert "a stored count is refused"        "128" "$out"
assert "and it says what to write instead" "names the comparison" "$out"

out="$($CHECK "$(broken 's|criterion: {default: open made.txt and confirm it reads as intended}|criterion: {default: confirm every hit is on the witness list made.txt declares}|')" 2>&1)"
assert_not "a comparison that moves with the work stays out" "names the comparison" "$out"

out="$($CHECK "$(broken 's|criterion: {default: open made.txt and confirm it reads as intended}|criterion: {default: confirm made.txt renders under Python 3.14 as intended}|')" 2>&1)"
assert_not "a version is not a count" "names the comparison" "$out"

echo
echo "case: one thing missing at a time"
out="$($CHECK "$(broken 's/^plan:importance: 4$/plan:importance: 9/')" 2>&1)"
assert "a rank outside 1-5"            "plan:importance is 9" "$out"
out="$($CHECK "$(broken 's/^plan:estimate: 10k$/plan:estimate: lots/')" 2>&1)"
assert "an estimate that is no figure" "plan:estimate is" "$out"
out="$($CHECK "$(broken 's|^  - made.txt$|  - a file somewhere|')" 2>&1)"
assert "a path that is not a path"     "not a bare repo path" "$out"
out="$($CHECK "$(broken 's/^    plan:runner: the user$//')" 2>&1)"
assert "a tier 4 with no runner"       "names no plan:runner" "$out"
out="$($CHECK "$(broken 's/^    plan:because: nothing.*$//')" 2>&1)"
assert "a tier 4 with no because"      "plan:because says what tier 3 cannot observe" "$out"
out="$($CHECK "$(broken 's|^      after: exact/log$||')" 2>&1)"
assert "a step with no place in the order" "names no \`after\`" "$out"
out="$($CHECK "$(broken 's/^    plan:tier: 1$/    plan:tier: 3/')" 2>&1)"
assert "a tier the tool does not match" "does not run plan-verdict.cwl" "$out"
out="$($CHECK "$(broken 's/^    plan:tier: 4$/    plan:tier: 2/')" 2>&1)"
assert "a label whose tag has drifted"  "does not open with [2]" "$out"
out="$($CHECK "$(broken 's/^label: Write one file.*$/label: x/')" 2>&1)"
assert_not "a short goal is not a complaint" "the goal is" "$out"

echo
echo "case: the goal and the length band"
long="$TMP/long.cwl"
sed "s/^label: Write one file.*/label: $(printf 'x%.0s' $(seq 1 260))/" "$good" > "$long"
out="$($CHECK "$long" 2>&1)"
assert "a goal past 250 characters" "the goal is 260 characters" "$out"

short="$TMP/short.cwl"
printf 'cwlVersion: v1.2\nclass: Workflow\nlabel: x\nsteps: {}\noutputs: {}\n' > "$short"
out="$($CHECK "$short" 2>&1)"; code=$?
[ "$code" -eq 1 ] || { echo "  FAIL exit $code, wanted 1"; fails=$((fails+1)); }
assert "a plan under the floor is missing a field" "under 800" "$out"
assert "and it is reported as having no criterion" "carries no criterion" "$out"

echo
echo "case: an agent step"
agent="$TMP/agent.cwl"
sed 's|    run: plan-shell.cwl\n||' "$good" > "$agent"
awk '/^  make:/{print; print "    run: plan-build.cwl"; skip=1; next}
     skip && /^    run: plan-shell.cwl$/ {skip=0; next} {print}' "$good" > "$agent"
out="$($CHECK "$agent" 2>&1)"
assert "dispatching with no model"     "dispatches an agent with no model" "$out"
assert "dispatching with no brief"     "dispatches an agent with no brief" "$out"
assert "dispatching with no done_when" "dispatches an agent with no done_when" "$out"
assert "dispatching with no commit"    "dispatches an agent with no commit" "$out"


echo
echo "case: an agent step whose work a tier-1 command judges"
# The command is the specification, and a brief describing the same output in
# prose is a second copy of it. Three mismatches came out of one such pair on a
# real run - a backtick, a word outside the allowed set, and a row count read
# off a different glob - none of which the agent could have known about.
pair="$TMP/pair.cwl"
cat > "$pair" <<'CWL'
cwlVersion: v1.2
class: Workflow
$namespaces:
  plan: https://github.com/filipaldi/flp-agentic-skills/plan#
label: Write a file an agent produces, and check its shape mechanically.
plan:issue: 9
plan:importance: 3
plan:scope: 2
plan:paths:
  - out.txt
plan:estimate: 40k
inputs:
  repo: {type: string}
  claude: {type: string, default: ""}
  home: {type: string, default: ""}
steps:
  make:
    label: out.txt is written and committed
    run: plan-build.cwl
    in:
      repo: repo
      claude: claude
      home: home
      model: {default: a-model}
      mode: {default: bare}
      done_when: {default: "test -f out.txt"}
      commit: {default: "out: one line per thing"}
      brief: {default: "write out.txt with one line per thing"}
    out: [log]
  shaped:
    label: '[1] every line of out.txt carries one of the two words'
    plan:tier: 1
    run: plan-shell.cwl
    in:
      repo: repo
      after: make/log
      command:
        default: |
          awk '$2 !~ /^(here|gone)$/ {exit 1}' out.txt
    out: [log]
outputs:
  done: {type: File, outputSource: shaped/log}
CWL
out="$($CHECK "$pair" 2>&1)"; code=$?
[ "$code" -ne 0 ] || { echo "  FAIL exit 0 on a brief that paraphrases its own check"; fails=$((fails+1)); }
assert "the duplicated specification is named" "shaped" "$out"
assert "and it says the agent never reads it" "never reads" "$out"

# The same pair with one source: the command is a plan input, wired into the
# checking step and into the brief of the step it judges.
shared="$TMP/shared.cwl"
awk '
  /^  repo: \{type: string\}$/ {
    print
    print "  shape_check:"
    print "    type: string"
    print "    default: |"
    print "      awk '\''$2 !~ /^(here|gone)$/ {exit 1}'\'' out.txt"
    next
  }
  /^      brief: / { print; print "      checks: shape_check"; next }
  /^      command:$/ { print "      command: shape_check"; skip = 2; next }
  skip { skip--; next }
  { print }
' "$pair" > "$shared"
out="$($CHECK "$shared" 2>&1)"
assert_not "one source for both readers passes" "NOT READ" "$out"

echo
echo "case: how a step names the tool it runs"
# The runner supplies the three tool files, so a plan names one by its bare name
# and no directory in the checkout has to hold a copy for that name to resolve.
# Nothing beside the fixture is a tool file, which is the point.
[ -e "$TMP/plan-shell.cwl" ] && { echo "  FAIL a tool file sits beside the fixture"; fails=$((fails+1)); }
out="$($CHECK "$good" 2>&1)"
assert_not "a bare tool name needs no file beside the plan" "NOT READ" "$out"

pathed="$TMP/pathed.cwl"
sed 's|run: plan-shell.cwl|run: ../tools/plan-shell.cwl|' "$good" > "$pathed"
out="$($CHECK "$pathed" 2>&1)"; code=$?
[ "$code" -ne 0 ] || { echo "  FAIL exit 0 on a tool named by a path, wanted a refusal"; fails=$((fails+1)); }
assert "a tool named by a path is refused" "../tools/plan-shell.cwl" "$out"
assert "and the line says to name it bare" "bare" "$out"

echo
echo "case: a run: that is not one of the three tools"
# Anything else a `run:` names is a sub-plan, and a sub-plan is a file beside
# the plan that names it - the one thing about a `run:` that a read can settle.
: > "$TMP/1-base.cwl"
sub() { # sub <run value> - rewrites the first step's run: and nothing else
  local f="$TMP/sub.cwl"
  awk -v v="$1" '/^  make:/ { m = 1 }
                 m && /^    run: / { print "    run: " v; m = 0; next }
                 { print }' "$good" > "$f"
  printf '%s' "$f"
}
out="$($CHECK "$(sub 1-base.cwl)" 2>&1)"; code=$?
[ "$code" -eq 0 ] || { echo "  FAIL exit $code on a sub-plan beside the plan, wanted 0"; fails=$((fails+1)); }
assert_not "a sub-plan beside the plan is read" "NOT READ" "$out"

out="$($CHECK "$(sub ../elsewhere/1-base.cwl)" 2>&1)"; code=$?
[ "$code" -ne 0 ] || { echo "  FAIL exit 0 on a sub-plan that is not beside the plan, wanted a refusal"; fails=$((fails+1)); }
assert "a sub-plan resolving nowhere is refused" "NOT READ" "$out"
assert "and the line names the path"             "../elsewhere/1-base.cwl" "$out"

echo
echo "case: a plan whose texts live in files beside it"
# A brief and a criterion are execution inputs, not prose about the work, so
# they live in files beside the plan and reach their steps as wired inputs -
# exactly the channel a tier 1 command already uses. The runner sends the
# file's contents, so what the checker reads is the file, never a path.
texted="$TMP/texted.cwl"
cat > "$texted" <<'CWL'
cwlVersion: v1.2
class: Workflow
$namespaces:
  plan: https://x/plan#
requirements:
  - class: MultipleInputFeatureRequirement
label: An agent's brief and a reader's criterion, both read from files beside.
plan:issue: 7
plan:importance: 3
plan:scope: 2
plan:paths:
  - agent-brief.txt
plan:estimate: 20k
inputs:
  repo: string
  brief:
    type: string
    plan:file: write-brief.md
  shape:
    type: string
    plan:file: shape.md
  criterion:
    type: string
    plan:file: reads-criterion.md
  looked: {type: string, default: ""}
steps:
  write:
    label: agent-brief.txt is written by an agent
    run: plan-build.cwl
    in:
      repo: repo
      model: {default: a-model}
      mode: {default: project}
      checks: shape
      done_when: {default: "test -f agent-brief.txt"}
      commit: {default: "brief: recorded"}
      brief: brief
    out: [log]
  shaped:
    label: '[1] the file the agent wrote carries the brief'
    plan:tier: 1
    run: plan-shell.cwl
    in:
      repo: repo
      after: write/log
      command: shape
    out: [log]
  look:
    label: '[4] the wording reads the way it was meant to'
    plan:tier: 4
    plan:runner: the user
    plan:because: nothing can assert whether a wording is the one that was meant
    run: plan-verdict.cwl
    in:
      after: shaped/log
      verdict: looked
      name: {default: looked}
      runner: {default: the user}
      criterion: criterion
    out: [log]
outputs:
  made: {type: File, outputSource: look/log}
CWL
printf 'Write agent-brief.txt holding this brief, and nothing else.\n' > "$TMP/write-brief.md"
printf 'grep -q "this brief" agent-brief.txt\n' > "$TMP/shape.md"
printf 'open agent-brief.txt and confirm it reads as intended\n' > "$TMP/reads-criterion.md"

out="$($CHECK "$texted" 2>&1)"; code=$?
[ "$code" -eq 0 ] || { echo "  FAIL exit $code on texts wired from files beside, wanted 0"; fails=$((fails+1)); }
assert_not "a wired brief is accepted as the brief"  "dispatches an agent with no brief" "$out"
assert_not "a wired criterion is accepted too"       "names no criterion" "$out"
assert_not "and the plan as a whole is read"          "NOT READ" "$out"

mv "$TMP/write-brief.md" "$TMP/away.md"
out="$($CHECK "$texted" 2>&1)"; code=$?
[ "$code" -ne 0 ] || { echo "  FAIL exit 0 on a text input naming no file, wanted 1"; fails=$((fails+1)); }
assert "a missing file beside the plan is refused" "write-brief.md" "$out"
assert "and the line says what is wrong with it"   "not a file beside this plan" "$out"
mv "$TMP/away.md" "$TMP/write-brief.md"

# The no-counts rule reads the file the criterion lives in, because that text
# is what the runner sends and what the person reads.
printf 'open agent-brief.txt and confirm the 128 hits are all intended\n' > "$TMP/reads-criterion.md"
out="$($CHECK "$texted" 2>&1)"
assert "a stored count in a file-beside criterion is refused" "carries the count 128" "$out"
printf 'open agent-brief.txt and confirm it reads as intended\n' > "$TMP/reads-criterion.md"

# A brief wired to a name the plan never declares is a dangling wire, not a
# brief: the run would halt on an input nothing supplies.
notdeclared="$TMP/notdeclared.cwl"
sed 's/^      brief: brief$/      brief: no_such_input/' "$texted" > "$notdeclared"
out="$($CHECK "$notdeclared" 2>&1)"
assert "a brief wired to an undeclared input is refused" "no_such_input" "$out"

echo
echo "case: a FAIL verdict's findings feed a repair step"
# A verdict the agent never reads cannot be fixed, and a rerun whose done_when
# passes on the defect skips the broken step. A verdict that records findings
# beside the plan owes a repair step that runs before it, reads the file as its
# brief, and skips only once the findings are consumed.
fb="$TMP/feedback.cwl"
cat > "$fb" <<'CWL'
cwlVersion: v1.2
class: Workflow
$namespaces:
  plan: https://x/plan#
requirements:
  - class: MultipleInputFeatureRequirement
label: An agent's FAIL findings reach the repair step that owes them.
plan:issue: 8
plan:importance: 3
plan:scope: 2
plan:paths:
  - agent-brief.txt
plan:estimate: 20k
inputs:
  repo: string
  claude: {type: string, default: ""}
  brief:
    type: string
    plan:file: write-brief.md
  shape:
    type: string
    plan:file: shape.md
  repair_brief:
    type: string
    plan:file: reads-findings.md
  liked: {type: string, default: ""}
steps:
  write:
    label: agent-brief.txt is written by an agent
    run: plan-build.cwl
    in:
      repo: repo
      claude: claude
      model: {default: a-model}
      mode: {default: project}
      checks: shape
      done_when: {default: "test -f agent-brief.txt"}
      commit: {default: "brief: recorded"}
      brief: brief
    out: [log]
  shaped:
    label: '[1] the file the agent wrote carries the brief'
    plan:tier: 1
    run: plan-shell.cwl
    in:
      repo: repo
      after: write/log
      command: shape
    out: [log]
  repair:
    label: agent-brief.txt is fixed where a FAIL verdict found it wrong
    run: plan-build.cwl
    in:
      repo: repo
      after: shaped/log
      claude: claude
      model: {default: a-model}
      mode: {default: project}
      checks: shape
      done_when: {default: "test ! -f plans/reads-findings.md"}
      commit: {default: "brief: repaired on the reader's findings"}
      brief: repair_brief
    out: [log]
  reshapen:
    label: '[1] the repaired file still carries the brief'
    plan:tier: 1
    run: plan-shell.cwl
    in:
      repo: repo
      after: repair/log
      command: shape
    out: [log]
  look:
    label: '[4] the wording reads the way it was meant to'
    plan:tier: 4
    plan:runner: the user
    plan:because: nothing can assert whether a wording is the one that was meant
    run: plan-verdict.cwl
    in:
      repo: repo
      after: reshapen/log
      verdict: liked
      name: {default: liked}
      runner: {default: the user}
      criterion: {default: open agent-brief.txt and confirm it reads as intended}
      findings: {default: plans/reads-findings.md}
    out: [log]
outputs:
  made: {type: File, outputSource: look/log}
CWL
printf 'Write agent-brief.txt holding this brief, and nothing else.\n' > "$TMP/write-brief.md"
printf 'grep -q "this brief" agent-brief.txt\n' > "$TMP/shape.md"

# No reads-findings.md sits beside the fixture: a FAIL verdict writes it, so a
# plan whose findings file is not there yet is one no run has refused.
out="$($CHECK "$fb" 2>&1)"; code=$?
[ "$code" -eq 0 ] || { echo "  FAIL exit $code on findings feeding a repair, wanted 0"; fails=$((fails+1)); }
assert_not "a findings file no FAIL has written yet is allowed beside the plan" "NOT READ" "$out"

fbk() { # fbk <sed-expression> - the feedback plan with one thing broken
  local f="$TMP/fbk.cwl"
  sed "$1" "$fb" > "$f"
  printf '%s' "$f"
}

out="$($CHECK "$(fbk 's|findings: {default: plans/reads-findings.md}|findings: {default: plans/gone.md}|')" 2>&1)"
assert "a findings path no text input carries is refused" "gone.md" "$out"
assert "and the line says what is missing" "no text input beside this plan carries that file" "$out"

out="$($CHECK "$(fbk 's/^      brief: repair_brief$/      brief: brief/')" 2>&1)"
assert "a findings input no agent step reads as its brief is refused" "no agent step runs on repair_brief as its brief" "$out"

out="$($CHECK "$(fbk 's|done_when: {default: "test ! -f plans/reads-findings.md"}|done_when: {default: "test -f agent-brief.txt"}|')" 2>&1)"
assert "a repair whose done_when passes on the defect is refused" "passes while the findings sit unconsumed" "$out"
assert "and the line names what to write instead" "test ! -f plans/reads-findings.md" "$out"

out="$($CHECK "$(sed '/run: plan-verdict.cwl/,/out:/ s/^      repo: repo$//' "$fb" > "$TMP/fbk.cwl"; printf '%s' "$TMP/fbk.cwl")" 2>&1)"
assert "a verdict recording findings without the repo is refused" "wires no repo" "$out"

out="$($CHECK "$(fbk 's/after: reshapen\/log/after: shaped\/log/')" 2>&1)"
assert "a verdict waiting above its own repair is refused" "never runs before it" "$out"

echo
echo "case: the band counts characters and reads the ceiling from the environment"
# Padded copies of the passing plan, built by the same interpreter the checker
# runs under, so the counts the assertions ride on are exact.
"$PLAN_PY" -c '
import sys
src = open(sys.argv[1]).read()
def pad(target, ch):
    n = target - len(src) - 1  # the leading space on the comment line
    assert n > 0, "fixture is longer than the target"
    return src + "# " + ch * n + "\n"
open(sys.argv[2], "w").write(pad(int(sys.argv[4]), sys.argv[3]))
' "$good" "$TMP/ascii.cwl" x 2600
"$PLAN_PY" -c '
import sys
src = open(sys.argv[1]).read()
n = 2900 - len(src) - 1
assert n > 300, "fixture is longer than the target"
open(sys.argv[2], "w").write(src + "# " + "x" * (n - 300) + "\u00e1" * 300 + "\n")
' "$good" "$TMP/multi.cwl"

out="$($CHECK "$TMP/ascii.cwl" 2>&1)"
assert_not "a plan inside the default band passes" "working ceiling" "$out"

out="$(PLAN_MAX_CHARS=2000 $CHECK "$TMP/ascii.cwl" 2>&1)"
assert "a lower ceiling from the environment is enforced" "over the 2000 working ceiling" "$out"

# 2900 characters of which 300 are two bytes each: 3200 bytes, 2900 characters.
# A byte counter refuses it; a character counter does not.
out="$($CHECK "$TMP/multi.cwl" 2>&1)"
assert_not "the band counts characters, never bytes" "working ceiling" "$out"

echo
echo "case: an environment ceiling nobody can read"
out="$(PLAN_MAX_CHARS=plenty $CHECK "$good" 2>&1)"
assert "a value that is no integer is refused" "PLAN_MAX_CHARS" "$out"

done_ test-check-plan.sh
