#!/usr/bin/env bash
set -euo pipefail

PR="${1:-$(gh pr view --json number -q .number)}"
REPO="${2:-$(gh repo view --json nameWithOwner -q .nameWithOwner)}"
OUT="${3:-pr-${PR}-dump.md}"
B='`'
TMP="$(mktemp)"
trap 'rm -f "$TMP"' EXIT

{
  echo "# PR #$PR dump · $REPO"
  echo
  echo "## Inline code comments"
  gh api "repos/$REPO/pulls/$PR/comments" --paginate | jq -rs "
    ( [ .[][] ] ) as \$all
    | ( [ \$all[].id ] ) as \$allids
    | def render:
      ( [ ( .diff_hunk // \"\" | scan(\"${B}+\") | length ) ] | max // 0
        | if . < 3 then 3 else . + 1 end ) as \$n
    | ( \"${B}\" * \$n ) as \$fence
    | \"
<a id=\\\"r\(.id)\\\"></a>
### \(if .in_reply_to_id then \"↳ \" else \"\" end)\(.path)\(if .subject_type == \"file\" then \"\" else \":\(.line // .original_line)\" end)\(.in_reply_to_id as \$p | if \$p and (\$allids | index(\$p)) then \" → [in reply to r\(\$p)](#r\(\$p))\" else \"\" end)

**@\(.user.login)** · \(.created_at) · [comment](\(.html_url))\(
  [ (if .reactions.\"+1\" > 0 then \"👍\" else empty end),
    (if .reactions.\"-1\" > 0 then \"👎\" else empty end),
    (if .reactions.eyes > 0 then \"👀\" else empty end),
    (if .reactions.rocket > 0 then \"🚀\" else empty end),
    (if .reactions.confused > 0 then \"😕\" else empty end),
    (if .reactions.heart > 0 then \"❤️\" else empty end),
    (if .reactions.hooray > 0 then \"🎉\" else empty end),
    (if .reactions.laugh > 0 then \"😄\" else empty end) ]
  | if length > 0 then \" · \" + join(\" \") else \"\" end
)\(if .subject_type == \"file\" then \"\" else \"

\(\$fence)diff
\(.diff_hunk)
\(\$fence)\" end)

\(.body)
\" ;
    def desc(\$p): ( \$all | map(select(.in_reply_to_id == \$p)) | sort_by(.created_at) ) | map(., desc(.id)) | flatten ;
    ( \$all | map(select(.in_reply_to_id == null)) | sort_by(.created_at) ) as \$roots
    | ( \$all | map(select(.in_reply_to_id != null and (.in_reply_to_id as \$p | (\$allids | index(\$p)) == null))) | sort_by(.created_at) ) as \$orphans
    | ( \$roots + \$orphans )
    | to_entries[]
    | .key as \$i | .value as \$root
    | ( [\$root] + desc(\$root.id) | map(render) | join(\"\") )
    | (if \$i > 0 then \"\n---\n\" else \"\" end) + ."

  echo "## Review summaries"
  gh api "repos/$REPO/pulls/$PR/reviews" --paginate --jq "
    .[] | select(.body != \"\") | \"
<a id=\\\"pullrequestreview-\(.id)\\\"></a>
### @\(.user.login) · \(.state) · \(.submitted_at)

\(.body)
\""

  echo "## Conversation"
  gh api "repos/$REPO/issues/$PR/comments" --paginate --jq "
    .[] | \"
<a id=\\\"issuecomment-\(.id)\\\"></a>
### @\(.user.login) · \(.created_at)

\(.body)
\""
} > "$TMP"

mv "$TMP" "$OUT"
echo "wrote $OUT"
