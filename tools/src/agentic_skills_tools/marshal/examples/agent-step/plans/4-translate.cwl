cwlVersion: v1.2
class: Workflow
$namespaces:
  plan: https://github.com/filipaldi/flp-agentic-skills/plan#
requirements:
  - class: MultipleInputFeatureRequirement

label: Give the tool a Slovak greeting, written by an agent rather than prescribed.

# The one shipped plan with an agent step. Its texts live in files beside it
# under `plan:file` - the runner sends their contents, never a path - and
# `reads` names `findings`: a FAIL is recorded in that file, the next run
# sends it as `repair`'s brief, and `reads` consumes the file. So a defect a
# reader found is repaired, not recorded and skipped.

plan:issue: 4
plan:importance: 2
plan:scope: 2
plan:paths:
  - bin/pozdrav
plan:estimate: 40k

inputs:
  repo: string
  # run-plan.sh forwards these two for inputs a plan declares
  claude: {type: string, default: ""}
  home: {type: string, default: ""}
  read_it: {type: string, default: ""}
  greets:
    type: string
    default: |
      test -n "$(bin/pozdrav svete)"
  brief: {type: string, plan:file: write-brief.md}
  repair_brief: {type: string, plan:file: reads-findings.md}
  criterion: {type: string, plan:file: reads-criterion.md}

steps:
  write:
    label: bin/pozdrav greets in Slovak and is committed
    run: plan-build.cwl
    in:
      repo: repo
      claude: claude
      home: home
      model: {default: claude-opus-5}
      mode: {default: bare}
      checks: greets
      done_when: {default: "git ls-files --error-unmatch bin/pozdrav"}
      commit: {default: "pozdrav: greet in Slovak"}
      brief: brief
    out: [log]
  runs:
    label: '[1] bin/pozdrav exits 0 and prints a non-empty line'
    plan:tier: 1
    run: plan-shell.cwl
    in:
      repo: repo
      after: write/log
      command: greets
    out: [log]
  repair:
    label: bin/pozdrav is fixed where a FAIL verdict found it wrong
    run: plan-build.cwl
    in:
      repo: repo
      after: runs/log
      claude: claude
      home: home
      model: {default: claude-opus-5}
      mode: {default: bare}
      checks: greets
      done_when: {default: "test ! -f plans/reads-findings.md"}
      commit: {default: "pozdrav: repair what the reader refused"}
      brief: repair_brief
    out: [log]
  still_runs:
    label: '[1] the repaired bin/pozdrav still exits 0'
    plan:tier: 1
    run: plan-shell.cwl
    in:
      repo: repo
      after: repair/log
      command: greets
    out: [log]
  reads:
    label: '[4] the greeting is Slovak somebody would actually say'
    plan:tier: 4
    plan:runner: a Slovak speaker
    plan:because: no assertion states whether a greeting is idiomatic in a language
    run: plan-verdict.cwl
    in:
      repo: repo
      after: still_runs/log
      verdict: read_it
      name: {default: read_it}
      runner: {default: a Slovak speaker}
      criterion: criterion
      findings: {default: plans/reads-findings.md}
    out: [log]

outputs:
  translated: {type: File, outputSource: reads/log}
