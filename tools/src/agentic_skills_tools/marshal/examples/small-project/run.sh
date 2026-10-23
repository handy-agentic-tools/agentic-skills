#!/usr/bin/env bash
# The whole skill against a project small enough to read: three plans, one
# colliding pair, a run that halts at a check a person owes and a rerun of the
# same command that finishes it.
#
# Nothing here touches your repository. It builds a throwaway one in a temp
# directory and prints where it is, so you can go and look at what landed.
set -uo pipefail
me=run.sh
EX="$(cd "$(dirname "$0")" && pwd)"   # plan-lib.sh owns HERE, so this one is EX
# `marshal example small-project` sets these; run by hand, eval "$(marshal paths)" first.
S="${MARSHAL_SCRIPTS:?run it with: marshal example small-project}"
Q="$S"
. "${MARSHAL_LIB_DIR:?run it with: marshal example small-project}/plan-lib.sh"
find_cwltool "$me" || exit 2

work="${PLAN_EXAMPLE_DIR:-$(mktemp -d)}"
mkdir -p "$work/plans"
cp -R "$EX/seed/." "$work/"
cp "$EX/plans/"[0-9]*.cwl "$work/plans/"

git -C "$work" init -q
# For the seed commit below only. Every commit a step makes is the repository's,
# read from the plan.conf this seed ships, which asks for no signature.
git -C "$work" config user.email plan@example.com
git -C "$work" config user.name 'Plan example'
git -C "$work" config commit.gpgsign false
git -C "$work" add -A
git -C "$work" commit -qm 'seed the project' || exit 1

# `gh issue list --json number,labels` is where this comes from in a real repo.
# Here the queue is written out, so the example needs no GitHub and no network.
queue='[{"number":1,"labels":[{"name":"planned"}]},
        {"number":2,"labels":[{"name":"planned"}]},
        {"number":3,"labels":[{"name":"planned"}]}]'

say() { printf '\n\033[1m== %s\033[0m\n' "$1"; }

say "1. every plan is valid CWL and carries what the rules ask for"
bash "$S/validate-plan.sh" "$work/plans/"[0-9]*.cwl || exit 1

say "2. which plans may not run at once"
printf '%s' "$queue" | bash "$Q/check-collisions.sh" "$work/plans/"[0-9]*.cwl
echo "   (#1 and #3 both claim bin/greet, so one lands before the other starts)"

say "3. which of them to start"
printf '%s' "$queue" | bash "$Q/rank-plans.sh" "$work/plans/"[0-9]*.cwl

say "4. running the highest-ranked plan - it will halt"
(cd "$work" && bash "$S/run-plan.sh" plans/1-greet.cwl 2>&1) | tail -20

say "5. the same command, with the answer that was asked for"
(cd "$work" && bash "$S/run-plan.sh" plans/1-greet.cwl --wording_ok pass 2>&1) | tail -12

say "what landed"
git -C "$work" log --oneline
echo
echo "the project is at $work"
