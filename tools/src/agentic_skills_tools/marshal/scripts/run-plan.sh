#!/usr/bin/env bash
# Runs a plan. Everything about the order, the retries and which gate runs is
# in the plan and in cwltool; nothing here asks an agent what happened.
#
# A run is resumable: the same command is what answers a check a person owes,
# and each step's own `done_when` is what stops it doing its work twice. That
# only holds while the tree has not moved off the commit the run started from,
# which is what `base` below pins.
set -uo pipefail
me=run-plan.sh
. "$MARSHAL_LIB_DIR/plan-lib.sh"

[ "$#" -ge 1 ] || { echo "$me: name one plan file" >&2; exit 2; }
plan="$1"; shift
[ -r "$plan" ] || { echo "$me: cannot read $plan" >&2; exit 2; }

find_cwltool "$me" || exit 2
root="$(repo_root "$me")" || exit 2

# The copy this skill used to write into every repository. Nothing reads it any
# more, a copy goes stale in silence, and nothing enumerates the repositories
# holding one - so the run that finds one is where that reader is told. On the
# three files tracked, never on a `tools/` directory: a repository may keep one
# of its own that has nothing to do with this skill, and an untracked file is
# not a copy git carries.
stale="$(git -C "$root" ls-files -- tools/plan-shell.cwl tools/plan-verdict.cwl tools/plan-build.cwl)"
if [ -n "$stale" ]; then
  echo "$me: this repository tracks a copy of a tool file this skill ships:" >&2
  printf '%s\n' "$stale" | sed 's/^/    /' >&2
  echo "  A plan names its tools by their bare names and the runner supplies them," >&2
  echo "  so the copy is read by nothing and goes stale where nobody looks:" >&2
  echo "    git rm --cached $(printf '%s' "$stale" | tr '\n' ' ')" >&2
  exit 1
fi

# A FAIL verdict records its findings beside the plan, and the repair step
# that reads them commits the tree it finds - so a file nothing ignores lands
# inside that commit, and deleting it at the next verdict leaves the tree
# dirty. The remedy is the same one the run record has.
while IFS= read -r fpath; do
  [ -n "$fpath" ] || continue
  if ! git -C "$root" check-ignore -q "$fpath"; then
    echo "$me: a FAIL verdict would record its findings in $fpath, and nothing ignores it." >&2
    echo "  The repair step commits the tree it finds, so the findings would land" >&2
    echo "  inside its commit. Add to .gitignore:" >&2
    echo "    $fpath" >&2
    exit 1
  fi
done < <("$PLAN_PY" -m agentic_skills_tools.marshal.plan_index --findings "$plan")

bash "$HERE/validate-plan.sh" "$plan" || exit 1

dirty="$(git -C "$root" status --porcelain --untracked-files=no)"
if [ -n "$dirty" ]; then
  echo "$me: the worktree has uncommitted changes, and a plan's steps commit." >&2
  printf '%s\n' "$dirty" | sed 's/^/  /' >&2
  exit 1
fi

# The identity is the repository's, so the same plan run from another machine
# produces the same author. Parsed line by line rather than sourced: the file is
# data, and a sourced one would run whatever a repository put in it.
conf="$root/plan.conf"
author_name=
author_email=
sign=
push=
push_line=0
sign_line=0
branch=
# The `|| [ -n "$line" ]` takes the last line of a hand-edited file that ends
# without a newline, which `read` otherwise reports as a failure and drops.
# The whole line is read rather than split on `=`, because a refusal below names
# the line a value sits on and a split one has already lost its number.
if [ -r "$conf" ]; then
  lineno=0
  while IFS= read -r line || [ -n "$line" ]; do
    lineno=$((lineno + 1))
    key="${line%%=*}"
    value=
    [ "$key" = "$line" ] || value="${line#*=}"
    key="${key//[[:space:]]/}"
    # A blank line and a commented one name no key, and the checks below would
    # otherwise read a commented-out key as a value nobody can spell.
    case "$key" in ''|'#'*) continue ;; esac
    value="${value#"${value%%[![:space:]]*}"}"
    value="${value%"${value##*[![:space:]]}"}"
    case "$key" in
      author_name)  author_name="$value" ;;
      author_email) author_email="$value" ;;
      sign)         sign="$value"; sign_line="$lineno" ;;
      push)         push="$value"; push_line="$lineno" ;;
    esac
  done < "$conf"
fi
if [ -z "$author_name" ] || [ -z "$author_email" ]; then
  echo "$me: this repository names no author for the commits a plan makes." >&2
  echo "  Write both lines in $conf:" >&2
  echo "    author_name = A Name" >&2
  echo "    author_email = an@address" >&2
  exit 1
fi

# Unsigned is the default because a signature says a person vouched for the
# commit, and nobody read this one. A repository that wants one says so here,
# and the key stays its own config's to name: cwltool rewrites HOME and does not
# preserve one - measured - so the machine's global git config reaches no job.
case "$sign" in
  ''|no) gpgsign=false ;;
  yes)   gpgsign=true ;;
  *)
    echo "$me: $conf line $sign_line says 'sign = $sign', and sign is yes or no." >&2
    echo "    sign = yes   every commit this run makes is signed, with the key" >&2
    echo "                 this repository's own git config names" >&2
    echo "    sign = no    none of them is, which is what leaving it out means" >&2
    exit 1 ;;
esac

# A push is the one thing a run does that leaves the machine, so it happens only
# where this file names the remote to push to.
if [ "$push_line" -ne 0 ]; then
  case "$push" in
    ''|*[[:space:]]*)
      echo "$me: $conf line $push_line says 'push = $push', and push names one remote." >&2
      echo "    push = origin   the branch this run is on reaches that remote" >&2
      echo "                    once the run finishes" >&2
      echo "  The branch is the one the run is on, so the value names no branch." >&2
      exit 1 ;;
  esac
fi

if [ -n "$push" ]; then
  branch="$(git -C "$root" symbolic-ref --short -q HEAD)" || branch=
  if [ -z "$branch" ]; then
    echo "$me: $conf names a push target and this run is on no branch." >&2
    echo "  A run pushes the branch it is on, and a detached HEAD is not one." >&2
    exit 1
  fi
  if [ "$branch" = main ]; then
    echo "$me: $conf names a push target and this run is on main." >&2
    echo "  A plan's steps commit, so a run that pushed would land this unit's" >&2
    echo "  work on the branch everything else merges into. Cut a branch first." >&2
    exit 1
  fi
fi

name="$(run_key "$root" "$plan")" || exit 2
rundir="${PLAN_RUN_DIR:-$root/.plan-run}/$name"
# This record is written before any step runs, so an agent step's `git add -A`
# finds it sitting in the tree and commits it beside the work.
case "$rundir" in
  "$root"/*)
    # A repository that already committed a record is the state this refusal
    # exists to stop, and an ignore line does not untrack what git already
    # tracks, so that reader needs the other remedy named.
    record="${PLAN_RUN_DIR:-$root/.plan-run}"
    if [ -n "$(git -C "$root" ls-files -- "$record")" ]; then
      echo "$me: this repository tracks $record, one machine's record of one run." >&2
      echo "  Every commit a step makes carries it until it is untracked:" >&2
      echo "    git rm -r --cached .plan-run" >&2
      exit 1
    fi
    if ! git -C "$root" check-ignore -q "$rundir"; then
      echo "$me: $rundir is inside the repository and nothing ignores it," >&2
      echo "  so a step would commit this run's own record. Add to .gitignore:" >&2
      echo "    .plan-run/" >&2
      exit 1
    fi
    ;;
esac
mkdir -p "$rundir"

# --verify is what makes a failure empty: plain `rev-parse HEAD` prints the
# string HEAD on an unborn branch and fails, so the base would be recorded as
# that string and every later run would refuse against it.
if ! head="$(git -C "$root" rev-parse --verify HEAD 2>/dev/null)"; then
  echo "$me: $root has no commit to start from, and a plan resumes against one." >&2
  echo "  Commit something first - the run records that commit as its base." >&2
  exit 1
fi
# The plan is pinned the way the base commit is. A feature branch carries the
# plan it was cut with, so an edit landing on the integration branch afterwards
# leaves two plans for one issue; the run answers to the one it started with.
plan_id="$(git hash-object "$plan" 2>/dev/null || shasum "$plan" | cut -d' ' -f1)"
if [ -f "$rundir/plan" ] && [ "$(cat "$rundir/plan")" != "$plan_id" ]; then
  echo "$me: the plan has changed since this run started, and its finished steps" >&2
  echo "  were skipped against the plan it began with. Delete $rundir" >&2
  echo "  to run the edited plan from the start." >&2
  exit 1
fi
printf '%s\n' "$plan_id" > "$rundir/plan"

if [ -f "$rundir/base" ]; then
  base="$(cat "$rundir/base")"
  if ! git -C "$root" merge-base --is-ancestor "$base" "$head" 2>/dev/null; then
    echo "$me: the tree has moved off $base, the commit this run started from," >&2
    echo "  so a cached step's commit may no longer be reachable. Delete $rundir" >&2
    echo "  to start the plan over, or check out a descendant of $base." >&2
    exit 1
  fi
else
  printf '%s\n' "$head" > "$rundir/base"
fi

declared=" $("$PLAN_PY" -m agentic_skills_tools.marshal.plan_index --inputs "$plan" | tr '\n' ' ')"
set -- --repo "$root" "$@"
case "$declared" in *" home "*) set -- --home "$HOME" "$@" ;; esac
case "$declared" in
  *" claude "*)
    [ -n "${PLAN_CLAUDE:-}" ] && set -- --claude "$PLAN_CLAUDE" "$@"
    ;;
esac

# A text - a brief, a criterion - lives in a file beside the plan under its
# input's `plan:file`, and this is where the file becomes the input's value:
# the contents are passed as if written in the plan, and no step ever sees a
# path. It happens here, before cwltool, because CWL interpolates a valueFrom
# and would eat a `$(...)` inside the text; a value arriving on the command
# line reaches the shell unchanged. validate-plan.sh above has already refused
# a plan whose file resolves to nothing beside it.
plan_dir="$(cd -P "$(dirname "$plan")" && pwd -P)" || exit 2
while IFS="$(printf '\t')" read -r tname tfile tmark; do
  [ -n "$tname" ] || continue
  # A findings file is written by the run itself, the moment a verdict FAILs,
  # so the runs before that FAIL find no file and the repair step's brief
  # arrives empty - the state its own done_when skips it in.
  if [ ! -f "$plan_dir/$tfile" ] && [ "$tmark" = findings ]; then
    set -- --"$tname" "" "$@"
    continue
  fi
  set -- --"$tname" "$(cat "$plan_dir/$tfile")" "$@"
done < <("$PLAN_PY" -m agentic_skills_tools.marshal.plan_index --texts "$plan")

stamp="$(date -u +%Y%m%dT%H%M%SZ)"
log="$rundir/run-$stamp.log"

# What cwltool is handed is the staged plan, never the authored one: a bare
# `run:` resolves against the directory the document sits in, and the stage is
# the directory where the three tool files are. It sits under this run's own
# record directory, so the repository gets nothing written into it.
staged="$(stage_plan "$plan" "$rundir/stage")" \
  || { echo "$me: could not stage $plan under $rundir" >&2; exit 1; }

# No --cachedir: cwltool writes each job's outputs into the cache directory and
# then removes it when the run ends, so a second run finds the status file and
# no directory beside it, and re-runs the step anyway. A step's own `done_when`
# is what makes a rerun skip work already done, and it checks the repository
# rather than a hash of the command line.
# cwltool hands a job PATH and nothing else of the environment. An agent that
# authenticates from the machine's own login reads USER to find it, and answers
# `loggedIn: false` without it however valid the login is - measured. It is
# preserved rather than declared as an input because no plan has a reason to
# name a different user than the one the run is happening as.
# Every git call a step makes reads these, the ones a plan author wrote by hand
# included, which is what `git -c` on a tool's own commit would not reach.
# GIT_CONFIG_* carries the `sign` decision into every step either way, which is
# what settles it against a repository whose own config says the opposite.
export GIT_AUTHOR_NAME="$author_name" GIT_AUTHOR_EMAIL="$author_email"
export GIT_COMMITTER_NAME="$author_name" GIT_COMMITTER_EMAIL="$author_email"
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=commit.gpgsign GIT_CONFIG_VALUE_0="$gpgsign"

"$CWLTOOL" \
  --preserve-environment USER \
  --preserve-environment GIT_AUTHOR_NAME \
  --preserve-environment GIT_AUTHOR_EMAIL \
  --preserve-environment GIT_COMMITTER_NAME \
  --preserve-environment GIT_COMMITTER_EMAIL \
  --preserve-environment GIT_CONFIG_COUNT \
  --preserve-environment GIT_CONFIG_KEY_0 \
  --preserve-environment GIT_CONFIG_VALUE_0 \
  --provenance "$rundir/prov-$stamp" \
  --outdir "$rundir/out" \
  "$staged" "$@" 2>&1 | tee "$log"
rc=${PIPESTATUS[0]}

echo
# A halt is the reason a reader ran this, and cwltool prints it a screen back.
if [ "$rc" -ne 0 ]; then
  sed -n '/^HALTED/,/^Rerun/p' "$log"
  grep '^REFUSED' "$log"
fi
echo "run: $log"
# Every step that is not skipped reports the HEAD it ended on, committing or
# not, so the SHA alone cannot say which step made it: a step that commits
# nothing reports the one it inherited. The commit is the step where the SHA
# first moves, which is why this walks the log in order against `$head`, the
# commit the run started from, rather than deduplicating the SHAs afterwards.
echo "steps and the commit each left:"
awk -v start="$head" '
  BEGIN { prev = start }
  match($0, /\[(job|step) [A-Za-z0-9_-]+\]/) {
    s = substr($0, RSTART + 5, RLENGTH - 6); sub(/^(job|step) /, "", s); job = s
  }
  /^--- HEAD / && $3 != prev { printf "  %-24s %s\n", job, $3; prev = $3 }
' "$log"

# The push is the run's rather than a step's: this file is where plan.conf is
# read, and a step that pushed would publish a plan's middle. It waits for a
# clean run for the same reason - a halted run is work nobody has finished.
# No force and no refspec: the remote refusing a diverged branch is the answer,
# and it becomes this run's exit status because work that never left the machine
# is not a run that succeeded.
if [ -n "$push" ] && [ "$rc" -eq 0 ]; then
  echo "pushing $branch to $push"
  git -C "$root" push "$push" "$branch" || rc=$?
fi
exit $rc
