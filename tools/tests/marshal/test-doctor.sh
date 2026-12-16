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

assert_not "help no longer lists install-runner" "install-runner" "$(marshal --help 2>&1)"
out="$(marshal install-runner 2>&1)"; code=$?
[ "$code" -eq 2 ] && echo "  ok   install-runner is an unknown command" || { echo "  FAIL install-runner exit $code, wanted 2"; fails=$((fails+1)); }
grep -rIq 'install-runner\|PLAN_VENV' "$MARSHAL_SCRIPTS/.." "$MARSHAL_LIB_DIR" \
  && { echo "  FAIL install-runner or PLAN_VENV is still named in the package"; fails=$((fails+1)); } \
  || echo "  ok   the package names no installer of its own"
out="$(PATH=/usr/bin:/bin CWLTOOL= marshal doctor 2>&1)"
assert_not "doctor names no installer of its own" "install-runner" "$out"

# Every plan command is Python with argparse: --help exits 0 and names its own switches.
for c in run-plan validate-plan plan-graph check-plan plan-index plan-mermaid; do
  out="$(marshal $c --help 2>&1)"; code=$?
  [ "$code" -eq 0 ] || { echo "  FAIL $c --help exited $code, wanted 0"; fails=$((fails+1)); }
  assert "$c --help says what it is" "usage:" "$out"
  assert "$c --help names its exit codes" "Exit codes: 0 ok, 1 refusal, 2 usage" "$out"
done

out="$(marshal nonsense 2>&1)"; code=$?
[ "$code" -eq 2 ] && echo "  ok   unknown command exits 2" || { echo "  FAIL unknown command exit $code"; fails=$((fails+1)); }

done_ test-doctor.sh
