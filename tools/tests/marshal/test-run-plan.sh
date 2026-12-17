#!/usr/bin/env bash
# Gates marshal run-plan: what it refuses to start, and what a halt and a resume
# leave behind. The plan it runs is real and so is the repository, because the
# whole claim being tested is that a run ends in a commit nobody reported.
eval "$(marshal paths)"
. "$MARSHAL_LIB_DIR/assert-lib.sh"
. "$MARSHAL_LIB_DIR/plan-lib.sh"
find_cwltool test-run-plan.sh || exit 2
MARSHAL="$(command -v marshal)"   # absolute: cases below replace PATH
MARSHAL_DIR="$(cd "$MARSHAL_SCRIPTS/.." && pwd)"
RUN="$MARSHAL run-plan"
TOOLS="$MARSHAL_DIR/tools"
TOOLS_P="$(cd -P "$TOOLS" && pwd -P)"

repo="$TMP/repo"
mkdir -p "$repo/plans"
git -C "$repo" init -q
git -C "$repo" config user.email t@example.com
git -C "$repo" config user.name Test
git -C "$repo" config commit.gpgsign false
printf 'author_name = Plan Runner\nauthor_email = plan@example.invalid\n' > "$repo/plan.conf"
printf 'seed\n' > "$repo/seed.txt"
git -C "$repo" add seed.txt plan.conf
git -C "$repo" commit -qm seed || { echo "FAIL: could not seed the test repository"; exit 2; }

cat > "$repo/plans/1-demo.cwl" <<'CWL'
cwlVersion: v1.2
class: Workflow
$namespaces:
  plan: https://x/plan#
# one plan, three steps, one verdict a person owes
label: Write one file, assert its exact contents, then wait on a person.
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

run_dir="$TMP/run"

# The cases below that reach the work commit in a repository, so each one gets a
# fresh clone, and the seeded repository stays as the later cases expect it.
fresh() { # fresh <name>
  git clone -q "$repo" "$TMP/$1"; mkdir -p "$TMP/$1/plans"
  cp "$repo/plans/1-demo.cwl" "$TMP/$1/plans/"
}

echo "case: a bare tool name with no tools dir named"
# --tools-dir / PLAN_TOOLS_DIR default to the package's own tools/, so a plan
# that names its tools bare runs with nothing named. No repository holds a copy.
[ -e "$repo/tools" ] && { echo "  FAIL the fixture repository holds a tools/"; fails=$((fails+1)); }
fresh c1
out="$(cd "$TMP/c1" && env -u PLAN_TOOLS_DIR PLAN_RUN_DIR="$TMP/rdflt" $RUN plans/1-demo.cwl 2>&1)"; code=$?
[ "$code" -ne 0 ] || { echo "  FAIL exit 0, wanted the halt a person owes"; fails=$((fails+1)); }
assert     "the package's own tools run the plan"   "open made.txt" "$out"
assert_not "and the refusal about a tools dir is gone" "--tools-dir" "$out"
assert_not "and no AGENTS.md is asked for"          "AGENTS.md" "$out"
assert "the resolved copy points into the package"  "$MARSHAL_DIR/tools/plan-shell.cwl" "$(cat "$TMP"/rdflt/resolved/1-demo.cwl 2>/dev/null)"

echo
echo "case: a tools dir the command line or the environment names"
empty="$TMP/no-tools"; mkdir -p "$empty"
out="$(cd "$repo" && env -u PLAN_TOOLS_DIR PLAN_RUN_DIR="$TMP/rt1" $RUN --tools-dir "$empty" plans/1-demo.cwl 2>&1)"; code=$?
[ "$code" -eq 1 ] || { echo "  FAIL exit $code on a tools dir holding nothing, wanted 1"; fails=$((fails+1)); }
assert     "a tools dir without the file is refused" "plan-shell.cwl" "$out"
assert     "and the dir it looked in is named"       "$empty" "$out"
assert_not "and nothing was dispatched"              "completed success" "$out"
out="$(cd "$repo" && PLAN_TOOLS_DIR="$empty" PLAN_RUN_DIR="$TMP/rt2" $RUN plans/1-demo.cwl 2>&1)"; code=$?
[ "$code" -eq 1 ] || { echo "  FAIL exit $code with PLAN_TOOLS_DIR on an empty dir, wanted 1"; fails=$((fails+1)); }
assert     "the environment form is read too"        "$empty" "$out"
fresh c3
out="$(cd "$TMP/c3" && PLAN_TOOLS_DIR="$empty" PLAN_RUN_DIR="$TMP/rt3" $RUN --tools-dir "$TOOLS" plans/1-demo.cwl 2>&1)"; code=$?
assert     "the command line wins over the environment" "open made.txt" "$out"
fresh c4
out="$(cd "$TMP/c4" && PLAN_TOOLS_DIR="$TOOLS" PLAN_RUN_DIR="$TMP/rt4" $RUN plans/1-demo.cwl 2>&1)"; code=$?
assert     "a good PLAN_TOOLS_DIR runs the plan"     "open made.txt" "$out"

echo
echo "case: the run dir the command line or the environment names"
fresh c5
out="$(cd "$TMP/c5" && PLAN_RUN_DIR="$TMP/rd-env" $RUN --run-dir "$TMP/rd-cli" plans/1-demo.cwl 2>&1)"
[ -f "$TMP/rd-cli/base" ] || { echo "  FAIL --run-dir wrote no record"; fails=$((fails+1)); }
[ -e "$TMP/rd-env" ] && { echo "  FAIL the environment beat the command line"; fails=$((fails+1)); }
assert     "the run record sits in --run-dir"        "$TMP/rd-cli" "$out"

echo
echo "case: every switch answers --help"
out="$($RUN --help 2>&1)"; code=$?
[ "$code" -eq 0 ] || { echo "  FAIL --help exited $code, wanted 0"; fails=$((fails+1)); }
for w in --tools-dir PLAN_TOOLS_DIR --run-dir PLAN_RUN_DIR --cwltool CWLTOOL --claude PLAN_CLAUDE; do
  assert "--help names $w" "$w" "$out"
done
out="$($RUN 2>&1)"; code=$?
[ "$code" -eq 2 ] || { echo "  FAIL no plan exited $code, wanted 2"; fails=$((fails+1)); }
out="$($RUN "$TMP/no-such-plan.cwl" 2>&1)"; code=$?
[ "$code" -eq 2 ] || { echo "  FAIL an unreadable plan exited $code, wanted 2"; fails=$((fails+1)); }

echo
echo "case: what it refuses to start"
printf 'cwlVersion: v1.2\nclass: Workflow\nlabel: x\nsteps: {}\noutputs: {}\n' > "$repo/plans/9-bad.cwl"
out="$(cd "$repo" && PLAN_RUN_DIR="$run_dir" $RUN plans/9-bad.cwl 2>&1)"; code=$?
[ "$code" -eq 1 ] || { echo "  FAIL exit $code, wanted 1"; fails=$((fails+1)); }
assert     "a plan the rules refuse is not run"  "NOT READ" "$out"
assert_not "and nothing was dispatched"          "completed success" "$out"
rm -f "$repo/plans/9-bad.cwl"

printf 'dirt\n' >> "$repo/seed.txt"
out="$(cd "$repo" && PLAN_RUN_DIR="$run_dir" $RUN plans/1-demo.cwl 2>&1)"; code=$?
[ "$code" -eq 1 ] || { echo "  FAIL exit $code on a dirty tree, wanted 1"; fails=$((fails+1)); }
assert "an uncommitted change stops it" "uncommitted" "$out"
git -C "$repo" checkout -q -- seed.txt

echo
echo "case: a run that reaches a check a person owes"
# The repository holds no tools/ at all, and every step names its tool bare:
# what a bare name resolves to comes from the package's own tools/ directory,
# the default of --tools-dir. Nothing
# in this repository is a copy of one.
[ -e "$repo/tools" ] && { echo "  FAIL the fixture repository holds a tools/"; fails=$((fails+1)); }
before="$(git -C "$repo" rev-list --count HEAD)"
out="$(cd "$repo" && PLAN_RUN_DIR="$run_dir" $RUN plans/1-demo.cwl 2>&1)"; code=$?
[ "$code" -ne 0 ] || { echo "  FAIL exit 0, wanted a halt"; fails=$((fails+1)); }
assert "the halt names the criterion"     "open made.txt" "$out"
assert "and says how to answer it"        "--looked pass" "$out"
after="$(git -C "$repo" rev-list --count HEAD)"
[ "$after" -eq $((before + 1)) ] || { echo "  FAIL $before -> $after commits, wanted one more"; fails=$((fails+1)); }
[ -f "$repo/made.txt" ] || { echo "  FAIL made.txt was not written"; fails=$((fails+1)); }

# The plan the runner hands cwltool is a resolved copy under the run dir: every
# bare name rewritten to an absolute path, comments intact, nothing staged as
# a symlink and no tool copied into the repository.
resolved="$run_dir/resolved/1-demo.cwl"
[ -f "$resolved" ] && echo "  ok   the resolved copy sits under the run dir" \
  || { echo "  FAIL no resolved copy under the run dir"; fails=$((fails+1)); }
assert "the resolved copy keeps the plan's comments" "# one plan, three steps" "$(cat "$resolved" 2>/dev/null)"
assert "the bare tool name is resolved absolutely"   "$TOOLS_P/plan-shell.cwl" "$(cat "$resolved" 2>/dev/null)"
links="$(find "$run_dir" -type l -name '*.cwl' 2>/dev/null)"
[ -z "$links" ] && echo "  ok   no tool was staged as a symlink" \
  || { echo "  FAIL symlinked cwl under the run dir: $links"; fails=$((fails+1)); }

echo
echo "case: the same command once the person has answered"
out="$(cd "$repo" && PLAN_RUN_DIR="$run_dir" $RUN plans/1-demo.cwl --looked pass 2>&1)"; code=$?
[ "$code" -eq 0 ] || { echo "  FAIL exit $code, wanted 0"; fails=$((fails+1)); }
assert "the step that had run says so"    "already done, skipped" "$out"
assert "and the person's answer is kept"  "the user: pass" "$out"
again="$(git -C "$repo" rev-list --count HEAD)"
[ "$again" -eq "$after" ] || { echo "  FAIL the resume committed again ($after -> $again)"; fails=$((fails+1)); }

echo
echo "case: the plan file moved under a run that had started"
# A feature branch carries the plan it was cut with, so an edit landing later
# leaves two plans for one issue. The run answers to the one it started with.
# The run dir is named by --run-dir here, against a PLAN_RUN_DIR pointing
# somewhere else, because the command line wins.
cp "$repo/plans/1-demo.cwl" "$repo/plans/2-pinned.cwl"
pin_dir="$TMP/pinned"
out="$(cd "$repo" && PLAN_RUN_DIR="$TMP/wrongpin" $RUN plans/2-pinned.cwl --run-dir "$pin_dir" --looked pass 2>&1)"; code=$?
[ "$code" -eq 0 ] || { echo "  FAIL exit $code on the first run, wanted 0"; fails=$((fails+1)); }
printf '\n# a step the planning lane added after the work started\n' >> "$repo/plans/2-pinned.cwl"
out="$(cd "$repo" && PLAN_RUN_DIR="$TMP/wrongpin" $RUN plans/2-pinned.cwl --run-dir "$pin_dir" --looked pass 2>&1)"; code=$?
[ "$code" -eq 1 ] || { echo "  FAIL exit $code on the edited plan, wanted 1"; fails=$((fails+1)); }
assert "it says the plan moved"       "the plan has changed" "$out"
assert "and names the run dir the command line picked" "$pin_dir" "$out"
assert_not "not the one the environment named" "$TMP/wrongpin" "$out"
rm -rf "$pin_dir"
out="$(cd "$repo" && PLAN_RUN_DIR="$TMP/wrongpin" $RUN plans/2-pinned.cwl --run-dir "$pin_dir" --looked pass 2>&1)"; code=$?
[ "$code" -eq 0 ] || { echo "  FAIL exit $code after starting over, wanted 0"; fails=$((fails+1)); }
rm -f "$repo/plans/2-pinned.cwl"

echo
echo "case: the tree moved off the commit the run started from"
git -C "$repo" reset -q --hard "$(cat "$run_dir/base")"
git -C "$repo" commit -q --amend -m reseeded
out="$(cd "$repo" && PLAN_RUN_DIR="$run_dir" $RUN plans/1-demo.cwl --looked pass 2>&1)"; code=$?
[ "$code" -eq 1 ] || { echo "  FAIL exit $code, wanted 1"; fails=$((fails+1)); }
assert "it refuses rather than resuming onto it" "moved" "$out"

echo
echo "case: a repository that still tracks the tool files"
# The copy this skill used to write into every repository. A tracked copy goes
# stale in silence and nothing enumerates the repositories holding one, so a run
# that finds one names the file and the command that untracks it rather than
# reading it.
old="$TMP/oldcopy"
mkdir -p "$old/plans" "$old/tools"
git -C "$old" init -q
cp "$repo/plan.conf" "$old/plan.conf"
cp "$TOOLS/plan-shell.cwl" "$old/tools/plan-shell.cwl"
printf 'seed\n' > "$old/seed.txt"
git -C "$old" add -A
git -C "$old" -c user.name=S -c user.email=s@example.com -c commit.gpgsign=false commit -qm 'seed, with the old tool copy'
cp "$repo/plans/1-demo.cwl" "$old/plans/"
out="$(cd "$old" && PLAN_RUN_DIR="$TMP/rold" $RUN plans/1-demo.cwl --looked pass 2>&1)"; code=$?
[ "$code" -eq 1 ] || { echo "  FAIL exit $code with the tool files tracked, wanted 1"; fails=$((fails+1)); }
assert     "it names the tracked copy"        "tools/plan-shell.cwl" "$out"
assert     "and the command that untracks it" "git rm" "$out"
assert_not "and dispatched nothing"           "completed success" "$out"

echo
echo "case: a repository with a tools/ directory of its own"
# The refusal above is on the three files this skill used to write, tracked, and
# never on a directory called tools/: a repository may keep one that has nothing
# to do with this skill, and an untracked file is not a copy git carries.
own="$TMP/owntools"
mkdir -p "$own/plans" "$own/tools"
git -C "$own" init -q
git -C "$own" config user.email t@example.com
git -C "$own" config user.name Test
git -C "$own" config commit.gpgsign false
cp "$repo/plan.conf" "$own/plan.conf"
printf 'seed\n' > "$own/seed.txt"
git -C "$own" add seed.txt plan.conf
git -C "$own" commit -qm seed
printf 'nothing to do with this skill\n' > "$own/tools/plan-shell.cwl"
cp "$repo/plans/1-demo.cwl" "$own/plans/"
out="$(cd "$own" && PLAN_RUN_DIR="$TMP/rown" $RUN plans/1-demo.cwl --looked pass 2>&1)"; code=$?
[ "$code" -eq 0 ] || { echo "  FAIL exit $code with an untracked tools/, wanted 0"; fails=$((fails+1)); }
assert_not "an untracked file is not the copy the run refuses over" "git rm" "$out"
[ -f "$own/made.txt" ] || { echo "  FAIL the run never reached the work"; fails=$((fails+1)); }

echo
echo "case: an agent step gets the binary only if the plan declares it"
# run-plan forwards --claude and --home for inputs the plan declares, so the
# two lines plan-file.md tells an author to write are what make the step run.
stub="$TMP/stub-claude"
printf '#!/usr/bin/env bash\nprintf %%s "${USER:-unset}" > "$PWD/agent-ran"\nexit 0\n' > "$stub"
chmod +x "$stub"
agent_plan="$MARSHAL_DIR/examples/agent-step/plans/4-translate.cwl"

# The example's verdict records its FAIL findings beside the plan, and the
# runner refuses a repository that would commit them - so the fixture ignores
# the file before it runs the plan.
printf 'plans/reads-findings.md\n' > "$repo/.gitignore"
git -C "$repo" add .gitignore
git -C "$repo" commit -qm 'ignore the findings file the example verdict records'

# cwltool echoes the tool's whole script into the log, and that script contains
# the refusal text - so the step's own status is the only reading that separates
# a refusal from a run, and the marker is what says the binary was reached.
cp "$agent_plan" "$repo/plans/4-agent.cwl"
# The plan's brief and criterion live in files beside it, and the run reads
# them from the plan's own directory.
cp "$MARSHAL_DIR/examples/agent-step/plans/write-brief.md" "$repo/plans/"
cp "$MARSHAL_DIR/examples/agent-step/plans/reads-criterion.md" "$repo/plans/"
rm -f "$repo/agent-ran"
out="$(cd "$repo" && PLAN_CLAUDE="$stub" PLAN_RUN_DIR="$TMP/r4" $RUN plans/4-agent.cwl 2>&1)"
assert "the shipped example's agent step runs" "[step write] completed success" "$out"
[ -f "$repo/agent-ran" ] || { echo "  FAIL the binary was never reached"; fails=$((fails+1)); }
# The runner strips the environment down to PATH, so an agent reading a keychain
# login finds none: with USER absent the real binary answers `loggedIn: false`,
# measured. Nothing else in the environment substitutes for it.
assert_not "the agent is given a USER to look itself up by" "unset" "$(cat "$repo/agent-ran")"

# The same agent step in a plan that declares neither input - the one shape the
# skill warns against, and the only difference between this run and the one above.
cat > "$repo/plans/5-undeclared.cwl" <<'CWL'
cwlVersion: v1.2
class: Workflow
$namespaces:
  plan: https://x/plan#
label: An agent step in a plan that declares neither claude nor home.
plan:issue: 5
plan:importance: 1
plan:scope: 1
plan:paths:
  - bin/pozdrav
plan:estimate: 10k
inputs:
  repo: string
  greets:
    type: string
    default: "bin/pozdrav"
steps:
  write:
    label: bin/pozdrav is written by an agent
    run: plan-build.cwl
    in:
      repo: repo
      model: {default: a-pinned-model}
      checks: greets
      done_when: {default: "git ls-files --error-unmatch bin/pozdrav"}
      commit: {default: "pozdrav: greet in Slovak"}
      brief:
        default: |
          Write bin/pozdrav, an executable bash script taking one optional
          argument and greeting that person in Slovak, and chmod +x it. Match
          the style of bin/greet, which is already in this repository.
    out: [log]
  runs:
    label: '[1] bin/pozdrav exits 0'
    plan:tier: 1
    run: plan-shell.cwl
    in:
      repo: repo
      after: write/log
      command: greets
    out: [log]
outputs:
  made: {type: File, outputSource: runs/log}
CWL
# The marker the run above left is committed, because the step commits what it
# finds; clearing it is a commit too, and the next run refuses a dirty tree.
git -C "$repo" rm -q agent-ran
git -C "$repo" commit -qm 'drop the marker the first agent run committed'
out="$(cd "$repo" && PLAN_CLAUDE="$stub" PLAN_RUN_DIR="$TMP/r5" $RUN plans/5-undeclared.cwl 2>&1)"
assert "the same step without them refuses" "[step write] completed permanentFail" "$out"
[ -f "$repo/agent-ran" ] && { echo "  FAIL it reached the binary anyway"; fails=$((fails+1)); }
# The agent step's `git add -A` committed the plan beside the marker, so the
# fixture leaves by git rm and a commit; the undeclared twin was never run and
# leaves by rm. The tree has to end clean, because the next case runs in it.
git -C "$repo" rm -q plans/4-agent.cwl 2>/dev/null || rm -f "$repo/plans/4-agent.cwl"
rm -f "$repo/plans/5-undeclared.cwl" "$repo/plans/write-brief.md" "$repo/plans/reads-criterion.md"
git -C "$repo" commit -aqm 'drop the agent fixtures' 2>/dev/null || true

echo
echo "case: a plan whose texts live in files beside it"
# A brief and a criterion are execution inputs rather than prose, so they live
# in files beside the plan and the runner sends their contents - the agent and
# the person read text, never a path. The stub records the prompt it is handed,
# so what lands in agent-brief.txt is what the runner substituted.
cat > "$repo/plans/6-texts.cwl" <<'CWL'
cwlVersion: v1.2
class: Workflow
$namespaces:
  plan: https://x/plan#
requirements:
  - class: MultipleInputFeatureRequirement
label: An agent's brief and a reader's criterion, read from files beside the plan.
plan:issue: 6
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
  criterion:
    type: string
    plan:file: reads-criterion.md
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
  look:
    label: '[4] the wording reads the way it was meant to'
    plan:tier: 4
    plan:runner: the user
    plan:because: nothing can assert whether a wording is the one that was meant
    run: plan-verdict.cwl
    in:
      after: shaped/log
      verdict: liked
      name: {default: liked}
      runner: {default: the user}
      criterion: criterion
    out: [log]
outputs:
  made: {type: File, outputSource: look/log}
CWL
printf 'Write agent-brief.txt holding the one phrase brief-text-lands.\n' > "$repo/plans/write-brief.md"
printf 'grep -q brief-text-lands agent-brief.txt\n' > "$repo/plans/shape.md"
printf 'open agent-brief.txt and confirm the wording reads as meant-text\n' > "$repo/plans/reads-criterion.md"

tstub="$TMP/stub-texts"
cat > "$tstub" <<'STUB'
#!/usr/bin/env bash
for a in "$@"; do last="$a"; done
printf '%s' "$last" > "$PWD/agent-brief.txt"
exit 0
STUB
chmod +x "$tstub"
out="$(cd "$repo" && PLAN_CLAUDE="$tstub" PLAN_RUN_DIR="$TMP/r6" $RUN plans/6-texts.cwl 2>&1)"; code=$?
[ "$code" -ne 0 ] || { echo "  FAIL exit 0, wanted a halt"; fails=$((fails+1)); }
assert "the halt carries the criterion file's text, not its path" "meant-text" "$out"
assert "and how to answer it"                                 "--liked pass" "$out"
assert "the agent received the brief file's contents"  "brief-text-lands" "$(cat "$repo/agent-brief.txt" 2>/dev/null)"
assert_not "and never the file's path" "write-brief.md" "$(cat "$repo/agent-brief.txt" 2>/dev/null)"

out="$(cd "$repo" && PLAN_CLAUDE="$tstub" PLAN_RUN_DIR="$TMP/r6" $RUN plans/6-texts.cwl --liked pass 2>&1)"; code=$?
[ "$code" -eq 0 ] || { echo "  FAIL exit $code once answered, wanted 0"; fails=$((fails+1)); }
assert "the resumed run keeps the person's answer" "the user: pass" "$out"

# A text input naming no file is refused at the read, before anything runs.
sed 's/plan:file: shape.md/plan:file: missing.md/' "$repo/plans/6-texts.cwl" > "$repo/plans/7-gone.cwl"
printf 'gone\n' > "$repo/plans/gone.txt"
git -C "$repo" add -A
git -C "$repo" commit -qm 'add the texts-beside fixtures'
out="$(cd "$repo" && PLAN_CLAUDE="$tstub" PLAN_RUN_DIR="$TMP/r7" $RUN plans/7-gone.cwl 2>&1)"; code=$?
[ "$code" -eq 1 ] || { echo "  FAIL exit $code on a text naming no file, wanted 1"; fails=$((fails+1)); }
assert "the refusal names the file"          "missing.md" "$out"
assert "and says what is wrong with it"      "not a file beside" "$out"
assert_not "and dispatched nothing"          "completed success" "$out"
git -C "$repo" rm -q plans/6-texts.cwl plans/7-gone.cwl 2>/dev/null || rm -f "$repo/plans/6-texts.cwl" "$repo/plans/7-gone.cwl"
git -C "$repo" commit -qm 'drop the texts-beside fixtures' 2>/dev/null || true

echo
echo "case: a FAIL verdict's findings drive the repair step they judge"
# The verdict tool records a FAIL's findings beside the plan, the next run
# carries them in as the repair step's brief, and the verdict's own step
# consumes the file - so a defect a person found is fixed by the agent that
# made it, rather than recorded and skipped.
feed="$TMP/feed"
mkdir -p "$feed/plans"
git -C "$feed" init -q
git -C "$feed" config user.email t@example.com
git -C "$feed" config user.name Test
git -C "$feed" config commit.gpgsign false
cp "$repo/plan.conf" "$feed/plan.conf"
printf 'seed\n' > "$feed/seed.txt"
git -C "$feed" add seed.txt plan.conf
git -C "$feed" commit -qm seed
cat > "$feed/plans/8-feedback.cwl" <<'CWL'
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
printf 'Write agent-brief.txt holding this brief, and nothing else.\n' > "$feed/plans/write-brief.md"
printf 'grep -q "this brief" agent-brief.txt\n' > "$feed/plans/shape.md"

wstub="$TMP/stub-write"
printf '#!/usr/bin/env bash\nprintf "this brief\\n" > agent-brief.txt\nexit 0\n' > "$wstub"
chmod +x "$wstub"
rstub="$TMP/stub-repair"
cat > "$rstub" <<'STUB'
#!/usr/bin/env bash
for a in "$@"; do last="$a"; done
printf '%s' "$last" > "$PWD/repair-prompt.txt"
exit 0
STUB
chmod +x "$rstub"

out="$(cd "$feed" && PLAN_CLAUDE="$wstub" PLAN_RUN_DIR="$TMP/rf" $RUN plans/8-feedback.cwl 2>&1)"; code=$?
[ "$code" -eq 1 ] || { echo "  FAIL exit $code with the findings file unignored, wanted 1"; fails=$((fails+1)); }
assert "a findings file nothing ignores is refused" ".gitignore" "$out"
assert "and the refusal names it" "plans/reads-findings.md" "$out"

printf '*.plan-run/\nplans/reads-findings.md\n' > "$feed/.gitignore"
git -C "$feed" add .gitignore
git -C "$feed" commit -qm 'ignore the run record and the findings file'

out="$(cd "$feed" && PLAN_CLAUDE="$wstub" PLAN_RUN_DIR="$TMP/rf" $RUN plans/8-feedback.cwl 2>&1)"; code=$?
[ "$code" -ne 0 ] || { echo "  FAIL exit 0, wanted a halt"; fails=$((fails+1)); }
assert "the run halts waiting on the person" "--liked pass" "$out"

out="$(cd "$feed" && PLAN_CLAUDE="$wstub" PLAN_RUN_DIR="$TMP/rf" $RUN plans/8-feedback.cwl --liked "the wording is wrong" 2>&1)"; code=$?
[ "$code" -ne 0 ] || { echo "  FAIL exit 0 on a FAIL verdict, wanted a refusal"; fails=$((fails+1)); }
assert "the verdict is refused with its findings" "REFUSED by the user: the wording is wrong" "$out"
assert "and the findings are recorded beside the plan" "findings recorded in plans/reads-findings.md" "$out"
assert "the findings file holds the refusal verbatim" "the wording is wrong" "$(cat "$feed/plans/reads-findings.md")"

out="$(cd "$feed" && PLAN_CLAUDE="$rstub" PLAN_RUN_DIR="$TMP/rf" $RUN plans/8-feedback.cwl 2>&1)"; code=$?
[ "$code" -ne 0 ] || { echo "  FAIL exit 0, wanted a halt after the repair"; fails=$((fails+1)); }
assert "the repair step runs on the rerun" "[step repair] completed success" "$out"
assert "on the findings as its brief, never a path" "the wording is wrong" "$(cat "$feed/repair-prompt.txt" 2>/dev/null)"
[ -f "$feed/plans/reads-findings.md" ] && { echo "  FAIL the verdict left the findings unconsumed"; fails=$((fails+1)); }

out="$(cd "$feed" && PLAN_CLAUDE="$rstub" PLAN_RUN_DIR="$TMP/rf" $RUN plans/8-feedback.cwl --liked pass 2>&1)"; code=$?
[ "$code" -eq 0 ] || { echo "  FAIL exit $code once answered, wanted 0"; fails=$((fails+1)); }
assert "the repair skips once the findings are consumed" "already done, skipped" "$out"

echo
echo "case: a repository with no commit yet"
# The dirty check passes untracked files, so an unborn branch reaches the line
# that records the base - where `git rev-parse HEAD` prints the string HEAD.
unborn="$TMP/unborn"
mkdir -p "$unborn/plans"
git -C "$unborn" init -q
cp "$repo/plan.conf" "$unborn/plan.conf"
cp "$repo/plans/1-demo.cwl" "$unborn/plans/"
out="$(cd "$unborn" && PLAN_RUN_DIR="$TMP/r3" $RUN plans/1-demo.cwl 2>&1)"; code=$?
[ "$code" -eq 1 ] || { echo "  FAIL exit $code, wanted 1"; fails=$((fails+1)); }
assert "it says there is no commit to start from" "no commit" "$out"
assert_not "and records no base" "HEAD" "$(cat "$TMP/r3/base" 2>/dev/null)"

echo
echo "case: no runner on the machine"
out="$(cd "$repo" && env -u CWLTOOL PATH=/usr/bin:/bin "$MARSHAL" run-plan --run-dir "$TMP/r2" plans/1-demo.cwl 2>&1)"; code=$?
[ "$code" -eq 2 ] || { echo "  FAIL exit $code, wanted 2"; fails=$((fails+1)); }
assert "it names what is missing" "no cwltool" "$out"
assert "and the install that supplies it" "agentic-skills-tools[marshal]" "$out"
assert_not "and no installer of its own is named" "install-runner" "$out"
out="$(cd "$repo" && CWLTOOL=/nonexistent/cwltool PATH=/usr/bin:/bin "$MARSHAL" run-plan --cwltool /nonexistent/cwltool --run-dir "$TMP/r2" plans/1-demo.cwl 2>&1)"; code=$?
[ "$code" -eq 2 ] || { echo "  FAIL exit $code on a --cwltool naming nothing, wanted 2"; fails=$((fails+1)); }

echo
echo "case: the environment has no ruamel.yaml"
# -S skips site, so site-packages - where the environment holds ruamel.yaml -
# is out of reach. Only the package itself is put back on the path.
onlypkg="$TMP/onlypkg"; mkdir -p "$onlypkg"; ln -s "$MARSHAL_DIR/.." "$onlypkg/agentic_skills_tools"
out="$(cd "$repo" && PYTHONPATH="$onlypkg" python3 -S -m agentic_skills_tools.marshal.run_plan plans/1-demo.cwl 2>&1)"; code=$?
[ "$code" -eq 1 ] || { echo "  FAIL exit $code without ruamel.yaml, wanted 1"; fails=$((fails+1)); }
assert "one clean line names the install" "agentic-skills-tools[marshal]" "$out"
assert_not "and no traceback is shown" "Traceback" "$out"

echo
echo "case: what the closing block reports"
# The block is what a reader ticks a box from, so it has to pair each commit
# with the step that made it. A step that runs without committing carries the
# HEAD it inherited, and reporting that pair ticks a box no commit backs.
blk="$TMP/blockrepo"
mkdir -p "$blk/plans"
git -C "$blk" init -q
git -C "$blk" config user.email t@example.com
git -C "$blk" config user.name Test
git -C "$blk" config commit.gpgsign false
cp "$repo/plan.conf" "$blk/plan.conf"
printf 'seed\n' > "$blk/seed.txt"
git -C "$blk" add seed.txt plan.conf
git -C "$blk" commit -qm seed
cat > "$blk/plans/3-block.cwl" <<'CWL'
cwlVersion: v1.2
class: Workflow
$namespaces:
  plan: https://x/plan#
label: Two steps that commit, with two checks between them that commit nothing.
plan:issue: 3
plan:importance: 3
plan:scope: 1
plan:paths:
  - alpha.txt
  - omega.txt
plan:estimate: 5k
inputs:
  repo: string
steps:
  alpha:
    label: alpha.txt exists and is committed
    run: plan-shell.cwl
    in:
      repo: repo
      done_when: {default: "git ls-files --error-unmatch alpha.txt"}
      command:
        default: |
          printf 'a\n' > alpha.txt
          git add alpha.txt
          git commit -qm 'add alpha.txt'
    out: [log]
  checkaa:
    label: '[1] alpha.txt reads exactly "a"'
    plan:tier: 1
    run: plan-shell.cwl
    in:
      repo: repo
      after: alpha/log
      command:
        default: |
          test "$(cat alpha.txt)" = a
    out: [log]
  checkbb:
    label: '[1] alpha.txt is tracked by the index'
    plan:tier: 1
    run: plan-shell.cwl
    in:
      repo: repo
      after: checkaa/log
      command:
        default: |
          git ls-files --error-unmatch alpha.txt
    out: [log]
  omega:
    label: omega.txt exists and is committed
    run: plan-shell.cwl
    in:
      repo: repo
      after: checkbb/log
      done_when: {default: "git ls-files --error-unmatch omega.txt"}
      command:
        default: |
          printf 'o\n' > omega.txt
          git add omega.txt
          git commit -qm 'add omega.txt'
    out: [log]
outputs:
  done: {type: File, outputSource: omega/log}
CWL
out="$(cd "$blk" && PLAN_RUN_DIR="$TMP/rblk" $RUN plans/3-block.cwl 2>&1)"; code=$?
[ "$code" -eq 0 ] || { echo "  FAIL exit $code, wanted 0"; fails=$((fails+1)); }
block="$(printf '%s\n' "$out" | sed -n '/steps and the commit each left:/,$p')"
a_sha="$(git -C "$blk" log --format=%H --grep='add alpha.txt' -1)"
o_sha="$(git -C "$blk" log --format=%H --grep='add omega.txt' -1)"
assert     "a step that committed is named"          "alpha" "$block"
assert     "beside the SHA of its own commit"        "$a_sha" "$block"
assert     "the second committing step is named too" "omega" "$block"
assert     "beside the SHA of its own commit"        "$o_sha" "$block"
assert_not "a step that committed nothing is absent" "checkaa" "$block"
assert_not "and so is its same-length sibling"       "checkbb" "$block"
rows="$(printf '%s\n' "$block" | grep -c '^  ')"
[ "$rows" -eq 2 ] || { echo "  FAIL the block has $rows rows, wanted 2"; fails=$((fails+1)); }


echo
echo "case: what keys the default run dir"
# plan.cwl is a legal name once a plan lives in its unit's own folder, so the
# basename of the plan is no longer what tells two runs apart: the default run
# dir is <plan-dir>/<stem>.plan-run/, wherever the plan sits.
krepo="$TMP/keys"
mkdir -p "$krepo/plans/one" "$krepo/plans/two"
git -C "$krepo" init -q
git -C "$krepo" config user.email t@example.com
git -C "$krepo" config user.name Test
git -C "$krepo" config commit.gpgsign false
cp "$repo/plan.conf" "$krepo/plan.conf"
printf 'seed\n' > "$krepo/seed.txt"
git -C "$krepo" add seed.txt plan.conf
git -C "$krepo" commit -qm seed
cp "$repo/plans/1-demo.cwl" "$krepo/plans/one/plan.cwl"
cp "$repo/plans/1-demo.cwl" "$krepo/plans/two/plan.cwl"
out="$(cd "$krepo" && env -u PLAN_RUN_DIR $RUN plans/one/plan.cwl 2>&1)"
assert "the default run dir keys on the plan's own stem" "plans/one/plan.plan-run" "$out"
assert_not "and only on that stem" "plans/two" "$out"
out="$(cd "$krepo" && env -u PLAN_RUN_DIR $RUN plans/two/plan.cwl 2>&1)"
assert "the twin plan keys its own dir" "plans/two/plan.plan-run" "$out"

echo
echo "case: the identity a run's commits carry"
# A run's commits must not depend on whoever started it, so the repository
# declares one identity and the runner puts it in every step's environment.
# The fixture gives git no identity of its own: what it would fall back to is
# the machine's, which is the whole thing this replaces.
idr="$TMP/ident"
mkdir -p "$idr/plans"
git -C "$idr" init -q
printf 'seed\n' > "$idr/seed.txt"
git -C "$idr" add seed.txt
git -C "$idr" -c user.name=Seed -c user.email=seed@example.com -c commit.gpgsign=false commit -qm seed
cp "$repo/plans/1-demo.cwl" "$idr/plans/"

out="$(cd "$idr" && PLAN_RUN_DIR="$TMP/ri" $RUN plans/1-demo.cwl --looked pass 2>&1)"; code=$?
[ "$code" -eq 1 ] || { echo "  FAIL exit $code with no plan.conf, wanted 1"; fails=$((fails+1)); }
# git prints the worktree physically, so the path the refusal names is built the
# same way rather than from $idr, which may be the other spelling of it.
conf_path="$(cd "$idr" && git rev-parse --show-toplevel)/plan.conf"
assert "a repository declaring no identity is refused" "$conf_path" "$out"
assert "and the refusal names the first line"         "author_name = " "$out"
assert "and the second"                               "author_email = " "$out"

printf 'author_name = Plan Runner\n' > "$idr/plan.conf"
out="$(cd "$idr" && PLAN_RUN_DIR="$TMP/ri" $RUN plans/1-demo.cwl --looked pass 2>&1)"; code=$?
[ "$code" -eq 1 ] || { echo "  FAIL exit $code with half a plan.conf, wanted 1"; fails=$((fails+1)); }
assert "a file naming one of the two is refused too" "author_email = " "$out"

printf 'author_name = Plan Runner\nauthor_email = plan@example.invalid\n' > "$idr/plan.conf"
git -C "$idr" add plan.conf
git -C "$idr" -c user.name=Seed -c user.email=seed@example.com -c commit.gpgsign=false commit -qm 'declare the identity'
out="$(cd "$idr" && PLAN_RUN_DIR="$TMP/ri" $RUN plans/1-demo.cwl --looked pass 2>&1)"; code=$?
[ "$code" -eq 0 ] || { echo "  FAIL exit $code once the identity is declared, wanted 0"; fails=$((fails+1)); }
# The commit below is a plan-shell step's own `git commit`, the plan author's
# text that no tool rewrites, so it is what says the identity reached the step
# rather than only the tool that commits for an agent.
made_sha="$(git -C "$idr" log --format=%H --grep='add made.txt' -1)"
who="$(git -C "$idr" log -1 --format='%an <%ae>' "$made_sha")"
assert "a shell step's own commit carries the declared name" "Plan Runner" "$who"
assert "and the declared address"                            "plan@example.invalid" "$who"

echo
echo "case: a repository configured to sign whose plan.conf asks for nothing"
# Unsigned is the default and a plan.conf saying nothing keeps it, against a
# repository whose own config demands a signature. The key named here is never
# created, so a run that signed would not be able to commit at all.
git -C "$idr" config commit.gpgsign true
git -C "$idr" config gpg.format ssh
git -C "$idr" config user.signingkey "$idr/absent-signing.key"
cat > "$idr/plans/2-sign.cwl" <<'CWL'
cwlVersion: v1.2
class: Workflow
$namespaces:
  plan: https://x/plan#
label: One step that commits, in a repository whose config demands a signature.
plan:issue: 2
plan:importance: 1
plan:scope: 1
plan:paths:
  - signed.txt
plan:estimate: 1k
inputs:
  repo: string
steps:
  write:
    label: signed.txt exists and is committed
    run: plan-shell.cwl
    in:
      repo: repo
      done_when: {default: "git ls-files --error-unmatch signed.txt"}
      command:
        default: |
          printf 's\n' > signed.txt
          git add signed.txt
          git commit -qm 'add signed.txt'
    out: [log]
  tracked:
    label: '[1] signed.txt is tracked'
    plan:tier: 1
    run: plan-shell.cwl
    in:
      repo: repo
      after: write/log
      command: {default: "git ls-files --error-unmatch signed.txt"}
    out: [log]
outputs:
  done: {type: File, outputSource: tracked/log}
CWL
out="$(cd "$idr" && PLAN_RUN_DIR="$TMP/rs" $RUN plans/2-sign.cwl 2>&1)"; code=$?
[ "$code" -eq 0 ] || { echo "  FAIL exit $code against a signing config, wanted 0"; fails=$((fails+1)); }
sig="$(git -C "$idr" log -1 --format=%G? "$(git -C "$idr" log --format=%H --grep='add signed.txt' -1)")"
[ "$sig" = N ] || { echo "  FAIL the commit reports signature '$sig', wanted N"; fails=$((fails+1)); }

echo
echo "case: a run whose record would land in the repository"
# The default run dir sits beside the plan, and a step's `git add -A` sweeps
# whatever sits there untracked. An agent step, because `git add -A` is what
# sweeps the record in and only the agent tool runs one: it commits for an
# agent that may not run git itself.
dfl="$TMP/default"
mkdir -p "$dfl/plans"
git -C "$dfl" init -q
cp "$repo/plan.conf" "$dfl/plan.conf"
printf 'seed\n' > "$dfl/seed.txt"
printf 'plans/reads-findings.md\n' > "$dfl/.gitignore"
git -C "$dfl" add seed.txt plan.conf .gitignore
git -C "$dfl" -c user.name=Seed -c user.email=seed@example.com -c commit.gpgsign=false commit -qm seed
cp "$MARSHAL_DIR/examples/agent-step/plans/4-translate.cwl" "$dfl/plans/4-agent.cwl"
cp "$MARSHAL_DIR/examples/agent-step/plans/"*.md "$dfl/plans/"
pstub="$TMP/stub-pozdrav"
cat > "$pstub" <<'STUB'
#!/usr/bin/env bash
mkdir -p bin
printf '#!/usr/bin/env bash\necho "ahoj $1"\n' > bin/pozdrav
chmod +x bin/pozdrav
exit 0
STUB
chmod +x "$pstub"

out="$(cd "$dfl" && env -u PLAN_RUN_DIR PLAN_CLAUDE="$pstub" $RUN plans/4-agent.cwl --read_it pass 2>&1)"; code=$?
[ "$code" -eq 1 ] || { echo "  FAIL exit $code with the record untracked, wanted 1"; fails=$((fails+1)); }
assert "a repository that does not ignore the record is refused" ".gitignore" "$out"
assert "and the refusal names the default run dir" "plans/4-agent.plan-run" "$out"
[ -d "$dfl/plans/4-agent.plan-run" ] && { echo "  FAIL it made the directory it refused over"; fails=$((fails+1)); }

printf '*.plan-run/\nplans/reads-findings.md\n' > "$dfl/.gitignore"
git -C "$dfl" add .gitignore
git -C "$dfl" -c user.name=Seed -c user.email=seed@example.com -c commit.gpgsign=false commit -qm 'ignore the run record'
out="$(cd "$dfl" && env -u PLAN_RUN_DIR PLAN_CLAUDE="$pstub" $RUN plans/4-agent.cwl --read_it pass 2>&1)"; code=$?
[ "$code" -eq 0 ] || { echo "  FAIL exit $code once the record is ignored, wanted 0"; fails=$((fails+1)); }
[ -d "$dfl/plans/4-agent.plan-run" ] && echo "  ok   the record sits beside the plan" \
  || { echo "  FAIL the default run dir was not used"; fails=$((fails+1)); }
held="$(git -C "$dfl" show --stat --format= HEAD)"
assert_not "and the step's commit holds none of the record" ".plan-run" "$held"
assert     "only the work it was for"                       "bin/pozdrav" "$held"


echo
echo "case: a repository that already committed its record"
# What the defect leaves behind. Adding the ignore line does not untrack what is
# already tracked, so the remedy the refusal above names would send that reader
# in a circle: the record keeps landing in every commit until it is untracked.
trk="$TMP/tracked"
mkdir -p "$trk/plans" "$trk/plans/1-demo.plan-run"
git -C "$trk" init -q
cp "$repo/plan.conf" "$trk/plan.conf"
printf 'stale\n' > "$trk/plans/1-demo.plan-run/log"
printf 'seed\n' > "$trk/seed.txt"
git -C "$trk" add -A
git -C "$trk" -c user.name=Seed -c user.email=seed@example.com -c commit.gpgsign=false commit -qm 'seed, with the record swept in'
printf '*.plan-run/\n' > "$trk/.gitignore"
git -C "$trk" add .gitignore
git -C "$trk" -c user.name=Seed -c user.email=seed@example.com -c commit.gpgsign=false commit -qm 'ignore it afterwards'
cp "$repo/plans/1-demo.cwl" "$trk/plans/"

out="$(cd "$trk" && env -u PLAN_RUN_DIR $RUN plans/1-demo.cwl --looked pass 2>&1)"; code=$?
[ "$code" -eq 1 ] || { echo "  FAIL exit $code with the record tracked, wanted 1"; fails=$((fails+1)); }
assert "the refusal names untracking, not the ignore line" "git rm -r --cached" "$out"


echo
echo "case: a repository that asks for a signature"
# The signing settings are the repository's own, because cwltool rewrites HOME
# and a preserved one does not survive it - measured - so nothing in the
# machine's global git config reaches the job. ssh-keygen is git's own default
# signer and is on PATH, which is the one thing a job does get.
keys="$TMP/signkeys"
mkdir -p "$keys"
ssh-keygen -q -t ed25519 -N '' -C plan-runner -f "$keys/id" </dev/null
sgn="$TMP/signs"
mkdir -p "$sgn/plans"
git -C "$sgn" init -q
git -C "$sgn" config user.email t@example.com
git -C "$sgn" config user.name Test
git -C "$sgn" config gpg.format ssh
git -C "$sgn" config gpg.ssh.program ssh-keygen
git -C "$sgn" config user.signingkey "$keys/id"
# The principal is the address plan.conf declares, which is what the run commits
# as, so the signature verifies against the identity the repository named.
printf 'plan@example.invalid %s\n' "$(cat "$keys/id.pub")" > "$keys/allowed_signers"
git -C "$sgn" config gpg.ssh.allowedSignersFile "$keys/allowed_signers"
printf 'author_name = Plan Runner\nauthor_email = plan@example.invalid\nsign = yes\n' > "$sgn/plan.conf"
printf 'seed\n' > "$sgn/seed.txt"
git -C "$sgn" add seed.txt plan.conf
git -C "$sgn" -c commit.gpgsign=false commit -qm seed
cp "$repo/plans/1-demo.cwl" "$sgn/plans/"
out="$(cd "$sgn" && PLAN_RUN_DIR="$TMP/rsy" $RUN plans/1-demo.cwl --looked pass 2>&1)"; code=$?
[ "$code" -eq 0 ] || { echo "  FAIL exit $code with sign = yes, wanted 0"; fails=$((fails+1)); }
sig="$(git -C "$sgn" log -1 --format=%G? "$(git -C "$sgn" log --format=%H --grep='add made.txt' -1)")"
[ "$sig" = G ] || { echo "  FAIL the commit reports signature '$sig', wanted G"; fails=$((fails+1)); }

echo
echo "case: what a repository says about pushing"
# A push is the one thing a run does that leaves the machine, so it happens only
# where plan.conf names a remote. The remote here is a bare repository in the
# fixture: nothing in this suite reaches a network.
bare="$TMP/push-remote.git"
git init -q --bare "$bare"
psh="$TMP/push"
mkdir -p "$psh/plans"
git -C "$psh" init -q
git -C "$psh" config user.email t@example.com
git -C "$psh" config user.name Test
git -C "$psh" config commit.gpgsign false
cp "$repo/plan.conf" "$psh/plan.conf"
printf 'seed\n' > "$psh/seed.txt"
git -C "$psh" add seed.txt plan.conf
git -C "$psh" commit -qm seed
cp "$repo/plans/1-demo.cwl" "$psh/plans/"
git -C "$psh" remote add origin "$bare"
git -C "$psh" checkout -q -b feat/pushes

out="$(cd "$psh" && PLAN_RUN_DIR="$TMP/rp1" $RUN plans/1-demo.cwl --looked pass 2>&1)"; code=$?
[ "$code" -eq 0 ] || { echo "  FAIL exit $code with no push declared, wanted 0"; fails=$((fails+1)); }
[ -z "$(git -C "$bare" for-each-ref)" ] || { echo "  FAIL a repository asking for no push pushed anyway"; fails=$((fails+1)); }

printf 'author_name = Plan Runner\nauthor_email = plan@example.invalid\npush = origin\n' > "$psh/plan.conf"
git -C "$psh" add plan.conf
git -C "$psh" commit -qm 'declare the push target'
out="$(cd "$psh" && PLAN_RUN_DIR="$TMP/rp1" $RUN plans/1-demo.cwl --looked pass 2>&1)"; code=$?
[ "$code" -eq 0 ] || { echo "  FAIL exit $code with push = origin, wanted 0"; fails=$((fails+1)); }
made_sha="$(git -C "$psh" log --format=%H --grep='add made.txt' -1)"
git -C "$bare" cat-file -e "$made_sha" 2>/dev/null || { echo "  FAIL the step's commit never reached the remote"; fails=$((fails+1)); }
refs="$(git -C "$bare" for-each-ref --format='%(refname)')"
assert     "the branch the run was on is what reached it" "refs/heads/feat/pushes" "$refs"
assert_not "and the integration branch did not"           "refs/heads/main" "$refs"

echo
echo "case: a remote holding a commit the run's branch does not"
# What separates a push from a force-push. The fixture forces the remote onto an
# unrelated commit; a run that forced would drop it, and one that does not is
# rejected by the remote.
git -C "$psh" checkout -q -b diverged
printf 'theirs\n' > "$psh/theirs.txt"
git -C "$psh" add theirs.txt
git -C "$psh" commit -qm 'a commit only the remote has'
theirs="$(git -C "$psh" rev-parse HEAD)"
git -C "$psh" push -q --force "$bare" diverged:feat/pushes
git -C "$psh" checkout -q feat/pushes
git -C "$psh" branch -q -D diverged
out="$(cd "$psh" && PLAN_RUN_DIR="$TMP/rp1" $RUN plans/1-demo.cwl --looked pass 2>&1)"; code=$?
[ "$code" -ne 0 ] || { echo "  FAIL exit 0 although the push was rejected"; fails=$((fails+1)); }
assert "the run reports the rejection" "rejected" "$out"
now="$(git -C "$bare" rev-parse refs/heads/feat/pushes)"
[ "$now" = "$theirs" ] || { echo "  FAIL it overwrote the remote's own commit"; fails=$((fails+1)); }

echo
echo "case: a run on the integration branch that names a push target"
# A plan's steps commit, so a run on main that pushed would land straight on the
# branch everything else merges into.
pmn="$TMP/push-main"
mkdir -p "$pmn/plans"
git -C "$pmn" init -q -b main
printf 'author_name = Plan Runner\nauthor_email = plan@example.invalid\npush = origin\n' > "$pmn/plan.conf"
printf 'seed\n' > "$pmn/seed.txt"
git -C "$pmn" add seed.txt plan.conf
git -C "$pmn" -c user.name=S -c user.email=s@example.com -c commit.gpgsign=false commit -qm seed
cp "$repo/plans/1-demo.cwl" "$pmn/plans/"
out="$(cd "$pmn" && PLAN_RUN_DIR="$TMP/rpm" $RUN plans/1-demo.cwl --looked pass 2>&1)"; code=$?
[ "$code" -eq 1 ] || { echo "  FAIL exit $code on main with a push target, wanted 1"; fails=$((fails+1)); }
assert     "it refuses rather than pushing main" "main" "$out"
assert_not "and dispatched nothing"              "completed success" "$out"

echo
echo "case: a plan.conf line neither key can read"
# The two keys take a fixed set of values, and a value outside it is a typo
# rather than a preference. The refusal names the file and the line, because a
# reader with the message and neither cannot find what to change.
mal="$TMP/malformed"
mkdir -p "$mal/plans"
git -C "$mal" init -q
printf 'seed\n' > "$mal/seed.txt"
git -C "$mal" add seed.txt
git -C "$mal" -c user.name=S -c user.email=s@example.com -c commit.gpgsign=false commit -qm seed
cp "$repo/plans/1-demo.cwl" "$mal/plans/"
mal_conf="$(cd "$mal" && git rev-parse --show-toplevel)/plan.conf"

printf 'author_name = Plan Runner\nauthor_email = plan@example.invalid\nsign = maybe\n' > "$mal/plan.conf"
out="$(cd "$mal" && PLAN_RUN_DIR="$TMP/rmal" $RUN plans/1-demo.cwl 2>&1)"; code=$?
[ "$code" -eq 1 ] || { echo "  FAIL exit $code on a sign nobody can read, wanted 1"; fails=$((fails+1)); }
assert "the refusal names the file"          "$mal_conf" "$out"
assert "and the line the value is on"        "line 3" "$out"
assert "and the two values sign takes"       "sign = yes" "$out"

printf 'author_name = Plan Runner\nauthor_email = plan@example.invalid\npush = origin main\n' > "$mal/plan.conf"
out="$(cd "$mal" && PLAN_RUN_DIR="$TMP/rmal" $RUN plans/1-demo.cwl 2>&1)"; code=$?
[ "$code" -eq 1 ] || { echo "  FAIL exit $code on a push naming a refspec, wanted 1"; fails=$((fails+1)); }
assert "the refusal names the file"          "$mal_conf" "$out"
assert "and the line the value is on"        "line 3" "$out"
assert "and says the key takes one remote"   "one remote" "$out"

printf 'author_name = Plan Runner\nauthor_email = plan@example.invalid\npush =\n' > "$mal/plan.conf"
out="$(cd "$mal" && PLAN_RUN_DIR="$TMP/rmal" $RUN plans/1-demo.cwl 2>&1)"; code=$?
[ "$code" -eq 1 ] || { echo "  FAIL exit $code on a push naming nothing, wanted 1"; fails=$((fails+1)); }
assert "a key present with no value is refused too" "line 3" "$out"

printf '# sign = yes\n# push = origin\nauthor_name = Plan Runner\nauthor_email = plan@example.invalid\n' > "$mal/plan.conf"
out="$(cd "$mal" && PLAN_RUN_DIR="$TMP/rmal2" $RUN plans/1-demo.cwl --looked pass 2>&1)"; code=$?
[ "$code" -eq 0 ] || { echo "  FAIL exit $code with both keys commented out, wanted 0"; fails=$((fails+1)); }
[ -z "$(git -C "$mal" remote)" ] || { echo "  FAIL the fixture grew a remote"; fails=$((fails+1)); }

echo
echo "case: a plan whose step runs another plan beside it"
# A `run:` naming anything but the three tools is a sub-plan, and a sub-plan is
# a file beside the plan that names it. The resolved copy the runner hands
# cwltool carries the plans beside the authored one as well as the tools: the
# sub-plan's own bare names are resolved too, so a resolution holding only the
# top plan's names would never reach the work.
pop="$TMP/pop"
mkdir -p "$pop/plans"
git -C "$pop" init -q
git -C "$pop" config user.email t@example.com
git -C "$pop" config user.name Test
git -C "$pop" config commit.gpgsign false
cp "$repo/plan.conf" "$pop/plan.conf"
printf 'seed\n' > "$pop/seed.txt"
git -C "$pop" add seed.txt plan.conf
git -C "$pop" commit -qm seed
cat > "$pop/plans/1-base.cwl" <<'CWL'
cwlVersion: v1.2
class: Workflow
$namespaces:
  plan: https://x/plan#
label: Give the project a version file, which everything released reads.
plan:issue: 11
plan:importance: 4
plan:scope: 1
plan:paths:
  - VERSION
plan:estimate: 10k
inputs:
  repo: string
steps:
  version:
    label: VERSION exists and is committed
    run: plan-shell.cwl
    in:
      repo: repo
      done_when: {default: "git ls-files --error-unmatch VERSION"}
      command:
        default: |
          printf '0.1.0\n' > VERSION
          git add VERSION
          git commit -qm 'add VERSION'
    out: [log]
  version_exact:
    label: '[1] VERSION reads exactly "0.1.0"'
    plan:tier: 1
    run: plan-shell.cwl
    in:
      repo: repo
      after: version/log
      command:
        default: |
          test "$(cat VERSION)" = 0.1.0
    out: [log]
outputs:
  versioned: {type: File, outputSource: version_exact/log}
CWL
cat > "$pop/plans/2-notes.cwl" <<'CWL'
cwlVersion: v1.2
class: Workflow
$namespaces:
  plan: https://x/plan#
requirements:
  - class: SubworkflowFeatureRequirement
label: Open the release notes, which cannot be written before there is a version.
plan:issue: 12
plan:importance: 3
plan:scope: 1
plan:paths:
  - CHANGELOG.md
  - VERSION
plan:estimate: 10k
inputs:
  repo: string
steps:
  base:
    label: 1-base has finished
    run: 1-base.cwl
    in:
      repo: repo
    out: [versioned]
  notes:
    label: CHANGELOG.md opens with the version that exists
    run: plan-shell.cwl
    in:
      repo: repo
      after: base/versioned
      done_when: {default: "git ls-files --error-unmatch CHANGELOG.md"}
      command:
        default: |
          printf '# %s\n\n- first cut\n' "$(cat VERSION)" > CHANGELOG.md
          git add CHANGELOG.md
          git commit -qm 'open the release notes'
    out: [log]
  notes_exact:
    label: '[1] the release notes open with the version in VERSION'
    plan:tier: 1
    run: plan-shell.cwl
    in:
      repo: repo
      after: notes/log
      command:
        default: |
          head -1 CHANGELOG.md | grep -qxF "# $(cat VERSION)"
    out: [log]
outputs:
  released: {type: File, outputSource: notes_exact/log}
CWL
out="$(cd "$pop" && PLAN_RUN_DIR="$TMP/rpop" $RUN plans/2-notes.cwl 2>&1)"; code=$?
[ "$code" -eq 0 ] || { echo "  FAIL exit $code on a plan of plans, wanted 0"; fails=$((fails+1)); }
# The sub-plan's own step is the one whose work says the resolution carried it.
[ -f "$pop/VERSION" ] || { echo "  FAIL the step inside the sub-plan never ran"; fails=$((fails+1)); }
[ -f "$pop/CHANGELOG.md" ] || { echo "  FAIL the step waiting on the sub-plan never ran"; fails=$((fails+1)); }
assert "the sub-plan's commit is the run's" "add VERSION" "$(git -C "$pop" log --format=%s)"
assert "and so is the one that waited on it" "open the release notes" "$(git -C "$pop" log --format=%s)"

echo
echo "case: a plan input whose name starts like a runner option"
# argparse would read --run as --run-dir and --cl as --claude. The runner must
# hand both to the plan unchanged.
fresh c-abbrev
cat > "$TMP/c-abbrev/plans/3-abbrev.cwl" <<'CWL'
cwlVersion: v1.2
class: Workflow
$namespaces:
  plan: https://x/plan#
# This plan exists for one test. Its two inputs are named run and cl on purpose.
# The runner has the options --run-dir and --claude. A parser that accepts a
# prefix of an option would take the inputs for those options and hide them
# from the plan. Each step runs the command that its input carries, and its
# check proves that the command ran in the repository.
label: Run the commands that the inputs run and cl carry, then check the second file.
plan:issue: 3
plan:importance: 4
plan:scope: 1
plan:paths:
  - ran.txt
  - cl.txt
plan:estimate: 10k
inputs:
  repo: string
  run: string
  cl: string
steps:
  first:
    label: the run input writes ran.txt
    run: plan-shell.cwl
    in:
      repo: repo
      done_when: {default: "test -f ran.txt"}
      command: run
    out: [log]
  second:
    label: '[1] the cl input wrote cl.txt'
    plan:tier: 1
    run: plan-shell.cwl
    in:
      repo: repo
      after: first/log
      done_when: {default: "test -f cl.txt"}
      command: cl
    out: [log]
outputs:
  done: {type: File, outputSource: second/log}
CWL
out="$(cd "$TMP/c-abbrev" && PLAN_RUN_DIR="$TMP/rd-abbrev" $RUN plans/3-abbrev.cwl --run 'echo a > ran.txt' --cl 'echo b > cl.txt' 2>&1)"; code=$?
[ "$code" -eq 0 ] || { echo "  FAIL exit $code, wanted 0"; echo "$out" | tail -15; fails=$((fails+1)); }
[ -f "$TMP/c-abbrev/ran.txt" ] || { echo "  FAIL --run did not reach the plan"; fails=$((fails+1)); }
[ -f "$TMP/c-abbrev/cl.txt" ] || { echo "  FAIL --cl did not reach the plan"; fails=$((fails+1)); }
[ -e "$TMP/c-abbrev/echo a > ran.txt" ] && { echo "  FAIL --run became --run-dir"; fails=$((fails+1)); }

done_ test-run-plan.sh
