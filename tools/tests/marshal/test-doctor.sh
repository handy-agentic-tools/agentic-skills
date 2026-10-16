#!/usr/bin/env bash
# Gates `marshal doctor`, `--help`, and that the pyproject pin matches cwltool.pin.
eval "$(marshal paths)"
. "$MARSHAL_LIB_DIR/assert-lib.sh"

out="$(marshal --help 2>&1)"; code=$?
[ "$code" -eq 0 ] || { echo "  FAIL --help exit $code"; fails=$((fails+1)); }
assert "help lists check-plan" "check-plan" "$out"
assert "help lists doctor" "doctor" "$out"

out="$(marshal doctor 2>&1)"; code=$?
assert "doctor names cwltool" "cwltool" "$out"
assert "doctor names Graphviz" "Graphviz dot" "$out"
assert "doctor names jq" "jq" "$out"
# A PATH with no jq: it must report it and exit non-zero.
nojq="$TMP/bin"; mkdir -p "$nojq"
for t in bash python3 git node dot; do p="$(command -v $t)" && ln -sf "$p" "$nojq/$t"; done
py="$(command -v marshal)"
out="$(PATH="$nojq" "$(dirname "$py")/python" -c 'import sys;from agentic_skills_tools.marshal.cli import main;sys.exit(main(["doctor"]))' 2>&1)"; code=$?
assert "a missing tool is reported" "MISSING  jq" "$out"
assert "with how to install it" "install:" "$out"
[ "$code" -ne 0 ] && echo "  ok   and the exit is non-zero" || { echo "  FAIL exit 0 with jq missing"; fails=$((fails+1)); }

pin="$(tr -d '[:space:]' < "$MARSHAL_SCRIPTS/cwltool.pin")"
req="$(python3 -c 'import importlib.metadata as m;print(" ".join(m.requires("agentic-skills-tools")))')"
assert "the [marshal] extra pins the same cwltool" "cwltool==$pin" "$req"

out="$(marshal nonsense 2>&1)"; code=$?
[ "$code" -eq 2 ] && echo "  ok   unknown command exits 2" || { echo "  FAIL unknown command exit $code"; fails=$((fails+1)); }

done_ test-doctor.sh
