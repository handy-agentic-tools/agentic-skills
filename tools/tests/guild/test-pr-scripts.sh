#!/usr/bin/env bash
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
command -v jq >/dev/null || { echo "FAIL: jq is not installed"; exit 2; }

TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
fails=0
assert()     { case "$3" in *"$2"*) printf '  ok   %s\n' "$1";; *) printf '  FAIL %s\n       wanted: %s\n       got:    %s\n' "$1" "$2" "$3"; fails=$((fails+1));; esac; }
assert_not() { case "$3" in *"$2"*) printf '  FAIL %s\n       must not contain: %s\n       got: %s\n' "$1" "$2" "$3"; fails=$((fails+1));; *) printf '  ok   %s\n' "$1";; esac; }

mkdir -p "$TMP/bin" "$TMP/fx"
export GH_FIXTURES="$TMP/fx"
cat > "$TMP/bin/gh" <<'STUB'
#!/usr/bin/env bash
# Minimal gh stand-in: canned JSON per endpoint, --jq applied with real jq.
[ "$1" = "repo" ] && { echo "acme/app"; exit 0; }
[ "$1" = "pr" ] && { echo "77"; exit 0; }
endpoint=""; filter=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    api)  shift; endpoint="${1:-}" ;;
    --jq) shift; filter="${1:-}" ;;
  esac
  shift || break
done
case "$endpoint" in
  */pulls/*/comments)  f="$GH_FIXTURES/inline.json" ;;
  */pulls/*/reviews)   f="$GH_FIXTURES/reviews.json" ;;
  */issues/*/comments) f="$GH_FIXTURES/conversation.json" ;;
  */issues/comments/*/reactions) f="$GH_FIXTURES/reactions-issue.json" ;;
  */pulls/comments/*/reactions)  f="$GH_FIXTURES/reactions-pull.json" ;;
  *) echo "gh stub: unknown endpoint $endpoint" >&2; exit 1 ;;
esac
[ -f "$f" ] || { echo "gh stub: no fixture for $endpoint" >&2; exit 1; }
if [ -n "$filter" ]; then jq -r "$filter" < "$f"; else cat "$f"; fi
STUB
chmod +x "$TMP/bin/gh" || { echo "FAIL: cannot make the gh stand-in executable"; exit 2; }
export PATH="$TMP/bin:$PATH"

zero='{"+1":0,"-1":0,"eyes":0,"rocket":0,"confused":0,"heart":0,"hooray":0,"laugh":0}'
python3 - "$TMP/fx" "$zero" <<'PY'
import json, sys
fx, zero = sys.argv[1], json.loads(sys.argv[2])
def c(i, body, **kw):
    d = dict(id=i, path="app/models/photo.rb", line=42, original_line=42,
             subject_type="line", in_reply_to_id=None, user={"login":"reviewer"},
             created_at=f"2026-01-0{i}T00:00:00Z", html_url=f"https://x.invalid/{i}",
             diff_hunk="@@ -1,2 +1,2 @@\n-old\n+new", reactions=dict(zero), body=body)
    d.update(kw); return d

inline = [
    c(1, "root of the thread", reactions=dict(zero, **{"+1": 2, "eyes": 1})),
    c(2, "first reply", in_reply_to_id=1),
    c(3, "reply to the reply", in_reply_to_id=2),
    c(4, "a whole-file note", subject_type="file", line=None, original_line=None),
    c(5, "hunk that already carries a fence",
      diff_hunk="@@ -1,3 +1,3 @@\n-```sh\n+```bash\n echo hi"),
    c(6, "orphan whose parent is not in this page", in_reply_to_id=999),
]
# Two pages, exactly as --paginate delivers them: the root is on page one and its
# reply on page two. A per-page --jq matches no root and renders the reply nowhere.
open(f"{fx}/inline.json", "w").write(
    json.dumps(inline[:1]) + "\n" + json.dumps(inline[1:]))
open(f"{fx}/reviews.json", "w").write(json.dumps([
    {"id": 2001, "user": {"login": "reviewer"}, "state": "COMMENTED",
     "submitted_at": "2026-01-09T00:00:00Z", "body": "a review summary"},
    {"id": 2002, "user": {"login": "reviewer"}, "state": "APPROVED",
     "submitted_at": "2026-01-10T00:00:00Z", "body": ""},
]))
open(f"{fx}/conversation.json", "w").write(json.dumps([
    {"id": 3001, "user": {"login": "author"},
     "created_at": "2026-01-11T00:00:00Z", "body": "a conversation comment"},
]))
open(f"{fx}/reactions-issue.json", "w").write(
    json.dumps([{"content": "+1", "user": {"login": "author"}}]))
open(f"{fx}/reactions-pull.json", "w").write("[]")
PY

( cd "$TMP" && guild pr-dump >/dev/null 2>"$TMP/err0" )
zero=$?
( cd "$TMP" && guild pr-dump 77 acme/app "$TMP/dump.md" >/dev/null 2>"$TMP/err" )
code=$?
dump="$(cat "$TMP/dump.md" 2>/dev/null)"
echo "case: the zero-argument form the triage workflow names"
[ "$zero" -eq 0 ] || { echo "  FAIL exit $zero, wanted 0 ($(cat "$TMP/err0"))"; fails=$((fails+1)); }

echo "case: the dump file"
[ "$code" -eq 0 ] || { echo "  FAIL exit $code, wanted 0 ($(cat "$TMP/err"))"; fails=$((fails+1)); }
assert     "a reaction is a glyph"                  "👍 👀" "$dump"
assert_not "never a count"                          "👍 2" "$dump"
assert     "a line comment carries its line"        "app/models/photo.rb:42" "$dump"
assert     "a descendant is marked and linked"      "↳ app/models/photo.rb" "$dump"
assert     "the reply chain is transitive"          "reply to the reply" "$dump"
assert     "an orphan thread still renders"         "orphan whose parent" "$dump"
assert     "the three anchor prefixes are emitted"  '<a id="r1">' "$dump"
assert     "a review summary gets its own prefix"   '<a id="pullrequestreview-2001">' "$dump"
assert     "a conversation comment likewise"        '<a id="issuecomment-3001">' "$dump"
assert_not "an empty review body is dropped"        "pullrequestreview-2002" "$dump"

file_block="$(printf '%s\n' "$dump" | awk '/id="r4"/{f=1} f&&/^---$/{exit} f')"
assert     "a file comment names the file"      "app/models/photo.rb" "$file_block"
assert_not "and carries no line number"         "photo.rb:" "$file_block"
assert_not "and no diff fence"                  '```diff' "$file_block"

assert "a hunk carrying a fence gets a longer one" '````diff' "$dump"

out="$(guild pr-reactions acme/app pullrequestreview-2001 2>&1)"; code=$?
echo "case: an anchor that carries no reactions by construction"
[ "$code" -eq 0 ] || { echo "  FAIL exit $code, wanted 0"; fails=$((fails+1)); }
assert "says so rather than failing" "NOT-FETCHABLE" "$out"

out="$(guild pr-reactions acme/app not-an-anchor 2>&1)"; code=$?
echo "case: an anchor form nothing recognises"
[ "$code" -eq 1 ] || { echo "  FAIL exit $code, wanted 1"; fails=$((fails+1)); }
assert "reported, never guessed at" "ERROR - unrecognised anchor form" "$out"

out="$(guild pr-reactions acme/app r1 2>/dev/null)"
echo "case: an anchor with no reactions on it"
assert "an empty set is not an empty line" "r1: <none>" "$out"

out="$(guild pr-reactions acme/app issuecomment-3001 2>/dev/null)"
echo "case: the prefix picks the endpoint"
assert "a conversation id goes to issues/comments" "issuecomment-3001: +1:author" "$out"

mv "$TMP/fx/reactions-pull.json" "$TMP/fx/away.json"
out="$(guild pr-reactions acme/app r1 2>&1)"; code=$?
echo "case: the request itself fails"
[ "$code" -eq 1 ] || { echo "  FAIL exit $code, wanted 1"; fails=$((fails+1)); }
assert     "reported as an error"          "r1: ERROR - the request failed" "$out"
assert_not "never a value that reads as a reaction" "r1: <none>" "$out"
mv "$TMP/fx/away.json" "$TMP/fx/reactions-pull.json"

out="$(printf 'r1\nissuecomment-3001' | guild pr-reactions acme/app 2>/dev/null)"
echo "case: a batch whose last line has no newline"
assert "the first anchor is read" "r1: " "$out"
assert "and the last is not lost"  "issuecomment-3001: " "$out"

echo
if [ "$fails" -eq 0 ]; then echo "pr scripts: all assertions pass."; else
  echo "pr scripts: $fails assertion(s) failed."; exit 1; fi
