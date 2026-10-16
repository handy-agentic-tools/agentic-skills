cwlVersion: v1.2
class: CommandLineTool
label: Halt until the named runner has answered, then carry their answer.

# A check nobody can automate. The run halts here with the criterion printed
# until its verdict arrives as a workflow input, so the person's answer is a
# value in the run record rather than something an agent reports having heard.
#
# A FAIL does not stop with the refusal. When `findings` names a file, the
# refusal's text is recorded there - beside the plan, at a path from the
# repository root - and the next run sends that file's contents in as the
# repair step's brief, which is how a verdict reaches the agent it judges.
# The file this run's repair step already consumed is removed on entry,
# whichever way this step answers: a findings file that outlived its repair
# would re-dispatch it on every run.

baseCommand: [bash, -c]
arguments:
  - position: 1
    valueFrom: |
      out="$PWD"
      if [ -n "$4" ] && [ -n "$5" ]; then
        rm -f -- "$4/$5"
      fi
      # Every exit writes log.txt. Without it cwltool reports a missing output
      # instead of the message, and the message is the whole point of the step.
      if [ -z "$0" ]; then
        printf 'HALTED, waiting on %s:\n\n  %s\n\nRerun the same command with --%s pass once it holds, or --%s "<what is wrong>".\n' \
          "$2" "$1" "$3" "$3" | tee "$out/log.txt" >&2
        exit 3
      fi
      if [ "$0" != pass ]; then
        if [ -n "$4" ] && [ -n "$5" ]; then
          printf '%s\n' "$0" > "$4/$5"
        fi
        printf 'REFUSED by %s: %s\n' "$2" "$0" | tee "$out/log.txt" >&2
        if [ -n "$4" ] && [ -n "$5" ]; then
          printf 'findings recorded in %s; rerun the same command and the repair step runs on them\n' "$5" >&2
        fi
        exit 4
      fi
      printf '%s: pass - %s\n' "$2" "$1" > "$out/log.txt"
      cat "$out/log.txt"
  - position: 2
    valueFrom: $(inputs.verdict)
  - position: 3
    valueFrom: $(inputs.criterion)
  - position: 4
    valueFrom: $(inputs.runner)
  - position: 5
    valueFrom: $(inputs.name)
  - position: 6
    valueFrom: $(inputs.repo)
  - position: 7
    valueFrom: $(inputs.findings)
inputs:
  verdict:
    type: string
    default: ""
    doc: empty halts the run; `pass` continues it; anything else refuses it
  criterion:
    type: string
    doc: the observable state the runner is being asked to confirm
  runner:
    type: string
    doc: who answers - neither the lane that planned it nor the lane that built it
  name:
    type: string
    doc: the workflow input this verdict arrives on, for the rerun instruction
  repo:
    type: string
    default: ""
    doc: the worktree the findings file is written in, when findings names one
  findings:
    type: string
    default: ""
    doc: >
      a path from the repository root where a FAIL verdict's findings are
      recorded for the repair step to read on the next run. Empty, or a step
      wiring none, changes nothing: the refusal is printed and the run stops.
  after:
    type: ["null", File, {type: array, items: File}]
    default: null
outputs:
  log:
    type: File
    outputBinding: {glob: log.txt}
