#!/usr/bin/env bash
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
CHECK="docs-keeper check-anchors"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fails=0

assert() {
    case "$3" in
        *"$2"*) printf '  ok   %s\n' "$1" ;;
        *) printf '  FAIL %s\n       wanted: %s\n       got:    %s\n' "$1" "$2" "$3"; fails=$((fails + 1)) ;;
    esac
}
assert_not() {
    case "$3" in
        *"$2"*) printf '  FAIL %s\n       must not contain: %s\n       got: %s\n' "$1" "$2" "$3"; fails=$((fails + 1)) ;;
        *) printf '  ok   %s\n' "$1" ;;
    esac
}

mkdir -p "$TMP/ok"
cat > "$TMP/ok/a.md" <<'MD'
# Doc A

Jump to [two](#section-two), to [the explicit target](#Explicit_Target),
to [the accented one](#kapitola-s-háčkami-a-čiarkami) and to [the second repeat](#repeat-1).
Cross-file: [b's heading](b.md#over-here).
A heading that is a filename: [the controller](#application_controllerrb).
A heading carrying its own link: [step three](#step-3-see-the-plan).

A hyphen in a heading survives: [multi](#multi-part-heading).
An empty fragment names the file, not a place in it: [file](b.md#).
No fragment at all still has to name a file that exists: [file again](b.md).
An angle-bracketed destination is a destination: [angled](<b.md#over-here>).
So is one carrying a link title: [titled](b.md#over-here "why it is here").
A single-quoted title is a title too: [sq](b.md#over-here 'why it is here').
So is a parenthesised one: [pt](b.md#over-here (why it is here)).

A rule may quote the form of a link - `[#9](#9-title)` - without owning that anchor.

## Multi-part heading

## Section Two

<a id="Explicit_Target"></a>

## Kapitola s háčkami a čiarkami

## application_controller.rb

## Step 3. See [the plan](plan.md)

## Repeat

## Repeat
MD
cat > "$TMP/ok/b.md" <<'MD'
# Doc B

## Over here
MD
printf '# Doc C\n\nNFD link, NFC heading: [kavarna](#kava\xcc\x81rna).\n\n## Kav\xc3\xa1rna\n' > "$TMP/ok/c.md"
printf '# Doc D\n\nNFC link, NFD heading: [cajovna](#c\xc3\xa1jovna).\nNFC link, NFD id: [id](#\xc3\xa1id).\n\n## Ca\xcc\x81jovna\n\n<a id="a\xcc\x81id"></a>\n' > "$TMP/ok/d.md"

cat > "$TMP/ok/e.md" <<'MD'
# Doc E

A remote fragment is the remote page's: [spec](https://example.invalid/x#no-such-thing).
A mail link likewise: [write](mailto:nobody@example.invalid#no-such-thing).
A skeleton placeholder is not a link: [step](#step-n-<slug>).

## Real heading [and its own link](#no-such-anchor)

A pasted skeleton's example links name nobody's files:

````markdown
- Spec: [spec.md](never-written.md) - what must ship
````
MD

printf '# Doc F\n\nA rule may quote a whole linked path - ``[`plan.md`](plan.md#step-1)`` - without owning it.\n' > "$TMP/ok/f.md"

out="$($CHECK "$TMP/ok" 2>&1)"; code=$?
echo "case: every legal form resolves"
[ "$code" -eq 0 ] || { echo "  FAIL exit $code, wanted 0"; fails=$((fails + 1)); }
assert "counts 17 resolvable links" ": 17 links resolve" "$out"
assert_not "a doubled code span is one span" "plan.md#step-1" "$out"
assert "nothing left unchecked" ", 0 not checked, 0 not resolvable." "$out"
assert_not "inline-code link not counted" "#9-title" "$out"
assert_not "a fenced link is not read"    "never-written.md" "$out"

mkdir -p "$TMP/dead"
cat > "$TMP/dead/a.md" <<'MD'
# Doc Dead

Names a file nobody wrote: [techspec](techspec.md).
Names one, and a place in it: [plan step](plan.md#step-1).
Names code, no fragment, which this script cannot read either way: [code](helper.rb).
A spaced destination needs its brackets, and still names nothing: [brief](<Shape Up - timer.md>).
A reference-style link carries no destination here: [decisionlog][dl].

[dl]: decisionlog.md

## Section
MD

out="$($CHECK "$TMP/dead" 2>&1)"; code=$?
echo "case: a link to a Markdown file that was never written"
[ "$code" -eq 1 ] || { echo "  FAIL exit $code, wanted 1"; fails=$((fails + 1)); }
assert     "reports all three, DEAD not NOT CHECKED" "3 link(s) DEAD" "$out"
assert     "a spaced destination is read"       "Shape Up - timer.md" "$out"
assert_not "a reference-style link is not read" "decisionlog.md" "$out"
assert     "names the fragmentless one"         "a.md:3  techspec.md" "$out"
assert     "names the one with a fragment"      "a.md:4  plan.md#step-1" "$out"
assert     "gives the remedy that exists"       "Write the file, or strike the link." "$out"
assert_not "never sent to a wider root"         "Re-run from a root" "$out"
assert_not "a fragmentless code link is silent" "helper.rb" "$out"

mkdir -p "$TMP/bad"
cat > "$TMP/bad/a.md" <<'MD'
# Doc A

Dead heading slug: [gone](#no-such-heading).
Dead explicit anchor: [gone too](#no-such-id).
A quoted anchor mints nothing: [gone as well](#quoted-only).
A heading that only exists inside a fence is not a heading: [fenced](#pasted-heading).

## Section Two

<a id="real-id"></a>

A rule may quote the form of an anchor - `<a id="quoted-only">` - without minting one.

````markdown
## Pasted heading
````
MD

out="$($CHECK "$TMP/bad" 2>&1)"; code=$?
echo "case: each broken form is caught"
[ "$code" -eq 1 ] || { echo "  FAIL exit $code, wanted 1"; fails=$((fails + 1)); }
assert "reports 4 of 4" "4 of 4 resolvable anchor links do not resolve" "$out"
assert "a quoted anchor mints no target" "a.md:5  #quoted-only" "$out"
assert "names the dead slug" "a.md:3  #no-such-heading" "$out"
assert "names the dead id" "a.md:4  #no-such-id" "$out"
assert "a fenced heading is no target" "a.md:6  #pasted-heading" "$out"

mkdir -p "$TMP/outward/inner"
cat > "$TMP/outward/outside.md" <<'MD'
# Outside

## Target
MD
cat > "$TMP/outward/inner/a.md" <<'MD'
# Inner

Points out of the root: [target](../outside.md#target).
Points at nothing, also out of the root: [nowhere](../outside.md#not-a-heading).
MD

out="$($CHECK "$TMP/outward/inner" 2>&1)"; code=$?
echo "case: an unresolvable link is never reported green"
[ "$code" -eq 0 ] || { echo "  FAIL exit $code, wanted 0"; fails=$((fails + 1)); }
assert "counts them as not checked" "0 links resolve across 1 files, 2 not checked" "$out"
assert "names each one" "a.md:3  ../outside.md#target" "$out"
assert "the file exists, so a wider root is the remedy" "Re-run from a root" "$out"
assert_not "never claims they resolved" "2 links resolve" "$out"

mkdir -p "$TMP/pin/.hidden"
printf '# Hidden\n\n## Anything\n' > "$TMP/pin/.hidden/notes.md"
printf 'x = 1\n' > "$TMP/pin/code.rb"
cat > "$TMP/pin/a.md" <<'MD'
# Doc Pin

Fence-close: [inner](#inner-heading).
Heading shape: [nospace](#nospace).
Seven hashes are no heading: [seven](#seven-hashes).

####### Seven hashes

````markdown
```sh
## Inner heading
```
````

#nospace
MD
cat > "$TMP/pin/b.md" <<'MD'
# Doc Pin B

Not Markdown: [code](code.rb#L1).
Dotted directory: [hidden](.hidden/notes.md#anything).
MD

out="$($CHECK "$TMP/pin" 2>&1)"; code=$?
echo "case: the walk's own boundaries hold"
[ "$code" -eq 1 ] || { echo "  FAIL exit $code, wanted 1"; fails=$((fails + 1)); }
assert "a fence closes only on its own marker" "a.md:3  #inner-heading" "$out"
assert "a heading needs its space" "a.md:4  #nospace" "$out"
assert "a heading stops at six hashes" "a.md:5  #seven-hashes" "$out"
assert "only the three shape links are resolvable" "3 of 3 resolvable anchor links do not resolve" "$out"
assert "a dotted-directory target is outside the walk" "1 link(s) NOT CHECKED" "$out"
assert "a non-Markdown target has no root that resolves it" "1 link(s) NOT RESOLVABLE" "$out"
assert "a non-Markdown target is not resolved" "b.md:3  code.rb#L1" "$out"
assert "a dotted directory is not walked" "b.md:4  .hidden/notes.md#anything" "$out"

mkdir -p "$TMP/torn"
printf '# Torn\n\n```suggestion\nx = 1\n\nAnd a dead link nobody would see: [gone](never-written.md#x).\n' > "$TMP/torn/a.md"

out="$($CHECK "$TMP/torn" 2>&1)"; code=$?
echo "case: a fence that never closes"
[ "$code" -eq 1 ] || { echo "  FAIL exit $code, wanted 1"; fails=$((fails + 1)); }
assert     "the unclosed fence is named"        "a.md:3  opened here, never closed" "$out"
assert     "and the run disowns what follows"   "says nothing about it" "$out"

mkdir -p "$TMP/frozen"
printf '# R\n\n**Source.** [brief.md](brief.md)\n' > "$TMP/frozen/readme.md"
printf '# Brief\n\nVerbatim, and it links [a spike](../elsewhere/notes.md) nobody wrote.\n\n```suggestion\nleft open by the export\n' > "$TMP/frozen/brief.md"
printf '# Dump\n\n<a id="r1001"></a>\n### app/models/timer.rb:14\n\n```suggestion\nalso left open\n' > "$TMP/frozen/pr-9-dump.md"
printf '# CR\n\nLive: [ok](pr-9-dump.md#r1001). Stale: [gone](pr-9-dump.md#r9999).\n' > "$TMP/frozen/CR.md"

out="$($CHECK "$TMP/frozen" 2>&1)"; code=$?
echo "case: files the folder declares immutable"
[ "$code" -eq 1 ] || { echo "  FAIL exit $code, wanted 1"; fails=$((fails + 1)); }
assert     "a stale link INTO the dump is caught" "CR.md:3  pr-9-dump.md#r9999" "$out"
assert_not "the dump's own dead link is not"      "elsewhere/notes.md" "$out"
assert_not "nor either unclosed fence"            "never closed" "$out"
assert_not "and neither is called not-checked"    "NOT CHECKED" "$out"

echo
if [ "$fails" -eq 0 ]; then
    echo "check-anchors.sh: all assertions pass."
else
    echo "check-anchors.sh: $fails assertion(s) failed."
    exit 1
fi
