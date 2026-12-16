cwlVersion: v1.2
class: CommandLineTool
label: Dispatch one step's brief to an agent, with its inputs pinned.

# A CWL step gets a rewritten HOME, so the agent would otherwise find none of
# its settings, and the script below exports the declared one back over it.
# CLAUDE_CONFIG_DIR is deliberately not set beside it: with that variable in the
# environment the binary answers `loggedIn: false` although the keychain holds a
# valid login - measured against claude 2.1.275, the same command differing in
# nothing else. HOME is what points the agent at its settings.
# `claude` is an absolute path because the binary ships inside an app bundle and
# `command -v claude` does not find it.
#
# `mode` is the one trade this tool cannot make for a plan, so it has no default
# and an unnamed one is refused. The two are under `inputs.mode` below.
#
# `skill` arrives as the system prompt, never as a prefix on the brief. The
# old `/flp:<skill>` prefix needed the plugin installed under the HOME the
# agent itself reads, so a wrapper binary running the agent under another HOME
# handed the model the prefix as literal text and the agent ran without the
# skill. The tool resolves the skill's directory itself - the skills_root input
# first, then the skills and the plugins under the declared HOME - and
# dispatches with `--append-system-prompt` carrying the whole SKILL.md under a
# heading that names the directory, plus `--add-dir` opening it. A name that
# resolves to nothing refuses the step: dispatching without the skill runs it
# blind. A ZCode binary, which has no system-prompt flag, gets the same text in
# front of the brief instead.
#
# Every exit path writes log.txt, including the refusals: the output is declared,
# so a path that leaves it missing gets the refusal buried under cwltool's own
# "Did not find output file" error.

baseCommand: [bash, -c]
arguments:
  - position: 1
    valueFrom: |
      out="$PWD"
      refuse() { printf '%s\n' "$1" > "$out/log.txt"; cat "$out/log.txt" >&2; exit "$2"; }
      if [ -z "$1" ]; then
        refuse 'REFUSED: this step dispatches an agent and no binary was named.

      Set PLAN_CLAUDE to the absolute path of the claude binary, or pass --claude.' 5
      fi
      [ -x "$1" ] || refuse "REFUSED: $1 is not executable" 5
      case "$6" in
        bare)    isolation=--bare ;;
        project) isolation= ;;
        *) refuse "REFUSED: this step names no mode this tool knows, and there is no default.

        mode: bare     nothing ambient reaches the agent and the auth is strictly
                       ANTHROPIC_API_KEY or apiKeyHelper, so two runs of one plan
                       are the same run and no subscription can pay for it.

        mode: project  the project's own settings reach the agent and whatever
                       auth the machine already has pays for it, a subscription
                       among them, so a rerun can differ from the first run.

      Got: '$6'" 5 ;;
      esac
      [ -n "$8" ] || refuse 'REFUSED: this step commits its work and names no message for it.

      commit: <what this step lands>

      The plan writes it, because the plan already knows what the step changes.' 5
      brief="$3"
      [ -n "$7" ] && brief="$3

      The command below is run on your work and has to exit 0. It is the
      specification: read what it accepts rather than inferring a shape from
      the paragraphs above, which say what the work is for and not what it
      must look like.

      $7"
      # After the branch above rather than before it: that branch rebuilds the
      # brief out of "$3" instead of appending to it, so a prepend written first
      # is discarded on every step naming a check - which is every agent step a
      # plan writes, the skill-owned ones among them. The skill never touches
      # the brief now: it rides the system prompt, so no rebuild can drop it.
      sources=project
      skill_dir="" skill_text=""
      if [ -n "$9" ]; then
        sname="\${9##*:}"
        [ -n "\${11}" ] && [ -f "\${11}/$sname/SKILL.md" ] \
          && skill_dir="\$(cd -P "\${11}/$sname" 2>/dev/null && pwd)"
        if [ -z "$skill_dir" ] && [ -n "$5" ] && [ -f "$5/.claude/skills/$sname/SKILL.md" ]; then
          skill_dir="\$(cd -P "$5/.claude/skills/$sname" 2>/dev/null && pwd)"
        fi
        if [ -z "$skill_dir" ] && [ -n "$5" ]; then
          hit="\$(find "$5/.claude/plugins" -maxdepth 6 -type f -path "*/$sname/SKILL.md" 2>/dev/null | sed -n 1p)"
          [ -n "$hit" ] && skill_dir="\$(dirname "$hit")"
        fi
        [ -n "$skill_dir" ] && [ -f "$skill_dir/SKILL.md" ] \
          || refuse "REFUSED: this step names the skill $9 and nothing resolves it.

      skill: <plugin>:<name> or <name>, as the plan writes it

      The skill's directory is looked for under, in order: the skills_root
      input, the skills the step's declared home holds, and the plugins under
      that home. A step dispatched without its skill runs blind, so a name
      that resolves to nothing is refused rather than run." 5
        skill_body="\$(cat "$skill_dir/SKILL.md")"
        skill_text="The skill this step runs under is at $skill_dir. Read every path it names against that directory.

      $skill_body"
      fi
      cd "$0" || refuse "no such repository: $0" 1
      [ -n "$5" ] && export HOME="$5"
      if bash -uo pipefail -c "$4" >/dev/null 2>&1; then
        printf 'already done, skipped\n' > "$out/log.txt"
        cat "$out/log.txt"
        exit 0
      fi
      # The flags are read per binary, never assumed. ZCode refuses
      # --setting-sources, --permission-mode, --model and --strict-mcp-config
      # outright (measured against zcode 0.16.9: each answers "Unknown option"),
      # so a claude flag handed to a ZCode binary fails the step before the agent
      # reads the brief. What maps, maps: acceptEdits is ZCode's `--mode edit`
      # and json output is `--json`; `-p` is both binaries' own. What has no
      # equivalent drops, --bare among them, and the agent keeps whatever
      # settings and model its own defaults give it. The binary is told apart by
      # its `--version` line, so a wrapper script around either one is caught.
      bin="$1"; model="$2"; commit_msg="$8"; sandbox="\${10}"
      # `model` passes through verbatim: the person who writes the plan names
      # the model themselves, and this tool carries no mapping of its own -
      # the shared tiers.yaml matrix and its replace script own that.
      if "$bin" --version 2>&1 | grep -qi zcode; then
        # A sandbox names an OS boundary the plan wants its agent inside.
        # ZCode documents none, so honouring the field is impossible and
        # dropping it would dispatch unconfined under the plan's own security
        # claim. Refusing is the only honest reading.
        [ -n "$sandbox" ] && refuse "REFUSED: this step names a sandbox and the binary is ZCode, which has none.

      sandbox: <settings for the agent's OS sandbox, as --settings takes them>

      Claude Code runs a sandboxed Bash whose auto-allow opens exactly the
      working directory for writes and no host the settings did not allow.
      ZCode documents no equivalent, so a sandbox named here is a boundary
      this dispatch cannot hold - refuse rather than run unconfined." 5
        set -- --mode edit --json -p "$brief"
        [ -n "$skill_text" ] && set -- --mode edit --json -p "$skill_text

      $brief"
      else
        set -- $isolation --strict-mcp-config --setting-sources "$sources" \
             --model "$model" --permission-mode acceptEdits \
             --output-format json
        [ -n "$sandbox" ] && set -- "$@" --settings "$sandbox"
        [ -n "$skill_text" ] && set -- "$@" \
             --append-system-prompt "$skill_text" --add-dir "$skill_dir"
        set -- "$@" -p "$brief"
      fi
      "$bin" "$@" > "$out/log.txt" 2>&1
      rc=$?
      # The agent is dispatched under `acceptEdits`, which approves file edits
      # and nothing else, so its own `git` calls are denied. The step commits
      # here instead, and the message came from the plan rather than from it.
      # A refusal appends rather than overwriting: the agent's transcript is the
      # evidence for why it staged nothing, and `refuse` would clobber it. Exit
      # 1 rather than 5, which is this tool's code for a plan that owes a field.
      if [ "$rc" -eq 0 ]; then
        git add -A >> "$out/log.txt" 2>&1
        if git diff --cached --quiet; then
          printf 'REFUSED: the agent exited 0 and staged nothing to commit.\n' >> "$out/log.txt"
          rc=1
        else
          git commit -q -m "$commit_msg" >> "$out/log.txt" 2>&1 || rc=$?
        fi
      fi
      printf '\n--- HEAD %s exit %s\n' "`git rev-parse --verify HEAD 2>/dev/null || echo none`" "$rc" >> "$out/log.txt"
      cat "$out/log.txt"
      exit $rc
  - position: 2
    valueFrom: $(inputs.repo)
  - position: 3
    valueFrom: $(inputs.claude)
  - position: 4
    valueFrom: $(inputs.model)
  - position: 5
    valueFrom: $(inputs.brief)
  - position: 6
    valueFrom: $(inputs.done_when)
  - position: 7
    valueFrom: $(inputs.home)
  - position: 8
    valueFrom: $(inputs.mode)
  - position: 9
    valueFrom: $(inputs.checks)
  - position: 10
    valueFrom: $(inputs.commit)
  - position: 11
    valueFrom: $(inputs.skill)
  - position: 12
    valueFrom: $(inputs.sandbox)
  - position: 13
    valueFrom: $(inputs.skills_root)
inputs:
  repo:
    type: string
  claude:
    type: string
    default: ""
    doc: absolute path of the claude binary; empty refuses rather than guessing
  home:
    type: string
    default: ""
    doc: the HOME the agent reads its settings from, which CWL otherwise rewrites
  model:
    type: string
    doc: pinned per step, so two runs of one plan dispatch the same model
  mode:
    type: string
    default: ""
    doc: >
      which of two trades this step makes, named by the plan because neither is
      the safe one to assume. `bare` adds --bare: nothing ambient reaches the
      agent - no hooks, no plugin sync, no CLAUDE.md discovery - and the auth is
      strictly ANTHROPIC_API_KEY or apiKeyHelper, so the run is reproducible and
      a subscription cannot pay for it. `project` leaves --bare off: the
      project's settings reach the agent and whatever auth the machine already
      has pays for it, a subscription among them, at the cost of that
      reproducibility. Empty, or anything else, is refused.
  brief:
    type: string
    doc: everything the agent is told, written by the plan, never assembled at run time
  commit:
    type: string
    default: ""
    doc: >
      the message this step's commit lands under, written by the plan because
      the plan already knows what the step changes and how that change has to
      land. Empty is refused: the step commits, so a step with no message has
      nowhere to put the work the agent produced.
  checks:
    type: string
    default: ""
    doc: >
      the tier 1 commands that judge this step, appended to the brief so the
      agent reads the specification rather than a paragraph about it. The plan
      declares each command once as its own input and wires that input here and
      into the checking step, which is what keeps the two readings one text.
  skill:
    type: string
    default: ""
    doc: >
      the skill this step's agent runs under, written without its leading slash
      as `<plugin>:<name>` or `<name>`. The tool resolves the skill's directory
      itself and hands the binary the skill's whole SKILL.md as the system
      prompt, with `--add-dir` opening that directory, because a
      `/flp:<skill>` prefix needs the plugin installed under the HOME the
      agent itself reads and a wrapper binary running the agent under another
      HOME hands the model the prefix as literal text. A name that nothing
      resolves is refused. A ZCode binary, which has no system-prompt flag,
      gets the same text in front of the brief. Empty is not refused: most
      steps run under no skill, and the dispatch is unchanged.
  skills_root:
    type: string
    default: ""
    doc: >
      the directory a step's skills are resolved against, absolute, holding
      one directory per skill. It is the first place the tool looks for the
      skill a step names, before the skills and the plugins under the home the
      step declares. A checkout of the skills repository names it, so a plan
      runs against the working tree; empty leaves the resolution to what the
      declared home holds, which is nothing under a wrapper binary that
      rewrote it.
  sandbox:
    type: string
    default: ""
    doc: >
      the sandbox settings the agent's Bash runs under, passed to the binary as
      `--settings` takes them (a JSON string or a file path). `acceptEdits`
      denies every shell call, so a step whose work runs something - a test
      suite, a build - is stuck without it; the sandbox's own auto-allow runs
      Bash inside an OS boundary that writes only to the working directory and
      reaches no host the settings did not allow, which is the one way to open
      running without opening the machine. Empty is not refused: most steps
      write files and nothing more. A ZCode binary is refused on this field -
      it documents no sandbox, and a dropped boundary is a security claim the
      dispatch never held.
  done_when:
    type: string
    doc: >
      a command whose exit 0 says this step has already run, so a rerun skips it.
      Required here rather than optional: a resumed plan would otherwise pay for
      the agent twice and get a second, different diff.
  after:
    type: ["null", File, {type: array, items: File}]
    default: null
outputs:
  log:
    type: File
    outputBinding: {glob: log.txt}
