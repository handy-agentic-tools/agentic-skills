"""Regenerates the "How review runs" mermaid graph in README.md out of the
workflow scripts, so the graph cannot drift from what the workflows spawn.

What is read at run time and what is not:

- gates 2 to 5: which critic each gate spawns is read out of `workflows/review-gates.js`
  (the `// Gate N:` blocks), so a critic moved between gates moves in the graph.
- the batch size: read out of `const BATCH` in the same file.
- the models: read out of the `model:` line of each `agents/<name>.md` frontmatter.
- gate 1: the script nodes are the DEFAULT_GATE1 suites in `workflows/review-loop.js`,
  so a suite added to gate 1 appears in the graph without a second edit.
- the hub, disposition, scope, reporting and driver texts carry no fact a script
  owns, so they are static here.

Usage:

  skill-maker generate-graph <skill-dir>          print the graph
  skill-maker generate-graph <skill-dir> --write  rewrite the README block

The drift test that pins README.md to this generator is `tools/tests/skill_maker/test_generate_graph.py`,
which `workflows/review-loop.js` runs as part of gate 1.
"""

import re
import sys
from pathlib import Path

GATE_HEADER = re.compile(r"^// Gate (\d+):", re.M)
AGENT_NAME = re.compile(r"'(skill-[a-z0-9-]+)'")
BATCH_DECL = re.compile(r"const BATCH = (\d+)")
GATE1_DECL = re.compile(r"const DEFAULT_GATE1 = \[\n((?:\s*'[^']+',?\n)+)\s*\]")
MODEL_LINE = re.compile(r"^model:\s*(.+?)\s*$", re.M)
TIER_TOKEN = re.compile(r"^agent-tier:\s*([a-z0-9-]+)$")

# Gate 6 and the writer sit outside review-gates.js: the caller spawns both, so
# no workflow file holds their placement. The hub texts carry the why of each
# gate, which no script states either. Both live here on purpose.
GATE_TITLES = {
    1: "automatic",
    2: "scope creep",
    3: "grammar",
    4: "content",
    5: "structure",
    6: "deep review",
}
GATE6_AGENTS = ["skill-deep-critic"]
HUBS = {
    1: "Nothing is judged until what can be<br>measured comes back clean<br>scope: always the whole skill directory",
    2: "The edit stays inside what was agreed<br>an edit nobody asked for is not worth<br>grading, so this runs before every other gate",
    3: "Every rule wears the form its content<br>shape demands, so the form itself tells<br>the reader what kind of thing this is",
    4: "Every section earns its place and<br>delivers what its heading claims",
    5: "What no single section can show:<br>the skeleton, the description that picks<br>this skill, and what repeats across sections",
    6: "One reader with the whole skill in view,<br>for what no per-section agent can see<br>run on request, after gate 1 always, and after<br>gate 2 unless an independent reviewer already checked the diff",
}
GATE1_TAIL_NODE = "script · any suite the subject bundles"

# The label text per critic, without the model (read from the frontmatter) and
# without the batch size (read from BATCH). An agent the workflow spawns that has
# no entry here is a graph this generator cannot draw, so render() raises on it.
AGENT_TEXT = {
    "skill-scope-critic": "one agent for the whole change<br>in: the diff the creator sent<br>in: the agreed delta in review/<br>out: report on anything the edit<br>touched that nobody agreed",
    "skill-grammar-critic": "one agent per batch of {batch} segments<br>judges lead, guard, prohibition,<br>heading, list form",
    "skill-vata-critic": "one agent per batch of {batch} sections<br>A · is there vata or bullshit",
    "skill-heading-critic": "one agent per batch of {batch} sections<br>B · does the heading fit this content",
    "skill-protocol-critic": "one agent per batch of {batch} sections<br>C · should this be a protocol,<br>and does the protocol reach a result",
    "skill-order-critic": "one agent for the whole skill<br>A · section order<br>in: the skeleton extract",
    "skill-siblings-critic": "one agent for the whole skill<br>B · heading fit across siblings<br>in: the skeleton extract",
    "skill-selection-critic": "one agent for the whole skill<br>C · description against every competing skill<br>in: the descriptions extract",
    "skill-duplication-critic": "one agent for the whole skill<br>D · duplicated knowledge, inconsistent axis<br>in: the section summaries only",
    "skill-deep-critic": "one agent for the whole skill",
}

DISPOSITION_AGENT = "Agent · dispose each finding<br>fix it, or drop it against evidence"
DISPOSITION_WORKFLOW = "Workflow · replay each finding's command,<br>drop what does not reproduce,<br>spawn one corrector on what survived"
METER_AGENT = "Agent · did a fix change a file"
METER_WORKFLOW = "Workflow · did a fix change a file"


def gate_agents(gates_js):
    """The critic each gate 2-5 spawns, as {gate number: [agent names, in file order]}.

    Every gate block opens with a `// Gate N:` comment and holds its spawn calls,
    gate 4 its GATE4 array, so the quoted `skill-...` names inside one block are
    that gate's agents. A name the block repeats (gate 4's SUMMARIST restates the
    vata critic) keeps its first position only.
    """
    heads = list(GATE_HEADER.finditer(gates_js))
    if not heads:
        raise ValueError("no `// Gate N:` block found in the gates workflow")
    gates = {}
    for at, match in enumerate(heads):
        number = int(match.group(1))
        body = gates_js[match.end():heads[at + 1].start() if at + 1 < len(heads) else len(gates_js)]
        agents = []
        for name in AGENT_NAME.findall(body):
            if name not in agents:
                agents.append(name)
        gates[number] = agents
    return gates


def agent_models(agents_dir):
    """{agent name: model} out of the `model:` line of each frontmatter.

    A committed brief carries a tier token (`agent-tier: <name>`), not an
    alias - the matrix and replace-tiers.sh own the aliases - so its graph
    label names the tier.
    """
    models = {}
    for path in sorted(agents_dir.glob("*.md")):
        match = MODEL_LINE.search(path.read_text(encoding="utf-8"))
        if match:
            pin = match.group(1)
            tier = TIER_TOKEN.match(pin)
            models[path.stem] = f"agent-tier: {tier.group(1)}" if tier else pin
    return models


def gate1_suites(loop_js):
    """The DEFAULT_GATE1 suites as script file names, in run order."""
    match = GATE1_DECL.search(loop_js)
    if not match:
        raise ValueError("no DEFAULT_GATE1 array found in the loop workflow")
    return [Path(token).name
            for command in re.findall(r"'([^']+)'", match.group(1))
            for token in command.split() if token.endswith(".py")]


def render(skill_dir):
    """The whole mermaid graph, as text, built from the workflow scripts."""
    skill_dir = Path(skill_dir)
    gates_js = (skill_dir / "workflows" / "review-gates.js").read_text(encoding="utf-8")
    loop_js = (skill_dir / "workflows" / "review-loop.js").read_text(encoding="utf-8")
    batch_match = BATCH_DECL.search(gates_js)
    if not batch_match:
        raise ValueError("no `const BATCH = N` found in the gates workflow")
    batch = batch_match.group(1)

    spawned = gate_agents(gates_js)
    models = agent_models(skill_dir / "agents")
    agents = {1: [], **spawned, 6: GATE6_AGENTS}
    for number, names in agents.items():
        for name in names:
            if name not in AGENT_TEXT:
                raise ValueError(f"gate {number} spawns {name}, which the graph has no text for; add it to AGENT_TEXT")
            if name not in models:
                raise ValueError(f"gate {number} spawns {name}, which has no agents/{name}.md model line")

    suites = gate1_suites(loop_js)
    lines = ["flowchart LR"]

    def node_ids(number):
        if number == 1:
            return []
        return [f"g{number}{chr(ord('a') + i)}" for i in range(len(agents[number]))]

    for number in sorted(agents):
        lines.append(f' subgraph gate{number}["Gate {number} · {GATE_TITLES[number]}"]')
        lines.append(f'        g{number}hub{{{{"{HUBS[number]}"}}}}')
        if number == 1:
            for i, script in enumerate(suites):
                lines.append(f'        g1{chr(ord("a") + i)}["script · {script}"]')
            lines.append(f'        g1{chr(ord("a") + len(suites))}["{GATE1_TAIL_NODE}"]')
        else:
            for i, name in enumerate(agents[number]):
                text = AGENT_TEXT[name].format(batch=batch)
                lines.append(f'        g{number}{chr(ord("a") + i)}["{models[name]} · {text}"]')
        lines.append("  end")

    g1_ids = [f"g1{chr(ord('a') + i)}" for i in range(len(suites) + 1)]
    lines.append('    brief["Main agent · diagnoses, decides, writes the brief"] --> wr["skill-writer · drafts the text once per change<br>under the authoring rules pushed in its prompt,<br>before gate 1 - the first write is never the corrector\'s"] --> gate1')
    lines.append('    req["User asks for a deep review"] --> gate1')
    lines.append(f"    g1hub --> {' & '.join(g1_ids)}")
    for number in sorted(agents):
        if number == 1:
            continue
        lines.append(f"    g{number}hub --> {' & '.join(node_ids(number))}")

    lines.append("")
    lines.append(f'    gate1 -- any finding --> disp1["{DISPOSITION_AGENT}"]')
    lines.append(f'    disp1 --> meter1{{"{METER_AGENT}"}}')
    lines.append("    meter1 -- yes --> gate1")
    lines.append("    meter1 -- no, all dropped --> gate2")
    lines.append("    gate1 -- clean --> gate2")
    lines.append('    gate1 -- clean, deep review requested --> indep{"Agent · did an independent reviewer check<br>the diff against the agreed delta"}')
    lines.append("    indep -- no --> gate2")
    lines.append("    indep -- yes --> gate6")
    lines.append("")

    for number in [2, 3, 4]:
        lines.append(f'    gate{number} -- any finding --> disp{number}["{DISPOSITION_WORKFLOW}"]')
        lines.append(f'    disp{number} --> meter{number}{{"{METER_WORKFLOW}"}}')
        lines.append(f"    meter{number} -- yes --> gate1")
        onward = {2: "scope", 3: "gate4", 4: "gate5"}[number]
        lines.append(f"    meter{number} -- no, all dropped --> {onward}")
        if number == 2:
            lines.append("    gate2 -- clean --> scope")
            lines.append("    gate2 -- clean, deep review requested --> gate6")
            lines.append("")
            lines.append('    scope{"Scope · what the agent gates are pointed at"}')
            lines.append('    scope -- optimization run --> sg["Global<br>every file under the subject,<br>round one of any loop run"]')
            lines.append('    scope -- one change, or any round after a fix --> sl["Local · whole files<br>the files the corrector touched,<br>whole, never only the blocks a fix landed in"]')
            lines.append("    sg --> gate3")
            lines.append("    sl --> gate3")
        elif number != 4:
            # Gate 4 has no plain clean edge: its three clean edges name the scope
            # and the frontmatter, and are emitted after this loop.
            lines.append(f"    gate{number} -- clean --> {onward}")
        if number != 4:
            # Gate 4 runs straight into its three clean edges, with no blank between.
            lines.append("")

    lines.append('    gate4 -- clean, global:<br>one summary per section --> gate5')
    lines.append("    gate4 -- clean, local,<br>frontmatter touched --> gate5")
    lines.append('    gate4 -- clean, local,<br>frontmatter untouched:<br>gate 5 does not run --> done["Done · every gate came back clean"]')
    lines.append("")

    lines.append(f'    gate5 -- any finding --> disp5["{DISPOSITION_WORKFLOW}"]')
    lines.append(f'    disp5 --> meter5{{"{METER_WORKFLOW}"}}')
    lines.append("    meter5 -- yes --> gate1")
    lines.append("    meter5 -- no, all dropped --> done")
    lines.append("    gate5 -- clean --> done")
    lines.append("")

    lines.append('    gate6 -- any finding --> disp6["Agent · dispose each finding<br>fix it, or drop it against evidence"]')
    lines.append(f'    disp6 --> meter6{{"{METER_AGENT}"}}')
    lines.append("    meter6 -- yes --> gate1")
    lines.append("    meter6 -- no, all dropped --> done")
    lines.append("    gate6 -- clean --> done")
    lines.append("")

    lines.append('    gate1 --> chat["Reporting · every gate prints its own report straight to chat<br>the agent writes to chat only when the user asks it to"]')
    for number in [2, 3, 4, 5, 6]:
        lines.append(f"    gate{number} --> chat")
    lines.append("")

    lines.append('    wf["Driver · workflows/review-loop.js<br>one round is gate 1, then the agent gates in order<br>a fix at any gate restarts the round at gate 1 - the gates re-run<br>in number order 2 to 5, never the one gate repeating<br>gate 1\'s count is recomputed in JS from the runner\'s bytes<br>a corrector is spawned per gate that found something, one at a time<br>the run ends on zero blocking, two rounds without progress, or the round limit<br>gate 1 before the loop, gate 6 and their dispositions stay the agent\'s"]')
    lines.append("    wf -. spawns .-> gate1 & gate2 & gate3 & gate4 & gate5")
    lines.append("    wf -. spawns, one at a time .-> disp2 & disp3 & disp4 & disp5")
    lines.append("    wf -. measures .-> meter2 & meter3 & meter4 & meter5")
    return "\n".join(lines) + "\n"


def read_readme_block(skill_dir):
    """The mermaid block as it stands in README.md, without the fences."""
    text = (Path(skill_dir) / "README.md").read_text(encoding="utf-8")
    at = text.index("## How review runs")
    open_fence = text.index("```mermaid", at)
    close_fence = text.index("\n```", open_fence)
    return text[open_fence + len("```mermaid\n"):close_fence] + "\n"


def main(argv):
    if len(argv) < 2:
        print(__doc__)
        return 2
    skill_dir = Path(argv[1])
    graph = render(skill_dir)
    if "--write" in argv[2:]:
        readme = skill_dir / "README.md"
        text = readme.read_text(encoding="utf-8")
        at = text.index("## How review runs")
        open_fence = text.index("```mermaid", at) + len("```mermaid\n")
        close_fence = text.index("\n```", open_fence) + 1
        readme.write_text(text[:open_fence] + graph + text[close_fence:], encoding="utf-8")
        print("README.md graph block rewritten.")
        return 0
    if "--check" in argv[2:]:
        current = read_readme_block(skill_dir)
        if current != graph:
            print("README.md graph block is stale; run with --write.")
            return 1
        print("README.md graph block is current.")
        return 0
    sys.stdout.write(graph)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
