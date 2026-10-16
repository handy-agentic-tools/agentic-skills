cwlVersion: v1.2
class: Workflow
$namespaces:
  plan: https://github.com/filipaldi/flp-agentic-skills/plan#
requirements:
  - class: MultipleInputFeatureRequirement

label: Make the README show the commands, and make greet answer --help.

plan:issue: 3
plan:importance: 3
plan:scope: 1
plan:paths:
  - README.md
  - bin/greet
plan:estimate: 10k

inputs:
  repo:
    type: string
    doc: absolute path of the worktree this plan runs in

steps:

  help:
    label: bin/greet answers --help with its usage line
    run: plan-shell.cwl
    in:
      repo: repo
      done_when: {default: "bin/greet --help"}
      command:
        default: |
          cat > bin/greet <<'SH'
          #!/usr/bin/env bash
          if [ "${1:-}" = --help ]; then
            printf 'usage: bin/greet [name]\n'
            exit 0
          fi
          printf 'hello, %s\n' "${1:-world}"
          SH
          chmod +x bin/greet
          git add bin/greet
          git commit -qm 'greet: answer --help'
    out: [log]

  usage:
    label: the README shows both commands
    run: plan-shell.cwl
    in:
      repo: repo
      after: help/log
      done_when: {default: "grep -q 'bin/farewell' README.md"}
      command:
        default: |
          cat > README.md <<'MD'
          # greet

              bin/greet [name]
              bin/farewell [name]
          MD
          git add README.md
          git commit -qm 'readme: show the commands'
    out: [log]

  help_exact:
    label: '[1] bin/greet --help prints exactly "usage: bin/greet [name]"'
    plan:tier: 1
    run: plan-shell.cwl
    in:
      repo: repo
      after: usage/log
      command:
        default: |
          test "$(bin/greet --help)" = "usage: bin/greet [name]"
    out: [log]

  readme_shows_both:
    label: '[1] the README names both commands'
    plan:tier: 1
    run: plan-shell.cwl
    in:
      repo: repo
      after: help_exact/log
      command:
        default: |
          grep -q 'bin/greet' README.md && grep -q 'bin/farewell' README.md
    out: [log]

outputs:
  documented: {type: File, outputSource: readme_shows_both/log}
