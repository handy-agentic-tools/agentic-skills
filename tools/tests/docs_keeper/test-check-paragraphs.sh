#!/usr/bin/env bash
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
CHECK="docs-keeper check-paragraphs"

TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
fails=0
assert()     { case "$3" in *"$2"*) printf '  ok   %s\n' "$1";; *) printf '  FAIL %s\n       wanted: %s\n       got:    %s\n' "$1" "$2" "$3"; fails=$((fails+1));; esac; }
assert_not() { case "$3" in *"$2"*) printf '  FAIL %s\n       must not contain: %s\n       got: %s\n' "$1" "$2" "$3"; fails=$((fails+1));; *) printf '  ok   %s\n' "$1";; esac; }

LONG='This paragraph carries one claim and then, without any break the reader can see, it carries a second one as well, which is exactly the shape the rule exists to catch, and it runs past two hundred and fifty characters while doing it, which is the whole point.'
SHORT='This paragraph carries one claim.'
UNDER='This paragraph carries one claim and then, without any break the reader can see, it carries a second one as well, which is exactly the shape the rule exists to catch, and it runs past two hundred and fifty characters while doing it.'

mkdir -p "$TMP/ok"
{ echo '# Doc A'; echo; echo "$SHORT"; } > "$TMP/ok/a.md"
{ echo '# Doc B'; echo
  echo "- $SHORT"
  echo "  - a nested item, also short"
  echo "- another short item"; } > "$TMP/ok/b.md"
{ echo '# Doc F'; echo
  echo "- $UNDER"
  echo "  - a nested item that is its own separate claim."; } > "$TMP/ok/f.md"
{ echo '# Doc C'; echo
  echo "A bare URL is one token: https://example.invalid/a/very/long/path/that/would/blow/the/budget/on/its/own and https://example.invalid/another/equally/long/path/that/nobody/reads/but/every/checker/counts and one more at https://example.invalid/third/long/path/for/good/measure/here."; } > "$TMP/ok/c.md"
{ echo '# Doc I'; echo
  echo "A code span is one token: \`app/controllers/concerns/a_very_long_module_name_here.rb\` and \`app/models/concerns/another_very_long_module_name_here.rb\` and \`lib/tasks/a_third_long_one_to_carry_it_over_the_line.rake\` and \`spec/models/concerns/a_fourth_long_module_name_for_the_budget.rb\`."; } > "$TMP/ok/i.md"
{ printf '# %s\n\n' "$LONG"
  echo '<a id="an-anchor-whose-value-is-long-enough-to-blow-the-budget-if-it-were-ever-counted-as-prose"></a>'
  echo
  echo '| Column | Another |'
  echo "| $LONG | x |"
  echo
  echo '```sh'
  echo "$LONG"
  echo '```'; } > "$TMP/ok/d.md"

{ echo '---'
  echo "name: doc-e"
  echo "description: $LONG"
  echo '---'
  echo
  echo "$SHORT"; } > "$TMP/ok/e.md"

{ echo '# Doc G'; echo; echo '~~~'; echo "$LONG"; echo '~~~'; } > "$TMP/ok/g.md"
{ echo '# Doc H'; echo
  echo "See [check-anchors.sh](../../flp-project-docs/scripts/check-anchors.sh#L42), [plan-doc.md](../../flp-docs-plan/references/plan-doc.md#what-carries-a-units-state) and [check-decisionlog.sh](../../flp-docs-decisionlog/scripts/check-decisionlog.sh#L18) for the rest of it."; } > "$TMP/ok/h.md"

out="$($CHECK "$TMP/ok" 2>&1)"; code=$?
echo "case: nothing over budget"
[ "$code" -eq 0 ] || { echo "  FAIL exit $code, wanted 0"; fails=$((fails+1)); }
assert     "says so out loud"                 "none past 250 characters" "$out"
assert_not "a fenced line is not prose"       "d.md" "$out"
assert_not "a bare URL is one token"          "c.md" "$out"
assert_not "a code span is one token"         "i.md" "$out"
assert_not "frontmatter is not prose"         "e.md" "$out"
assert_not "a tilde fence is not prose"       "g.md" "$out"
assert_not "a mandated destination collapses" "h.md" "$out"

out="$($CHECK "$TMP/ok" 40 2>&1)"; code=$?
echo "case: the same folder against a tighter budget"
[ "$code" -eq 1 ] || { echo "  FAIL exit $code, wanted 1"; fails=$((fails+1)); }
assert "the budget is a flag, not a constant" "past 40 characters" "$out"

mkdir -p "$TMP/over"
{ echo '# Doc A'; echo; echo "$SHORT"; echo; echo "$LONG"; } > "$TMP/over/a.md"
{ echo '# Doc B'; echo
  echo "- $SHORT"
  echo "- $UNDER"
  echo "  A continuation line, which pushes it over the budget."
  echo "- another short item"; } > "$TMP/over/b.md"
{ echo '# Doc C'; echo; echo "> $LONG"; } > "$TMP/over/c.md"

out="$($CHECK "$TMP/over" 2>&1)"; code=$?
echo "case: three paragraphs over budget"
[ "$code" -eq 1 ] || { echo "  FAIL exit $code, wanted 1"; fails=$((fails+1)); }
assert "counts them against the total"  "3 of " "$out"
assert "names the plain paragraph"      "a.md:5" "$out"
assert "names the list item"            "b.md:4" "$out"
assert "a continuation counts with it"  "b.md:4  286" "$out"
assert "names the blockquote"           "c.md:3" "$out"
assert "its marker is not counted"      "c.md:3  258" "$out"
assert "gives the remedy"               "one claim per paragraph" "$out"

mkdir -p "$TMP/pin/.hidden"
{ echo '# Hidden'; echo; echo "$LONG"; } > "$TMP/pin/.hidden/notes.md"
{ echo '# Doc Pin'; echo; echo "$SHORT"; } > "$TMP/pin/a.md"
out="$($CHECK "$TMP/pin" 2>&1)"; code=$?
echo "case: the walk's own boundaries"
[ "$code" -eq 0 ] || { echo "  FAIL exit $code, wanted 0"; fails=$((fails+1)); }
assert_not "a dotted directory is not walked" "notes.md" "$out"

mkdir -p "$TMP/torn"
printf '# Torn\n\n```suggestion\nx = 1\n\n%s\n' "$LONG" > "$TMP/torn/a.md"
out="$($CHECK "$TMP/torn" 2>&1)"; code=$?
echo "case: a fence that never closes"
[ "$code" -eq 1 ] || { echo "  FAIL exit $code, wanted 1"; fails=$((fails+1)); }
assert "the unclosed fence is named"      "a.md:3  opened here, never closed" "$out"

mkdir -p "$TMP/frozen"
printf '# R\n\n**Source.** [brief.md](brief.md)\n' > "$TMP/frozen/readme.md"
printf '# Brief\n\n%s\n' "$LONG" > "$TMP/frozen/brief.md"
printf '# Dump\n\n%s\n' "$LONG" > "$TMP/frozen/pr-9-dump.md"
out="$($CHECK "$TMP/frozen" 2>&1)"; code=$?
echo "case: files the folder declares immutable"
[ "$code" -eq 0 ] || { echo "  FAIL exit $code, wanted 0"; fails=$((fails+1)); }
assert_not "the brief is not reported" "brief.md" "$out"
assert_not "nor the dump"              "pr-9-dump.md" "$out"

out="$($CHECK "$TMP/nowhere" 2>&1)"; code=$?
echo "case: a directory that does not exist"
[ "$code" -eq 2 ] || { echo "  FAIL exit $code, wanted 2"; fails=$((fails+1)); }
assert "says so" "not a directory" "$out"

out="$($CHECK "$TMP/ok" twenty 2>&1)"; code=$?
echo "case: a budget that is not a number"
[ "$code" -eq 2 ] || { echo "  FAIL exit $code, wanted 2"; fails=$((fails+1)); }
assert "says so" "budget must be an integer" "$out"

echo
if [ "$fails" -eq 0 ]; then echo "check-paragraphs.sh: all assertions pass."; else
  echo "check-paragraphs.sh: $fails assertion(s) failed."; exit 1; fi
