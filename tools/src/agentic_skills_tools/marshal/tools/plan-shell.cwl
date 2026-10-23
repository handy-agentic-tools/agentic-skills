cwlVersion: v1.2
class: CommandLineTool
label: Run one command in the repository and let its exit status decide.

# The process exit status is the branch: a non-zero one fails the step, and
# every step downstream of it is skipped because its input never arrives.
# Nothing here asks anybody what the exit code was.
#
# The command travels as a step input `default`, which CWL does not interpolate,
# so `$(...)` and `${...}` reach the shell unchanged. Only the `valueFrom`
# fields below are CWL expressions, and inside one a `$(` would be read by CWL -
# which is why the HEAD line uses backticks.

baseCommand: [bash, -c]
arguments:
  - position: 1
    valueFrom: |
      out="$PWD"
      cd "$0" || { echo "no such repository: $0" >&2; exit 1; }
      if [ -n "$2" ] && bash -uo pipefail -c "$2" >/dev/null 2>&1; then
        printf 'already done, skipped\n' > "$out/log.txt"
        cat "$out/log.txt"
        exit 0
      fi
      bash -uo pipefail -c "$1" > "$out/log.txt" 2>&1
      rc=$?
      printf '\n--- HEAD %s exit %s\n' "`git rev-parse --verify HEAD 2>/dev/null || echo none`" "$rc" >> "$out/log.txt"
      cat "$out/log.txt"
      exit $rc
  - position: 2
    valueFrom: $(inputs.repo)
  - position: 3
    valueFrom: $(inputs.command)
  - position: 4
    valueFrom: $(inputs.done_when)
inputs:
  repo:
    type: string
    doc: absolute path of the worktree the command runs in
  command:
    type: string
    doc: the command, verbatim, as the plan wrote it
  done_when:
    type: string
    default: ""
    doc: >
      a command whose exit 0 says this step has already run, so a rerun skips it.
      Left out, the step always runs, which is right wherever the command is
      idempotent. A broken done_when exits non-zero and the step runs, which is
      the safe direction.
  after:
    type: ["null", File, {type: array, items: File}]
    default: null
    doc: ordering only - the logs of the steps that must finish first
outputs:
  log:
    type: File
    outputBinding: {glob: log.txt}
