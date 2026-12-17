#!/usr/bin/env bash
# Gates `marshal example`: lists examples, rejects unknown names, runs small-project end to end.
eval "$(marshal paths)"
. "$MARSHAL_LIB_DIR/assert-lib.sh"

out="$(marshal example 2>&1)"; code=$?
[ "$code" -eq 0 ] && echo "  ok   listing exits 0" || { echo "  FAIL listing exit $code"; fails=$((fails+1)); }
assert "listing names small-project" "small-project" "$out"

out="$(marshal example nope 2>&1)"; code=$?
[ "$code" -eq 2 ] && echo "  ok   unknown example exits 2" || { echo "  FAIL unknown example exit $code"; fails=$((fails+1)); }

# Run it with no MARSHAL_* in the environment: the command must supply them.
out="$(env -u MARSHAL_SCRIPTS -u MARSHAL_LIB_DIR -u MARSHAL_PY PLAN_EXAMPLE_DIR="$TMP/ex" marshal example small-project 2>&1)"; code=$?
[ "$code" -eq 0 ] && echo "  ok   small-project exits 0" || { echo "  FAIL small-project exit $code"; echo "$out" | tail -20; fails=$((fails+1)); }
assert "it reaches the end" "the project is at $TMP/ex" "$out"
assert "it validates the plans" "every plan is valid CWL" "$out"

# The seed must ignore the default run dir of every plan, or the run refuses on a dirty tree.
seed="$MARSHAL_SCRIPTS/../examples/small-project/seed"
chk="$TMP/ign"; mkdir -p "$chk/plans/1-greet.plan-run" && git -C "$chk" init -q && cp "$seed/.gitignore" "$chk/"
: > "$chk/plans/1-greet.plan-run/base"
git -C "$chk" check-ignore -q plans/1-greet.plan-run/base \
  && echo "  ok   the seed ignores plans/<stem>.plan-run/" \
  || { echo "  FAIL the seed does not ignore plans/1-greet.plan-run/"; fails=$((fails+1)); }

done_ test-example.sh
