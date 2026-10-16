#!/usr/bin/env bash
# Gates install-runner.sh: where the virtualenv lands, and what the script needs
# around it. The runner is the machine's, not a repository's - one install
# answers every repository on the machine - and the default that wrote into the
# repository collided with the repository's own .venv, which one real run had to
# be worked around by hand.
eval "$(marshal paths)"
. "$MARSHAL_LIB_DIR/assert-lib.sh"
. "$MARSHAL_LIB_DIR/plan-lib.sh"
INSTALL="marshal install-runner"

# A virtualenv the script finds already built. Its `-x` guard is what stops it
# installing anything, so every case below finishes in a second and reaches no
# network, no pip and no $HOME of the person running the suite. The stub answers
# --version with the pin, which is the one thing the script reads off it.
seed_venv() { # seed_venv <virtualenv directory>
  mkdir -p "$1/bin"
  printf '#!/usr/bin/env bash\nprintf "cwltool %%s\\n" "%s"\n' "$PIN" > "$1/bin/cwltool"
  chmod +x "$1/bin/cwltool"
}

outside="$TMP/outside"
mkdir -p "$outside"
(cd "$outside" && git rev-parse --show-toplevel >/dev/null 2>&1) \
  && { echo "FAIL: the temp directory is inside a git repository, and these cases need one that is not"; exit 2; }

echo "case: a machine with no repository around the installer"
# The runner is installed once per machine, and a machine has no repository in
# it until somebody clones one. A script that refused here would make the
# install wait on a checkout it does not write into.
v1="$TMP/named-venv"
seed_venv "$v1"
out="$(cd "$outside" && PLAN_VENV="$v1" $INSTALL 2>&1)"; code=$?
[ "$code" -eq 0 ] || { echo "  FAIL exit $code outside a git repository, wanted 0"; fails=$((fails+1)); }
assert_not "it asks for no git repository" "not inside a git repository" "$out"

echo
echo "case: PLAN_VENV names the directory"
assert "the virtualenv it reports is the one PLAN_VENV names" "$v1" "$out"
assert "and it says the scripts find it with nothing exported" "with nothing exported" "$out"
assert_not "and it asks for no export to be run by hand" "export CWLTOOL" "$out"

# What it builds, rather than what it finds: the path it fails to create is the
# path it would have built, and no pip runs to prove it.
blocked="$TMP/blocked"
: > "$blocked"
out="$(cd "$outside" && PLAN_VENV="$blocked/venv" $INSTALL 2>&1)"; code=$?
[ "$code" -eq 1 ] || { echo "  FAIL exit $code on a virtualenv it cannot create, wanted 1"; fails=$((fails+1)); }
assert "the path it fails to create is exactly the one PLAN_VENV names" "could not create $blocked/venv" "$out"

echo
echo "case: nothing names the virtualenv"
# The default is the machine's own data directory. Run from inside a repository,
# because the repository is what the old default wrote into - and a .venv there
# is the repository's own, which an installer must not take over.
xdg="$TMP/xdg"
seed_venv "$xdg/flp-docs-plan/venv"
inrepo="$TMP/inrepo"
mkdir -p "$inrepo"
git -C "$inrepo" init -q
seed_venv "$inrepo/.venv"
# git prints a repository under /private/var that a shell reached through /var,
# so the path a refusal or a report names is built physically - the same trap
# run_key in plan-lib.sh resolves both of its paths for. The spelling asserted
# against below is therefore the physical one.
inrepo_p="$(cd -P "$inrepo" && pwd -P)"
out="$(cd "$inrepo" && env -u PLAN_VENV XDG_DATA_HOME="$xdg" $INSTALL 2>&1)"; code=$?
[ "$code" -eq 0 ] || { echo "  FAIL exit $code with nothing naming the virtualenv, wanted 0"; fails=$((fails+1)); }
assert     "it falls back under XDG_DATA_HOME"  "$xdg/flp-docs-plan/venv" "$out"
assert_not "and names no path in the repository it was run from" "$inrepo_p" "$out"

echo
echo "case: no XDG_DATA_HOME either"
fakehome="$TMP/home"
seed_venv "$fakehome/.local/share/flp-docs-plan/venv"
out="$(cd "$outside" && env -u PLAN_VENV -u XDG_DATA_HOME HOME="$fakehome" $INSTALL 2>&1)"; code=$?
[ "$code" -eq 0 ] || { echo "  FAIL exit $code with neither variable set, wanted 0"; fails=$((fails+1)); }
assert "it falls back under \$HOME/.local/share" "$fakehome/.local/share/flp-docs-plan/venv" "$out"

echo
echo "case: the default target is a repository's own virtualenv"
# python3 -m venv over an existing virtualenv exits 0 and destroys nothing, so
# without a refusal the installer would add cwltool and its dependency tree to
# that project with no line saying so.
repo_venv="$TMP/repo"
mkdir -p "$repo_venv"
git -C "$repo_venv" init -q
# The default target sits under XDG_DATA_HOME, and pyvenv.cfg is what makes it
# an existing virtualenv rather than a directory the installer may build.
mkdir -p "$repo_venv/.local/flp-docs-plan/venv"
: > "$repo_venv/.local/flp-docs-plan/venv/pyvenv.cfg"
out="$(cd "$repo_venv" && env -u PLAN_VENV XDG_DATA_HOME="$repo_venv/.local" $INSTALL 2>&1)"; code=$?
[ "$code" -eq 1 ] || { echo "  FAIL exit $code into an existing virtualenv, wanted 1"; fails=$((fails+1)); }
assert "it refuses, naming the virtualenv" "refusing to add cwltool $PIN" "$out"
assert "and naming where" "$repo_venv/.local/flp-docs-plan/venv" "$out"
[ "$(ls -A "$repo_venv/.local/flp-docs-plan/venv")" = "pyvenv.cfg" ] \
  && echo "  ok   it built nothing before refusing" \
  || { echo "  FAIL it wrote into the virtualenv it refused"; fails=$((fails+1)); }

echo
echo "case: PLAN_VENV names a virtualenv that already exists"
existing="$TMP/existing"
mkdir -p "$existing"
: > "$existing/pyvenv.cfg"
out="$(cd "$outside" && PLAN_VENV="$existing" $INSTALL 2>&1)"; code=$?
[ "$code" -eq 1 ] || { echo "  FAIL exit $code into a PLAN_VENV-named virtualenv, wanted 1"; fails=$((fails+1)); }
assert "it refuses there too, naming the pin" "refusing to add cwltool $PIN" "$out"

echo
echo "case: the scripts find the installed virtualenv with nothing exported"
# The export install-runner.sh used to print cannot survive a Bash tool call,
# each of which is a new shell, so discovery of the installed location is what
# closes the gap instead. PATH holds no cwltool here, and CWLTOOL is unset.
find_one() { # find_one <env assignments...>
  env -u CWLTOOL "$@" PATH=/usr/bin:/bin bash -c '
    . "$MARSHAL_LIB_DIR/plan-lib.sh"
    find_cwltool discovery-case >/dev/null 2>&1 || true
    printf "%s" "${CWLTOOL:-}"' _ "$HERE"
}
disc="$TMP/xdg/flp-docs-plan/venv/bin/cwltool"
got="$(find_one PLAN_VENV= XDG_DATA_HOME="$TMP/xdg")"
assert "the default install location is discovered" "$disc" "$got"
got="$(find_one PLAN_VENV="$v1" XDG_DATA_HOME=)"
assert "and so is the one PLAN_VENV names" "$v1/bin/cwltool" "$got"

done_ test-install-runner.sh
