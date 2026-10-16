cwlVersion: v1.2
class: Workflow
$namespaces:
  plan: https://github.com/filipaldi/flp-agentic-skills/plan#
requirements:
  - class: MultipleInputFeatureRequirement
  - class: SubworkflowFeatureRequirement

label: Open the release notes, which cannot be written before there is a version.

plan:issue: 2
plan:importance: 3
plan:scope: 1
# Both this plan's own path and every path the plan below it claims: the
# collision check reads one document, so a path it reaches only through a
# subworkflow is invisible to it.
plan:paths:
  - CHANGELOG.md
  - VERSION
plan:estimate: 10k

inputs:
  repo:
    type: string
    doc: absolute path of the worktree this plan runs in

steps:

  # The dependency is the step. Nothing says "after #1" anywhere, because a
  # sentence saying it is not something a runner can honour.
  base:
    label: 1-base has finished
    run: 1-base.cwl
    in:
      repo: repo
    out: [versioned]

  notes:
    label: CHANGELOG.md opens with the version that exists
    run: plan-shell.cwl
    in:
      repo: repo
      after: base/versioned
      done_when: {default: "git ls-files --error-unmatch CHANGELOG.md"}
      command:
        default: |
          printf '# %s\n\n- first cut\n' "$(cat VERSION)" > CHANGELOG.md
          git add CHANGELOG.md
          git commit -qm 'open the release notes'
    out: [log]

  notes_exact:
    label: '[1] the release notes open with the version in VERSION'
    plan:tier: 1
    run: plan-shell.cwl
    in:
      repo: repo
      after: notes/log
      command:
        default: |
          head -1 CHANGELOG.md | grep -qxF "# $(cat VERSION)"
    out: [log]

outputs:
  released: {type: File, outputSource: notes_exact/log}
