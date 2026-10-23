cwlVersion: v1.2
class: Workflow
$namespaces:
  plan: https://github.com/filipaldi/flp-agentic-skills/plan#
requirements:
  - class: MultipleInputFeatureRequirement

label: Give the tool a farewell command, so a session has both ends.

plan:issue: 2
plan:importance: 2
plan:scope: 1
plan:paths:
  - bin/farewell
plan:estimate: 10k

inputs:
  repo:
    type: string
    doc: absolute path of the worktree this plan runs in
  walked:
    type: string
    default: ""
    doc: the verdict of the agent that walked the command

steps:

  farewell:
    label: bin/farewell prints a farewell and exits 0
    run: plan-shell.cwl
    in:
      repo: repo
      done_when: {default: "git ls-files --error-unmatch bin/farewell"}
      command:
        default: |
          mkdir -p bin
          cat > bin/farewell <<'SH'
          #!/usr/bin/env bash
          printf 'goodbye, %s\n' "${1:-world}"
          SH
          chmod +x bin/farewell
          git add bin/farewell
          git commit -qm 'farewell: print a farewell'
    out: [log]

  farewell_exact:
    label: '[1] bin/farewell world prints exactly "goodbye, world"'
    plan:tier: 1
    run: plan-shell.cwl
    in:
      repo: repo
      after: farewell/log
      command:
        default: |
          test "$(bin/farewell world)" = "goodbye, world"
    out: [log]

  walk:
    label: '[3] greet and farewell answer the same arguments the same way'
    plan:tier: 3
    plan:runner: an agent that wrote neither command
    plan:because: the pair is consistent or it is not, and no single assertion states what consistency is here
    run: plan-verdict.cwl
    in:
      after: farewell_exact/log
      verdict: walked
      name: {default: walked}
      runner: {default: an agent that wrote neither command}
      criterion:
        default: run both commands with an argument and with none, and confirm they take arguments the same way
    out: [log]

outputs:
  farewelled: {type: File, outputSource: walk/log}
