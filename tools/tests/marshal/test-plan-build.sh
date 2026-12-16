#!/usr/bin/env bash
# Gates plan-build.cwl: the environment it hands the agent, the flags it pins,
# what it refuses, and what a rerun skips. A stub binary stands in for the agent,
# so everything below runs on a machine with no claude and no API key - which is
# the only reason this tool went three defects deep without a suite.
#
# What the stub cannot gate: that a real agent does the work it was briefed with.
# That is the agent's claim, never this tool's.
eval "$(marshal paths)"
. "$MARSHAL_LIB_DIR/assert-lib.sh"
. "$MARSHAL_LIB_DIR/plan-lib.sh"
find_cwltool test-plan-build.sh || exit 2

TOOL="$HERE/../tools/plan-build.cwl"
repo="$TMP/repo"
home="$TMP/home"
stub="$TMP/stub-claude"

mkdir -p "$repo" "$home/.claude"
git -C "$repo" init -q
git -C "$repo" config user.email t@example.com
git -C "$repo" config user.name Test
git -C "$repo" config commit.gpgsign false
printf 'seed\n' > "$repo/seed.txt"
git -C "$repo" add seed.txt
git -C "$repo" commit -qm seed || { echo "FAIL: could not seed the test repository"; exit 2; }
sha="$(git -C "$repo" rev-parse HEAD)"

cat > "$stub" <<'STUB'
#!/usr/bin/env bash
printf 'ARGV:'; for a in "$@"; do printf ' [%s]' "$a"; done; printf '\n'
printf 'HOME=%s\n' "${HOME:-unset}"
printf 'CLAUDE_CONFIG_DIR=%s\n' "${CLAUDE_CONFIG_DIR:-unset}"
# The prompt is the last argument. cwltool echoes the tool's own script into the
# log, refusal text and all, so nothing about the prompt can be read off the log
# - only off what the binary was actually handed.
printf '%s' "${!#}" > "$PWD/agent-was-invoked"
# The flags go to a file of their own for the same reason. The log carries the
# tool's script, so a flag the script merely mentions reads off it as one the
# binary was handed, and this suite has passed on that echo before.
for a in "$@"; do printf ' [%s]' "$a"; done > "$PWD/agent-argv"
exit "${STUB_EXIT:-0}"
STUB
chmod +x "$stub"

# One job file per case, differing only in the fields each case is about. Every
# case starts from the seed commit, because a step commits: a case reading the
# tree the one before it left would be judging another case's work.
job() { # job <claude> <done_when> [mode] [checks] [commit] [skill] [sandbox] [model] [skills_root]
  printf 'repo: %s\nclaude: %s\nhome: %s\nmodel: %s\nbrief: |\n  do the thing\ndone_when: "%s"\ncommit: "%s"\n' \
    "$repo" "$1" "$home" "${8-a-pinned-model}" "$2" "${5-a step lands its own work}" > "$TMP/job.yml"
  [ "$#" -ge 3 ] && printf 'mode: %s\n' "$3" >> "$TMP/job.yml"
  [ -n "${4-}" ] && printf 'checks: |\n  %s\n' "$4" >> "$TMP/job.yml"
  [ -n "${6-}" ] && printf 'skill: %s\n' "$6" >> "$TMP/job.yml"
  [ -n "${7-}" ] && printf 'sandbox: "%s"\n' "$7" >> "$TMP/job.yml"
  [ -n "${9-}" ] && printf 'skills_root: "%s"\n' "$9" >> "$TMP/job.yml"
  git -C "$repo" reset -q --hard "$sha"
  git -C "$repo" clean -qfd
  ( cd "$TMP" && "$CWLTOOL" --outdir "$TMP/out" "$TOOL" "$TMP/job.yml" 2>&1 )
}

echo "case: the environment the agent is handed"
out="$(job "$stub" "test -f never-there" bare)"; code=$?
made="$(git -C "$repo" rev-parse HEAD)"
[ "$code" -eq 0 ] || { echo "  FAIL exit $code, wanted 0"; fails=$((fails+1)); }
assert "HOME is the one the step declared"   "HOME=$home" "$out"
# CLAUDE_CONFIG_DIR is left out on purpose. With it in the environment the real
# binary answers `loggedIn: false` although the keychain holds a valid login -
# measured against claude 2.1.275, the same command differing in nothing else.
# HOME is what points the agent at its settings, and the script exports that.
assert "the config directory is left unset"  "CLAUDE_CONFIG_DIR=unset" "$out"
[ -f "$repo/agent-was-invoked" ] || { echo "  FAIL the agent was never invoked"; fails=$((fails+1)); }

echo
echo "case: the flags a run is pinned to"
assert "mode bare pins --bare"       "[--bare]" "$out"
assert "the model is the plan's"     "[--model] [a-pinned-model]" "$out"
assert "the brief is the plan's"     "[do the thing" "$out"
assert "edits need no prompting"     "[--permission-mode] [acceptEdits]" "$out"
assert "and the HEAD line is the commit it made" "--- HEAD $made exit 0" "$out"

echo
echo "case: the commit the step lands"
# `acceptEdits` approves file edits and nothing else, so every shell call an
# agent makes is denied and no brief can land its own work. The tool commits it,
# under the message the plan wrote, because the plan knows what the step changes.
[ "$made" != "$sha" ] || { echo "  FAIL the step left no commit"; fails=$((fails+1)); }
assert "the message is the plan's"         "a step lands its own work" "$(git -C "$repo" log -1 --format=%s)"
assert "and what the agent wrote is in it" "agent-was-invoked" "$(git -C "$repo" show --stat --format= "$made")"

echo
echo "case: an agent that left nothing behind"
# The step's claim is its commit, so a run that staged nothing has established
# nothing, and a later step reading that work would read the tree it started on.
printf '#!/usr/bin/env bash\nexit 0\n' > "$TMP/stub-mute"; chmod +x "$TMP/stub-mute"
out="$(job "$TMP/stub-mute" "test -f never-there" bare)"; code=$?
[ "$code" -ne 0 ] || { echo "  FAIL exit 0 on a step that changed nothing"; fails=$((fails+1)); }
assert "it says what was missing" "staged nothing to commit" "$out"
[ "$(git -C "$repo" rev-parse HEAD)" = "$sha" ] || { echo "  FAIL HEAD moved on an empty step"; fails=$((fails+1)); }

echo
echo "case: a step that names no commit message"
out="$(job "$stub" "test -f never-there" bare "" "")"; code=$?
[ "$code" -ne 0 ] || { echo "  FAIL exit 0 with no message named"; fails=$((fails+1)); }
assert     "a step naming no message is refused" "no message" "$out"
assert_not "and cwltool does not bury it"        "Did not find output file" "$out"
[ -f "$repo/agent-was-invoked" ] && { echo "  FAIL it dispatched anyway"; fails=$((fails+1)); }

echo
echo "case: a commit that does not go through"
# A hook that rejects it, or a signing key nobody unlocked. The commit is what
# the step is for, so a refused one fails the step rather than leaving it green.
hook="$repo/.git/hooks/pre-commit"
printf '#!/usr/bin/env bash\nexit 1\n' > "$hook"; chmod +x "$hook"
out="$(job "$stub" "test -f never-there" bare)"; code=$?
rm -f "$hook"
[ "$code" -ne 0 ] || { echo "  FAIL exit 0 on a commit that failed"; fails=$((fails+1)); }
[ "$(git -C "$repo" rev-parse HEAD)" = "$sha" ] || { echo "  FAIL HEAD moved although the commit failed"; fails=$((fails+1)); }
assert "the agent's own log is still there" "ARGV:" "$out"

echo
echo "case: a rerun once the work is there"
out="$(job "$stub" "true" bare)"; code=$?
[ "$code" -eq 0 ] || { echo "  FAIL exit $code, wanted 0"; fails=$((fails+1)); }
assert "the step says it already ran" "already done, skipped" "$out"
[ -f "$repo/agent-was-invoked" ] && { echo "  FAIL the agent was paid for twice"; fails=$((fails+1)); }
[ "$(git -C "$repo" rev-parse HEAD)" = "$sha" ] || { echo "  FAIL a skipped step committed anyway"; fails=$((fails+1)); }

echo
echo "case: what it refuses, and whether the refusal survives"
out="$(job "" "test -f never-there" bare)"; code=$?
[ "$code" -ne 0 ] || { echo "  FAIL exit 0 with no binary named"; fails=$((fails+1)); }
assert     "it names what to set"            "Set PLAN_CLAUDE" "$out"
assert_not "and cwltool does not bury it"    "Did not find output file" "$out"

out="$(job "$repo/seed.txt" "test -f never-there" bare)"; code=$?
[ "$code" -ne 0 ] || { echo "  FAIL exit 0 on a binary that is not executable"; fails=$((fails+1)); }
assert     "a file that is not executable is refused" "is not executable" "$out"
assert_not "and that refusal survives too"            "Did not find output file" "$out"

echo
echo "case: the agent's own exit status"
printf '#!/usr/bin/env bash\nexit 3\n' > "$TMP/stub-red"; chmod +x "$TMP/stub-red"
out="$(job "$TMP/stub-red" "test -f never-there" bare)"; code=$?
[ "$code" -ne 0 ] || { echo "  FAIL exit 0 on an agent that failed"; fails=$((fails+1)); }
assert "a failed agent fails the step" "permanentFail" "$out"


echo
echo "case: the two modes are a choice, and neither is the default"
# --bare buys a reproducible run and costs every auth but an API key; the
# project mode buys whatever auth the machine has and costs that reproducibility.
# A plan states which trade it made, because nothing here can pick for it.
out="$(job "$stub" "test -f never-there" project)"; code=$?
[ "$code" -eq 0 ] || { echo "  FAIL exit $code in the project mode, wanted 0"; fails=$((fails+1)); }
assert_not "mode project drops --bare"       "[--bare]" "$out"
assert     "and keeps the pinned mcp config" "[--strict-mcp-config]" "$out"
assert     "and the project's settings"      "[--setting-sources] [project]" "$out"
[ -f "$repo/agent-was-invoked" ] || { echo "  FAIL the agent was never invoked"; fails=$((fails+1)); }

out="$(job "$stub" "test -f never-there")"; code=$?
[ "$code" -ne 0 ] || { echo "  FAIL exit 0 with no mode named"; fails=$((fails+1)); }
assert     "a step naming no mode is refused" "no mode" "$out"
assert     "and the refusal names bare"       "mode: bare" "$out"
assert     "and names project beside it"      "mode: project" "$out"
assert_not "and cwltool does not bury it"     "Did not find output file" "$out"
[ -f "$repo/agent-was-invoked" ] && { echo "  FAIL it dispatched anyway"; fails=$((fails+1)); }

out="$(job "$stub" "test -f never-there" sideways)"; code=$?
[ "$code" -ne 0 ] || { echo "  FAIL exit 0 on a mode nobody defined"; fails=$((fails+1)); }
assert "an unknown mode is refused too" "sideways" "$out"

echo
echo "case: the commands that judge this step reach the agent"
# A brief describing the output and a command parsing it are two statements of
# one specification, and only the command decides. The agent is handed the
# command itself, so there is nothing for the prose to drift away from.
out="$(job "$stub" "test -f never-there" bare 'grep -qx READY out.txt')"; code=$?
[ "$code" -eq 0 ] || { echo "  FAIL exit $code with checks named, wanted 0"; fails=$((fails+1)); }
prompt="$(cat "$repo/agent-was-invoked" 2>/dev/null)"
assert "the brief still carries what the work is for" "do the thing" "$prompt"
assert "and the command it will be judged by"        "grep -qx READY out.txt" "$prompt"

out="$(job "$stub" "test -f never-there" bare)"
prompt="$(cat "$repo/agent-was-invoked" 2>/dev/null)"
assert_not "a step naming none adds no empty preamble" "has to exit 0" "$prompt"

echo
echo "case: the skill the agent runs under"
# A repository rule can leave a file in one skill's keeping, and a brief asking
# the agent in prose to load it is not the mechanism. Neither was the old one: a
# `/flp:<skill>` prefix needs the plugin installed under the HOME the agent
# itself reads, and a wrapper binary that runs the agent under another HOME -
# empty here - hands the model the prefix as literal text. So the tool resolves
# the skill's directory itself and hands the binary the skill's whole SKILL.md
# as the system prompt, whatever the agent's own settings can resolve.
skills="$TMP/skills"
mkdir -p "$skills/flp-agentic-worker"
printf -- '---\nname: flp-agentic-worker\n---\n\nThe worker skill body. WORKER-SKILL-MARKER.\n' \
  > "$skills/flp-agentic-worker/SKILL.md"
wrap="$TMP/stub-wrap"
printf '#!/usr/bin/env bash\nHOME= exec %q "$@"\n' "$stub" > "$wrap"
chmod +x "$wrap"
msg="a step lands its own work"
out="$(job "$wrap" "test -f never-there" bare '' "$msg" flp:flp-agentic-worker '' a-pinned-model "$skills")"; code=$?
[ "$code" -eq 0 ] || { echo "  FAIL exit $code with a skill named, wanted 0"; fails=$((fails+1)); }
prompt="$(cat "$repo/agent-was-invoked" 2>/dev/null)"
argv="$(cat "$repo/agent-argv" 2>/dev/null)"
assert "the skill arrives as the system prompt" \
  "[--append-system-prompt] [The skill this step runs under is at $skills/flp-agentic-worker" "$argv"
assert "the whole SKILL.md is in it" "WORKER-SKILL-MARKER" "$argv"
assert "and the skill's directory is opened to it" "[--add-dir] [$skills/flp-agentic-worker]" "$argv"
[ "$(printf '%s' "$prompt" | head -1)" = "do the thing" ] \
  || { echo "  FAIL the brief no longer opens the prompt"; fails=$((fails+1)); }
assert_not "no /flp: prefix survives anywhere" "/flp:" "$prompt"
assert "and the settings sources stay the project's" "[--setting-sources] [project]" "$argv"

# Every agent step a real plan writes wires `checks`, and that branch rebuilds
# the brief from the plan's own text rather than appending to it. A skill that
# survives only without checks is therefore one no plan would ever get.
out="$(job "$stub" "test -f never-there" project 'grep -qx READY out.txt' "$msg" flp:flp-agentic-worker '' a-pinned-model "$skills")"; code=$?
[ "$code" -eq 0 ] || { echo "  FAIL exit $code with a skill and checks, wanted 0"; fails=$((fails+1)); }
prompt="$(cat "$repo/agent-was-invoked" 2>/dev/null)"
argv="$(cat "$repo/agent-argv" 2>/dev/null)"
assert "naming both still hands the skill over" "[--append-system-prompt] [The skill this step runs under is at $skills/flp-agentic-worker" "$argv"
assert "and still carries the judging command" "grep -qx READY out.txt" "$prompt"
assert "and still says what the work is for"   "do the thing" "$prompt"
assert "the sources stay the project's here too" "[--setting-sources] [project]" "$argv"

# Most steps need no skill, so naming none has to dispatch as it did before.
out="$(job "$stub" "test -f never-there" bare)"; code=$?
[ "$code" -eq 0 ] || { echo "  FAIL exit $code with no skill named, wanted 0"; fails=$((fails+1)); }
prompt="$(cat "$repo/agent-was-invoked" 2>/dev/null)"
argv="$(cat "$repo/agent-argv" 2>/dev/null)"
assert     "naming none opens on the brief itself" "do the thing" "$(printf '%s' "$prompt" | head -1)"
assert     "and loads the project's settings"      "[--setting-sources] [project]" "$argv"
assert_not "and nothing of the user's beside them" "[user,project]" "$argv"
assert_not "and no system prompt rides along"      "[--append-system-prompt]" "$argv"
assert_not "and no directory is added"             "[--add-dir]" "$argv"

echo
echo "case: a skill nothing resolves"
# A name that matches no directory cannot reach the agent at all, and a step
# dispatched without its skill runs blind - so the step is refused rather than
# run, and the refusal names the skill it could not find.
out="$(job "$stub" "test -f never-there" bare '' "$msg" flp:no-such-skill)"; code=$?
[ "$code" -ne 0 ] || { echo "  FAIL exit 0 on a skill nothing resolves"; fails=$((fails+1)); }
assert     "the refusal names the skill" "flp:no-such-skill" "$out"
assert     "and the step exits 5" "status: 5" "$out"
assert_not "and cwltool does not bury it" "Did not find output file" "$out"
[ -f "$repo/agent-was-invoked" ] && { echo "  FAIL it dispatched anyway"; fails=$((fails+1)); }

echo
echo "case: a ZCode binary is dispatched with ZCode flags"
# The dispatch reads its flags per binary. ZCode refuses --setting-sources,
# --permission-mode, --model and --strict-mcp-config outright (measured against
# zcode 0.16.9: each answers "Unknown option"), so a claude flag handed to a
# ZCode binary fails the step before the agent reads a word of the brief. What
# maps, maps; what has no equivalent, drops. The binary is told apart by its own
# --version line, so a wrapper script around zcode is caught too.
stubz="$TMP/stub-zcode"
cat > "$stubz" <<'STUBZ'
#!/usr/bin/env bash
if [ "$1" = "--version" ]; then printf 'zcode 0.16.9\n'; exit 0; fi
printf 'ARGV:'; for a in "$@"; do printf ' [%s]' "$a"; done; printf '\n'
printf '%s' "${!#}" > "$PWD/agent-was-invoked"
for a in "$@"; do printf ' [%s]' "$a"; done > "$PWD/agent-argv"
exit "${STUB_EXIT:-0}"
STUBZ
chmod +x "$stubz"

out="$(job "$stubz" "test -f never-there" project)"; code=$?
[ "$code" -eq 0 ] || { echo "  FAIL exit $code under ZCode, wanted 0"; fails=$((fails+1)); }
argv="$(cat "$repo/agent-argv" 2>/dev/null)"
assert     "acceptEdits maps to ZCode's edit mode" "[--mode] [edit]" "$argv"
assert     "the prompt flag is ZCode's own too"    "[-p]" "$argv"
assert     "json output maps to --json"            "[--json]" "$argv"
assert_not "no claude setting sources reach it"    "[--setting-sources]" "$argv"
assert_not "no claude permission flag reaches it"  "[--permission-mode]" "$argv"
assert_not "no claude model pin reaches it"        "[--model]" "$argv"
assert_not "no claude mcp pin reaches it"          "[--strict-mcp-config]" "$argv"
assert_not "no claude output-format reaches it"    "[--output-format]" "$argv"
prompt="$(cat "$repo/agent-was-invoked" 2>/dev/null)"
assert "and the brief is still the plan's" "do the thing" "$prompt"
[ "$(git -C "$repo" rev-parse HEAD)" != "$sha" ] || { echo "  FAIL the ZCode step left no commit"; fails=$((fails+1)); }

echo
echo "case: bare mode under ZCode drops what it cannot say"
# --bare is a claude flag ZCode has no equivalent for, so it drops rather than
# passes; the mode itself stays a plan-named trade either way.
out="$(job "$stubz" "test -f never-there" bare)"; code=$?
[ "$code" -eq 0 ] || { echo "  FAIL exit $code under ZCode bare, wanted 0"; fails=$((fails+1)); }
argv="$(cat "$repo/agent-argv" 2>/dev/null)"
assert_not "--bare never reaches the ZCode binary" "[--bare]" "$argv"
assert     "and the edit mode is still pinned"     "[--mode] [edit]" "$argv"

echo
echo "case: a skill under ZCode rides the brief"
# ZCode has no --append-system-prompt, so the same skill text goes in front of
# the brief instead: the skill reaches the agent either way, and every flag the
# binary sees stays one it knows.
out="$(job "$stubz" "test -f never-there" project '' "$msg" flp-agentic-worker '' a-pinned-model "$skills")"; code=$?
[ "$code" -eq 0 ] || { echo "  FAIL exit $code under ZCode with a skill, wanted 0"; fails=$((fails+1)); }
argv="$(cat "$repo/agent-argv" 2>/dev/null)"
prompt="$(cat "$repo/agent-was-invoked" 2>/dev/null)"
assert_not "no claude system-prompt flag reaches it" "[--append-system-prompt]" "$argv"
assert_not "and no added directory either"           "[--add-dir]" "$argv"
assert "the skill's text opens the brief" \
  "The skill this step runs under is at $skills/flp-agentic-worker" "$(printf '%s' "$prompt" | head -1)"
assert "its whole body rides with it" "WORKER-SKILL-MARKER" "$prompt"
assert "and the brief survives under it" "do the thing" "$prompt"

echo
echo "case: a sandbox the dispatch pins"
# acceptEdits approves file edits and denies every shell call, so a step whose
# work is to run something - a test suite, a build - cannot do it. Claude Code's
# sandbox is the one way out that opens nothing: `--settings` carries the
# sandbox, whose own auto-allow runs Bash inside an OS boundary that writes only
# to the working directory and reaches no host the plan did not allow. The plan
# names the settings, the tool hands them to the binary, and what a step may run
# stays a plan-named trade rather than a tool default.
out="$(job "$stub" "test -f never-there" project '' 'a step lands its own work' '' "$TMP/sandbox.json")"; code=$?
[ "$code" -eq 0 ] || { echo "  FAIL exit $code with a sandbox named, wanted 0"; fails=$((fails+1)); }
argv="$(cat "$repo/agent-argv" 2>/dev/null)"
assert     "the settings reach the binary"   "[--settings] [$TMP/sandbox.json]" "$argv"
assert     "and the permission mode stays"   "[--permission-mode] [acceptEdits]" "$argv"
prompt="$(cat "$repo/agent-was-invoked" 2>/dev/null)"
assert "and the brief is still the plan's" "do the thing" "$prompt"

out="$(job "$stub" "test -f never-there" project)"; code=$?
[ "$code" -eq 0 ] || { echo "  FAIL exit $code with no sandbox named, wanted 0"; fails=$((fails+1)); }
argv="$(cat "$repo/agent-argv" 2>/dev/null)"
assert_not "naming none passes no settings flag" "[--settings]" "$argv"

echo
echo "case: a sandbox a ZCode binary cannot honour"
# ZCode documents no sandbox, so a plan naming one and a ZCode binary receiving
# it is a step that believes itself confined and is not. Dropping the flag
# silently would dispatch unconfined under the plan's own security claim, so the
# tool refuses instead.
out="$(job "$stubz" "test -f never-there" project '' 'a step lands its own work' '' "$TMP/sandbox.json")"; code=$?
[ "$code" -ne 0 ] || { echo "  FAIL exit 0 on a sandbox ZCode cannot honour"; fails=$((fails+1)); }
assert     "the refusal names the sandbox" "sandbox" "$out"
assert_not "and cwltool does not bury it"  "Did not find output file" "$out"
[ -f "$repo/agent-was-invoked" ] && { echo "  FAIL it dispatched anyway"; fails=$((fails+1)); }

done_ test-plan-build.sh
