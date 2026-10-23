cwlVersion: v1.2
class: Workflow
$namespaces:
  plan: https://github.com/filipaldi/flp-agentic-skills/plan#
requirements:
  - class: MultipleInputFeatureRequirement

label: Give the tool a greeting command whose wording somebody has read.

plan:issue: 1
plan:importance: 4
plan:scope: 1
plan:paths:
  - bin/greet
plan:estimate: 10k

inputs:
  repo:
    type: string
    doc: absolute path of the worktree this plan runs in
  wording_ok:
    type: string
    default: ""
    doc: the verdict of whoever read the greeting

steps:

  greet:
    label: bin/greet prints a greeting and exits 0
    run: plan-shell.cwl
    in:
      repo: repo
      done_when: {default: "git ls-files --error-unmatch bin/greet"}
      command:
        default: |
          mkdir -p bin
          cat > bin/greet <<'SH'
          #!/usr/bin/env bash
          printf 'hello, %s\n' "${1:-world}"
          SH
          chmod +x bin/greet
          git add bin/greet
          git commit -qm 'greet: print a greeting'
    out: [log]

  greet_exact:
    label: '[1] bin/greet world prints exactly "hello, world"'
    plan:tier: 1
    run: plan-shell.cwl
    in:
      repo: repo
      after: greet/log
      command:
        default: |
          test "$(bin/greet world)" = "hello, world"
    out: [log]

  greet_default:
    label: '[1] bin/greet with no argument greets the world'
    plan:tier: 1
    run: plan-shell.cwl
    in:
      repo: repo
      after: greet/log
      command:
        default: |
          test "$(bin/greet)" = "hello, world"
    out: [log]

  wording:
    label: '[4] the greeting reads the way this project speaks'
    plan:tier: 4
    plan:runner: the user
    plan:because: no assertion can say whether a wording is the project's own
    run: plan-verdict.cwl
    in:
      after: [greet_exact/log, greet_default/log]
      verdict: wording_ok
      name: {default: wording_ok}
      runner: {default: the user}
      criterion:
        default: run bin/greet and confirm the wording reads the way this project speaks
    out: [log]

outputs:
  greeting: {type: File, outputSource: wording/log}
