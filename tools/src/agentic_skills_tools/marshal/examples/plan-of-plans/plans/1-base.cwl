cwlVersion: v1.2
class: Workflow
$namespaces:
  plan: https://github.com/filipaldi/flp-agentic-skills/plan#
requirements:
  - class: MultipleInputFeatureRequirement

label: Give the project a version file, which everything released reads.

plan:issue: 1
plan:importance: 4
plan:scope: 1
plan:paths:
  - VERSION
plan:estimate: 10k

inputs:
  repo:
    type: string
    doc: absolute path of the worktree this plan runs in

steps:

  version:
    label: VERSION exists and is committed
    run: plan-shell.cwl
    in:
      repo: repo
      done_when: {default: "git ls-files --error-unmatch VERSION"}
      command:
        default: |
          printf '0.1.0\n' > VERSION
          git add VERSION
          git commit -qm 'add VERSION'
    out: [log]

  version_exact:
    label: '[1] VERSION reads exactly "0.1.0"'
    plan:tier: 1
    run: plan-shell.cwl
    in:
      repo: repo
      after: version/log
      command:
        default: |
          test "$(cat VERSION)" = 0.1.0
    out: [log]

outputs:
  versioned: {type: File, outputSource: version_exact/log}
