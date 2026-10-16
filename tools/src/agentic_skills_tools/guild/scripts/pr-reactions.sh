#!/usr/bin/env bash
set -euo pipefail

if [ "$#" -ge 1 ]; then
  REPO="$1"; shift
else
  REPO="$(gh repo view --json nameWithOwner -q .nameWithOwner)"
fi

FAILED=0

fetch() {
  local anchor="$1"
  local path id r
  case "$anchor" in
    pullrequestreview-*)
      echo "$anchor: NOT-FETCHABLE - review submissions carry no reactions" >&2
      return
      ;;
    issuecomment-*) id="${anchor#issuecomment-}"; path="issues/comments/$id/reactions" ;;
    r[0-9]*)        id="${anchor#r}";             path="pulls/comments/$id/reactions" ;;
    *)
      echo "$anchor: ERROR - unrecognised anchor form" >&2
      FAILED=1
      return
      ;;
  esac
  if r="$(gh api "repos/$REPO/$path" \
            --jq '[.[] | "\(.content):\(.user.login)"] | join(", ")' 2>/dev/null)"; then
    echo "$anchor: ${r:-<none>}"
  else
    echo "$anchor: ERROR - the request failed" >&2
    FAILED=1
  fi
}

if [ "$#" -ge 1 ]; then
  for anchor in "$@"; do fetch "$anchor"; done
else
  while IFS= read -r anchor || [ -n "$anchor" ]; do
    [ -n "$anchor" ] && fetch "$anchor"
  done
fi

exit "$FAILED"
