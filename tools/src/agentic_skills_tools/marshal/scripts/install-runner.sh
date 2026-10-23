#!/usr/bin/env bash
# Puts the pinned runner in a virtualenv of the machine's own, outside every
# repository. One install answers every repository on the machine, and a machine
# has no repository in it until somebody clones one, so nothing here asks for a
# checkout. Nothing is installed into the system, no shell profile is edited,
# and deleting the directory it prints undoes the whole thing.
set -uo pipefail
me=install-runner.sh
. "$MARSHAL_LIB_DIR/plan-lib.sh"

# The machine's data directory rather than a repository's `.venv`: that default
# collided with any Python repository's own, and one real run had to be worked
# around by naming PLAN_VENV by hand. PLAN_VENV still overrides both.
venv="${PLAN_VENV:-${XDG_DATA_HOME:-$HOME/.local/share}/flp-docs-plan/venv}"
bin="$venv/bin/cwltool"

# python3 -m venv over an existing virtualenv exits 0 and destroys nothing, so
# without this check pip would add cwltool and its whole dependency tree to that
# environment with no line saying so. pyvenv.cfg is what marks the directory as
# a virtualenv somebody already owns.
if [ ! -x "$bin" ] && [ -f "$venv/pyvenv.cfg" ]; then
  echo "$me: refusing to add cwltool $PIN and its dependency tree to the" \
       "existing virtualenv $venv" >&2
  echo "$me: install cwltool into it by hand, or remove it and run this again" >&2
  exit 1
fi

if [ ! -x "$bin" ]; then
  python3 -m venv "$venv" || { echo "$me: could not create $venv" >&2; exit 1; }
  "$venv/bin/pip" install --quiet --disable-pip-version-check "cwltool==$PIN" \
    || { echo "$me: could not install cwltool==$PIN into $venv" >&2; exit 1; }
fi

got="$("$bin" --version 2>/dev/null | awk '{print $NF}')"
[ "$got" = "$PIN" ] || { echo "$me: $venv holds cwltool $got, wanted $PIN" >&2; exit 1; }

# No export is asked for: each Bash tool call is a new shell, so one would be
# gone by the next call anyway. find_cwltool reads the location below directly.
cat <<EOF
cwltool $PIN is in $venv

The skill's scripts find it there with nothing exported.
CWLTOOL="$bin" overrides, and PLAN_VENV moves the virtualenv.
EOF
