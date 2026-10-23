"""Tests for `scripts/generate_graph.py`: the gate parsing off the workflow
file, and the drift test that pins README.md's mermaid block to what the
generator produces from the workflow scripts.
"""

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import testrun
from agentic_skills_tools.skill_maker import generate_graph

GATES_SNIPPET = """const BATCH = 5
// Gate 2: one agent over the whole change.
spawn('skill-scope-critic')
// Gate 4: three agents per batch.
const GATE4 = ['skill-vata-critic', 'skill-heading-critic', 'skill-protocol-critic']
const SUMMARIST = 'skill-vata-critic'
// Gate 5: the whole-skill judgements.
spawn('skill-order-critic')
spawn('skill-siblings-critic')
"""

LOOP_SNIPPET = """const DEFAULT_GATE1 = [
  'python3 scripts/audit_skill.py .',
  'python3 scripts/test_audit_skill.py',
]
"""


def test_gate_agents_read_each_gate_block(tmp):
    gates = generate_graph.gate_agents(GATES_SNIPPET)
    testrun.expect("gate 2 agents", gates.get(2) == ["skill-scope-critic"],
           f"gate 2 held {gates.get(2)}")
    testrun.expect("gate 4 keeps order, drops the SUMMARIST repeat",
           gates.get(4) == ["skill-vata-critic", "skill-heading-critic", "skill-protocol-critic"],
           f"gate 4 held {gates.get(4)}")
    testrun.expect("gate 5 agents", gates.get(5) == ["skill-order-critic", "skill-siblings-critic"],
           f"gate 5 held {gates.get(5)}")


def test_gate_agents_raises_without_gate_blocks(tmp):
    try:
        generate_graph.gate_agents("const nothing = true")
    except ValueError:
        return
    testrun.expect("missing gate blocks raise", False, "no ValueError on a file with no gate comment")


def test_gate1_suites_take_the_py_token(tmp):
    suites = generate_graph.gate1_suites(LOOP_SNIPPET)
    testrun.expect("suites in order", suites == ["audit_skill.py", "test_audit_skill.py"],
           f"suites were {suites}")


def test_render_refuses_an_agent_without_graph_text(tmp):
    root = Path(tmp) / "skill"
    (root / "workflows").mkdir(parents=True)
    (root / "agents").mkdir()
    (root / "workflows" / "review-gates.js").write_text(
        "const BATCH = 5\n// Gate 2: one agent.\nspawn('skill-mystery-critic')\n", encoding="utf-8")
    (root / "workflows" / "review-loop.js").write_text(LOOP_SNIPPET, encoding="utf-8")
    (root / "agents" / "skill-mystery-critic.md").write_text(
        "---\nname: skill-mystery-critic\nmodel: sonnet\n---\n", encoding="utf-8")
    try:
        generate_graph.render(root)
    except ValueError as exc:
        testrun.expect("unknown agent named in the error", "skill-mystery-critic" in str(exc),
               f"error said {exc!r}")
        return
    testrun.expect("unknown agent refused", False, "render drew a graph for an agent it has no text for")


def test_readme_graph_is_current(tmp):
    here = testrun.skill_dir()
    if here is None:
        return testrun.skip("test_readme_graph_is_current", "set SKILL_MAKER_DIR to a skill-maker skill checkout")
    current = generate_graph.read_readme_block(here)
    fresh = generate_graph.render(here)
    testrun.expect("README graph matches the generator", current == fresh,
           "README.md's mermaid block is stale; run `skill-maker generate-graph <skill-dir> --write`")


def test_every_spawned_critic_node_carries_its_model(tmp):
    here = testrun.skill_dir()
    if here is None:
        return testrun.skip("test_every_spawned_critic_node_carries_its_model", "set SKILL_MAKER_DIR to a skill-maker skill checkout")
    rendered = generate_graph.render(here)
    models = generate_graph.agent_models(here / "agents")
    gates_js = (here / "workflows" / "review-gates.js").read_text(encoding="utf-8")
    for number, names in generate_graph.gate_agents(gates_js).items():
        for name in names:
            expected = f'["{models[name]} · '
            testrun.expect(f"gate {number} {name} carries its model", expected in rendered,
                   f"the graph holds no node opening {expected!r}")


if __name__ == "__main__":
    sys.exit(testrun.main(globals()))
