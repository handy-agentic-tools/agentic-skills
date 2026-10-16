set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
fails=0
assert()     { case "$3" in *"$2"*) printf '  ok   %s\n' "$1";; *) printf '  FAIL %s\n       wanted: %s\n       got:    %s\n' "$1" "$2" "$3"; fails=$((fails+1));; esac; }
assert_not() { case "$3" in *"$2"*) printf '  FAIL %s\n       must not contain: %s\n       got: %s\n' "$1" "$2" "$3"; fails=$((fails+1));; *) printf '  ok   %s\n' "$1";; esac; }

done_() { echo; if [ "$fails" -eq 0 ]; then echo "$1: all assertions pass."; else echo "$1: $fails assertion(s) failed."; exit 1; fi }

fence='```bash'
close='```'

jq_() {
  local v
  if ! v="$(printf '%s' "$1" | python3 -c "import json,sys;d=json.load(sys.stdin);print($2)" 2>/dev/null)"; then
    printf 'LOOKUP-FAILED'
  else
    printf '%s' "$v"
  fi
}
