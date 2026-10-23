#!/usr/bin/env bash

set -uo pipefail

LOG="${1:-decisionlog.md}"
[ -r "$LOG" ] || { echo "FAIL: cannot read: $LOG"; exit 2; }

fail=0

ENTRY='^#{2,3} [0-9]+\.'
PREFERRED='^### [0-9]+\.'
ANY_HEADING='^#{2,3} '

strip_fences() {
  awk '
    /^[ \t]*(`{3,}|~{3,})/ {
      match($0, /`{3,}|~{3,}/); d = substr($0, RSTART, RLENGTH)
      ch = substr(d, 1, 1); n = length(d)
      if (!f) { f = 1; opench = ch; openlen = n }
      else if (ch == opench && n >= openlen) { f = 0 }
      next
    }
    !f { print }
    END { exit f ? 1 : 0 }'
}

body=$(mktemp)
if ! strip_fences < "$LOG" > "$body"; then
  echo "FAIL: unclosed \`\`\` or ~~~ fence in $LOG - every entry after it is invisible to both checks"
  rm -f "$body"
  exit 1
fi

count=$(grep -cE "$ENTRY" "$body")
if [ "$count" -eq 0 ]; then
  others=$(grep -cE "$ANY_HEADING" "$body")
  if [ "$others" -gt 0 ]; then
    echo "FAIL: 0 numbered entries ('## N.' or '### N.') in $LOG - $others other headings found. Renumber the ones that are decisions; if none is, this is not a decisionlog. Sources cannot be checked until then."
  else
    echo "FAIL: 0 numbered entries and no '##' or '###' headings at all in $LOG - nothing here to check"
  fi
  fail=1
else
  echo "OK: $count entries"
  preferred=$(grep -cE "$PREFERRED" "$body")
  if [ "$preferred" -ne "$count" ]; then
    echo "WARN: $((count - preferred)) entries sit at '## N.' rather than '### N.'"
  fi
fi

missing=$(ENTRY="$ENTRY" awk '
  $0 ~ ENVIRON["ENTRY"] {if (t != "" && !s) print "MISSING Source: " t; t = $0; s = 0}
  /^\*\*Source:\*\*/ {s++}
  END {if (t != "" && !s) print "MISSING Source: " t}' "$body")
if [ -n "$missing" ]; then
  echo "$missing"
  fail=1
elif [ "$count" -gt 0 ]; then
  echo "OK: every entry sourced"
else
  echo "SKIP: no entries to source-check"
fi

rm -f "$body"
exit $fail
