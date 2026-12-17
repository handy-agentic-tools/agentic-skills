
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import testrun
from agentic_skills_tools.skill_maker import critic_evidence, run_tokens


def test_selection_extract_always_opens_with_scope(tmp):
    root = Path(tmp) / "skills" / "plain"
    root.mkdir(parents=True)
    (root / "SKILL.md").write_text("---\nname: plain\ndescription: d\n---\n\ntext\n",
                                   encoding="utf-8")
    first = critic_evidence.siblings(root).splitlines()[0]
    testrun.expect("selection scope line", first.startswith("SCOPE:"),
           f"extract opened with {first[:40]!r}")


def test_selection_extract_sees_installed_skills_from_a_clone(tmp):
    root = Path(tmp) / "elsewhere" / "skill-maker"
    root.mkdir(parents=True)
    (root / "SKILL.md").write_text("---\nname: skill-maker\ndescription: d\n---\n",
                                   encoding="utf-8")
    here = testrun.skill_dir()
    if here is None:
        return testrun.skip("test_selection_extract_sees_installed_skills_from_a_clone", "set SKILL_MAKER_DIR to a skill-maker skill checkout")
    def names(d):
        return {l.split("  <--")[0] for l in critic_evidence.siblings(d).splitlines()
                if l.startswith("## ")}
    missing = names(here) - names(root)
    testrun.expect("clone keeps siblings", not missing,
           f"a clone lost {len(missing)} installed entries")


def test_selection_checklist_comes_from_skill_creator(tmp):
    root = Path(tmp) / "skills" / "other"
    root.mkdir(parents=True)
    (root / "SKILL.md").write_text("---\nname: other\ndescription: d\n---\n\ntext\n",
                                   encoding="utf-8")
    out = critic_evidence.siblings(root)
    testrun.expect("checklist from skill-maker", "- [ ]" in out,
           "a subject with no checklist got none of skill-maker's rules")


def test_structure_extract_carries_its_rules(tmp):
    root = Path(tmp) / "skills" / "other"
    root.mkdir(parents=True)
    (root / "SKILL.md").write_text("---\nname: other\ndescription: d\n---\n\n## A\n",
                                   encoding="utf-8")
    out = critic_evidence.skeleton(root)
    testrun.expect("structure rules carried", "A heading names the decision" in out,
           "the skeleton extract carried no rule")


def test_selection_extract_carries_its_rules(tmp):
    root = Path(tmp) / "skills" / "other2"
    root.mkdir(parents=True)
    (root / "SKILL.md").write_text("---\nname: other2\ndescription: d\n---\n", encoding="utf-8")
    testrun.expect("selection rules carried", "- [ ]" in critic_evidence.siblings(root),
           "the descriptions extract carried no rule")


SUBJECT = """---
name: subject
description: Does a thing. Not for another thing.
---

# Subject

**A rule lead that must not reach the Structure critic.** Its why, also stripped.

## A heading

A paragraph body nobody may hand to Structure.

| Column | Column |
|---|---|
| cell | cell |

1. First step
2. Second step

- [ ] A checklist item
"""


def evidence_dir(tmp):
    skills = Path(tmp) / "skills"
    (skills / "subject").mkdir(parents=True)
    (skills / "subject" / "SKILL.md").write_text(SUBJECT, encoding="utf-8")
    (skills / "neighbour").mkdir()
    (skills / "neighbour" / "SKILL.md").write_text(
        "---\nname: neighbour\ndescription: Does a neighbouring thing.\n---\n\n"
        "# Neighbour\n\nA body no Selection critic may read.\n",
        encoding="utf-8",
    )
    return skills / "subject"


def test_structure_evidence_covers_agent_briefs(tmp):
    root = evidence_dir(tmp)
    (root / "agents").mkdir()
    (root / "agents" / "a-critic.md").write_text(
        "# A critic\n\n## What evidence you get\n\nA body.\n", encoding="utf-8")
    out = critic_evidence.skeleton(root)
    testrun.expect("agent brief heading kept", "## What evidence you get" in out, out)
    testrun.expect("agent brief body dropped", "A body." not in out, out)


def test_structure_evidence_keeps_headings(tmp):
    out = critic_evidence.skeleton(evidence_dir(tmp))
    testrun.expect("heading kept", "## A heading" in out, out)


def test_structure_evidence_keeps_numbered_steps(tmp):
    out = critic_evidence.skeleton(evidence_dir(tmp))
    testrun.expect("numbered step kept", "1. First step" in out, out)


def test_structure_evidence_strips_a_numbered_step_body(tmp):
    root = evidence_dir(tmp)
    (root / "SKILL.md").write_text(
        SUBJECT.replace("1. First step",
                        "1. **A step lead.** A why nobody may hand to Structure."),
        encoding="utf-8")
    out = critic_evidence.skeleton(root)
    testrun.expect("step kept", "1. **A step lead.**" in out, out)
    testrun.expect("its why dropped", "nobody may hand to Structure" not in out, out)


def test_structure_evidence_strips_an_unleaded_step_body(tmp):
    root = evidence_dir(tmp)
    (root / "SKILL.md").write_text(
        SUBJECT.replace("1. First step",
                        "1. Run the thing: the why nobody may hand to Structure."),
        encoding="utf-8")
    out = critic_evidence.skeleton(root)
    testrun.expect("step kept", "1. Run the thing" in out, out)
    testrun.expect("its why dropped", "nobody may hand to Structure" not in out, out)


def test_structure_evidence_states_its_own_scope(tmp):
    out = critic_evidence.skeleton(evidence_dir(tmp))
    testrun.expect("scope header present", "SCOPE" in out, out[:400])


def test_structure_evidence_drops_rule_leads(tmp):
    out = critic_evidence.skeleton(evidence_dir(tmp))
    testrun.expect("lead dropped", "must not reach the Structure critic" not in out, out)


def test_structure_evidence_drops_paragraph_bodies(tmp):
    out = critic_evidence.skeleton(evidence_dir(tmp))
    testrun.expect("body dropped", "nobody may hand to Structure" not in out, out)


def test_structure_evidence_drops_tables(tmp):
    out = critic_evidence.skeleton(evidence_dir(tmp))
    testrun.expect("table dropped", "| cell |" not in out, out)


def test_selection_evidence_carries_the_frontmatter_checklist(tmp):
    root = evidence_dir(tmp)
    (root / "SKILL.md").write_text(
        SUBJECT.replace("## A heading",
                        "## What goes in the frontmatter\n\nPreamble prose the critic must not get.\n\n"
                        "- [ ] **Third person.**\n\n## A heading"),
        encoding="utf-8")
    out = critic_evidence.siblings(root, plugin_root=Path(tmp) / "none")
    testrun.expect("checklist carried", "Third person" in out, out)
    testrun.expect("only the boxes", "Preamble prose" not in out, out)
    testrun.expect("no other body line", "A paragraph body nobody may hand to Structure" not in out, out)


def test_selection_evidence_marks_the_subject(tmp):
    out = critic_evidence.siblings(evidence_dir(tmp))
    testrun.expect("subject marked", "SUBJECT" in out, out)
    testrun.expect("subject description present", "Not for another thing." in out, out)


def test_selection_evidence_carries_siblings(tmp):
    out = critic_evidence.siblings(evidence_dir(tmp))
    testrun.expect("sibling present", "Does a neighbouring thing." in out, out)


def test_selection_evidence_carries_no_body(tmp):
    out = critic_evidence.siblings(evidence_dir(tmp))
    testrun.expect("no subject body", "# Subject" not in out, out)
    testrun.expect("no sibling body", "no Selection critic may read" not in out, out)


def plugin_dir(tmp):
    d = Path(tmp) / "plugins" / "cache" / "some-market" / "some-plugin" / "1.0" / "skills" / "twin"
    d.mkdir(parents=True)
    (d / "SKILL.md").write_text(
        "---\nname: subject\ndescription: A plugin skill claiming the same ground.\n---\n\n# Twin\n",
        encoding="utf-8")
    return Path(tmp) / "plugins" / "cache"


def test_selection_evidence_carries_plugin_skills(tmp):
    root = evidence_dir(tmp)
    out = critic_evidence.siblings(root, plugin_root=plugin_dir(tmp))
    testrun.expect("plugin skill present", "A plugin skill claiming the same ground." in out, out)


def test_selection_evidence_marks_which_plugin_a_skill_came_from(tmp):
    root = evidence_dir(tmp)
    out = critic_evidence.siblings(root, plugin_root=plugin_dir(tmp))
    testrun.expect("plugin origin shown", "@some-market" in out, out)


def test_selection_evidence_survives_a_missing_plugin_root(tmp):
    root = evidence_dir(tmp)
    out = critic_evidence.siblings(root, plugin_root=Path(tmp) / "no-such-dir")
    testrun.expect("still lists local siblings", "Does a neighbouring thing." in out, out)


GRAMMAR = """---
name: subject
description: d
---

# Subject

**A rule lead.** Its why, which belongs to the same segment.

## A heading

| Form | Use when |
|---|---|
| Table | the fields match |
| Numbered list | the items run in order |

1. First step
2. Second step

```python
print("fenced")
```

- [ ] A checklist item
- [ ] A second checklist item
"""


def grammar_dir(tmp):
    root = Path(tmp) / "skills" / "subject"
    root.mkdir(parents=True)
    (root / "SKILL.md").write_text(GRAMMAR, encoding="utf-8")
    return root


def texts(entries):
    return [e["text"] for e in entries]


def test_segments_give_a_heading_its_own_entry(tmp):
    out = critic_evidence.segments(grammar_dir(tmp))
    testrun.expect("heading is a segment", "## A heading" in texts(out), texts(out))


def test_segments_keep_a_lead_and_its_why_together(tmp):
    out = critic_evidence.segments(grammar_dir(tmp))
    held = [t for t in texts(out) if "**A rule lead.**" in t]
    testrun.expect("one segment holds the lead", len(held) == 1, texts(out))
    testrun.expect("its why came with it", "belongs to the same segment" in held[0], held)


def test_segments_keep_a_whole_table_in_one_entry(tmp):
    out = critic_evidence.segments(grammar_dir(tmp))
    held = [t for t in texts(out) if "| Form | Use when |" in t]
    testrun.expect("one segment holds the table", len(held) == 1, texts(out))
    testrun.expect("every row came with it", "Numbered list" in held[0], held)


def test_segments_keep_a_whole_list_in_one_entry(tmp):
    out = critic_evidence.segments(grammar_dir(tmp))
    held = [t for t in texts(out) if "1. First step" in t]
    testrun.expect("one segment holds the run", len(held) == 1, texts(out))
    testrun.expect("the second item came with it", "2. Second step" in held[0], held)


def test_segments_split_two_runs_of_unlike_items(tmp):
    out = critic_evidence.segments(grammar_dir(tmp))
    both = [t for t in texts(out) if "1. First step" in t and "- [ ] A checklist item" in t]
    testrun.expect("a numbered run and a checklist are two segments", not both, texts(out))


def test_segments_drop_fenced_code(tmp):
    out = critic_evidence.segments(grammar_dir(tmp))
    testrun.expect("fence dropped", not any('print("fenced")' in t for t in texts(out)),
                   texts(out))


def test_segments_drop_the_frontmatter(tmp):
    out = critic_evidence.segments(grammar_dir(tmp))
    testrun.expect("frontmatter dropped", not any("description: d" in t for t in texts(out)),
                   texts(out))


def test_segments_carry_a_path_and_a_unique_id(tmp):
    out = critic_evidence.segments(grammar_dir(tmp))
    ids = [e["id"] for e in out]
    testrun.expect("every id is unique", len(ids) == len(set(ids)), ids)
    testrun.expect("every entry has four keys",
                   all(set(e) == {"id", "path", "text", "lines"} for e in out), out[:2])
    testrun.expect("path is relative", all(e["path"] == "SKILL.md" for e in out), out[:2])


def test_segments_cover_every_file_the_skill_ships(tmp):
    root = grammar_dir(tmp)
    (root / "references").mkdir()
    (root / "references" / "r.md").write_text("# R\n\n**A referenced rule.** Its why.\n",
                                              encoding="utf-8")
    out = critic_evidence.segments(root)
    testrun.expect("reference file covered",
                   any(e["path"] == "references/r.md" for e in out), out)


def test_segments_print_as_json(tmp):
    root = grammar_dir(tmp)
    import io, json, contextlib
    buf = io.StringIO()
    with contextlib.redirect_stdout(buf):
        critic_evidence.main(["--segments", str(root)])
    loaded = json.loads(buf.getvalue())
    testrun.expect("json is a list", isinstance(loaded, list), buf.getvalue()[:200])
    testrun.expect("segments mode did not fall through to another extract",
                   all(set(e) == {"id", "path", "text", "lines"} for e in loaded), loaded[:2])


SECTIONED = """---
name: subject
description: d
---

# Subject

## How to do a thing

A body under the first heading.

### A nested decision

A body under the nested heading.

## How to do another thing

A body under the second heading.
"""


def section_dir(tmp):
    root = Path(tmp) / "skills" / "subject"
    root.mkdir(parents=True)
    (root / "SKILL.md").write_text(SECTIONED, encoding="utf-8")
    return root


def by_heading(entries, heading):
    return [e for e in entries if e["heading"] == heading]


def test_sections_give_every_heading_an_entry(tmp):
    out = critic_evidence.sections(section_dir(tmp))
    heads = [e["heading"] for e in out]
    testrun.expect("top heading present", "# Subject" in heads, heads)
    testrun.expect("nested heading present", "### A nested decision" in heads, heads)


def test_sections_carry_the_whole_body(tmp):
    out = critic_evidence.sections(section_dir(tmp))
    entry = by_heading(out, "## How to do a thing")[0]
    testrun.expect("body carried", "A body under the first heading." in entry["text"], entry)


def test_sections_stop_at_the_next_heading_of_any_level(tmp):
    out = critic_evidence.sections(section_dir(tmp))
    entry = by_heading(out, "## How to do a thing")[0]
    testrun.expect("nested body not swallowed",
                   "A body under the nested heading." not in entry["text"], entry)


def test_sections_drop_the_frontmatter(tmp):
    out = critic_evidence.sections(section_dir(tmp))
    testrun.expect("frontmatter dropped",
                   not any("description: d" in e["text"] for e in out), out)


def test_sections_id_is_the_file_and_a_slug(tmp):
    out = critic_evidence.sections(section_dir(tmp))
    entry = by_heading(out, "## How to do a thing")[0]
    testrun.expect("id shape", entry["id"] == "SKILL.md#how-to-do-a-thing", entry)
    testrun.expect("path is relative", entry["path"] == "SKILL.md", entry)
    testrun.expect("every entry has five keys",
                   all(set(e) == {"id", "path", "heading", "text", "lines"} for e in out),
                   out[:2])


def test_sections_id_stays_unique_when_two_headings_match(tmp):
    root = section_dir(tmp)
    (root / "SKILL.md").write_text(
        SECTIONED.replace("## How to do another thing", "## How to do a thing"),
        encoding="utf-8")
    out = critic_evidence.sections(root)
    ids = [e["id"] for e in out]
    testrun.expect("ids stay unique", len(ids) == len(set(ids)), ids)


FENCED_SECTION = """---
name: subject
description: d
---

# Subject

## How to format an example

A body before the fence.

```markdown
## Commit message format
Input: Added user authentication
Output: feat(auth): add authentication
```

A body after the fence.

## How to do another thing

A body under the second heading.
"""


def test_sections_keep_a_fenced_block_whole(tmp):
    root = section_dir(tmp)
    (root / "SKILL.md").write_text(FENCED_SECTION, encoding="utf-8")
    entry = by_heading(critic_evidence.sections(root), "## How to format an example")[0]
    testrun.expect("fence opener kept", "```markdown" in entry["text"], entry)
    testrun.expect("fenced text kept", "Input: Added user authentication" in entry["text"], entry)
    testrun.expect("body after the fence kept", "A body after the fence." in entry["text"], entry)


def test_sections_do_not_split_on_a_heading_inside_a_fence(tmp):
    root = section_dir(tmp)
    (root / "SKILL.md").write_text(FENCED_SECTION, encoding="utf-8")
    out = critic_evidence.sections(root)
    heads = [e["heading"] for e in out]
    testrun.expect("fenced heading opened no section",
                   "## Commit message format" not in heads, heads)
    testrun.expect("it stayed in its own section",
                   "## Commit message format" in by_heading(out, "## How to format an example")[0]["text"],
                   out)


def test_sections_cover_every_file_the_skill_ships(tmp):
    root = section_dir(tmp)
    (root / "agents").mkdir()
    (root / "agents" / "a-critic.md").write_text(
        "# A critic\n\n## What evidence you get\n\nA body.\n", encoding="utf-8")
    out = critic_evidence.sections(root)
    entry = [e for e in out if e["path"] == "agents/a-critic.md"
             and e["heading"] == "## What evidence you get"]
    testrun.expect("agent brief section covered", len(entry) == 1, out)
    testrun.expect("its body carried", "A body." in entry[0]["text"], entry)


def test_sections_print_as_json(tmp):
    root = section_dir(tmp)
    import io, json, contextlib
    buf = io.StringIO()
    with contextlib.redirect_stdout(buf):
        critic_evidence.main(["--sections", str(root)])
    loaded = json.loads(buf.getvalue())
    testrun.expect("json is a list", isinstance(loaded, list), buf.getvalue()[:200])
    testrun.expect("sections mode did not fall through to another extract",
                   all(set(e) == {"id", "path", "heading", "text", "lines"} for e in loaded),
                   loaded[:2])


def test_usage_documents_every_mode_the_skill_quotes(tmp):
    usage = critic_evidence.USAGE
    for mode in ("--segments <skill-dir>", "--sections <skill-dir>",
                 "--local <git-rev> <skill-dir>", "--global <skill-dir>"):
        testrun.expect("mode documented",
                       f"skill-maker critic-evidence {mode}" in usage, mode)


HERE = testrun.skill_dir()


def run_mode(argv):
    import io, contextlib
    out, err = io.StringIO(), io.StringIO()
    with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
        code = critic_evidence.main(argv)
    return code, out.getvalue(), err.getvalue()


def test_rules_manifest_covers_every_critic_brief(tmp):
    if HERE is None:
        return testrun.skip("test_rules_manifest_covers_every_critic_brief", "set SKILL_MAKER_DIR to a skill-maker skill checkout")
    # A rule bundle is the canon an agent is pushed to judge or author by, so it belongs
    # to every brief that does either: the critics at the gates, and the writer that
    # drafts the text before gate 1. The loop's other two agents do neither - the runner
    # transports bytes and the corrector applies findings someone else verified - so a
    # bundle for either would be a canon part pushed at an agent with no use for it.
    canon_bound, others = set(), set()
    for path in sorted((HERE / "agents").glob("*.md")):
        name = critic_evidence.frontmatter_fields(path).get("name")
        testrun.expect(f"{path.name} names an agent", bool(name), str(path))
        held = str(name).endswith("-critic") or name == "skill-writer"
        (canon_bound if held else others).add(name)
    listed = set(critic_evidence.RULE_BUNDLES)
    testrun.expect("no canon-bound brief without a bundle",
                   not canon_bound - listed, sorted(canon_bound - listed))
    testrun.expect("no bundle without a brief", not listed - canon_bound, sorted(listed - canon_bound))
    testrun.expect("no bundle for an agent that neither judges nor authors",
                   not others & listed, sorted(others & listed))


def test_rules_every_part_resolves_to_a_canon_heading(tmp):
    _, parts = critic_evidence.canon_parts()
    for agent, bundle in critic_evidence.RULE_BUNDLES.items():
        part = bundle["part"]
        if part is None:
            continue
        testrun.expect(f"{agent} part resolves", part in parts, f"{part!r} not in {sorted(parts)}")


def test_rules_every_reference_path_exists(tmp):
    if HERE is None:
        return testrun.skip("test_rules_every_reference_path_exists", "set SKILL_MAKER_DIR to a skill-maker skill checkout")
    for agent, bundle in critic_evidence.RULE_BUNDLES.items():
        for rel in bundle["references"]:
            testrun.expect(f"{agent} reference exists", (HERE / rel).is_file(), rel)


def test_rules_order_critic_gets_structure_and_the_verdict_contract(tmp):
    if HERE is None:
        return testrun.skip("test_rules_order_critic_gets_structure_and_the_verdict_contract", "set SKILL_MAKER_DIR to a skill-maker skill checkout")
    code, out, _ = run_mode(["--rules", "skill-order-critic", str(HERE)])
    testrun.expect("exit zero", code == 0, code)
    testrun.expect("structure part carried", "## Structure" in out, out[:400])
    testrun.expect("verdict contract carried", "## Which verdict to file" in out, out[:400])
    testrun.expect("its own item named", "Section order" in out, out[:400])
    testrun.expect("process part withheld",
                   "## Process and evidence discipline" not in out, out)
    testrun.expect("selection part withheld", "## Selection" not in out, out)


def test_rules_grammar_critic_carries_the_grammar_reference(tmp):
    if HERE is None:
        return testrun.skip("test_rules_grammar_critic_carries_the_grammar_reference", "set SKILL_MAKER_DIR to a skill-maker skill checkout")
    code, out, _ = run_mode(["--rules", "skill-grammar-critic", str(HERE)])
    testrun.expect("exit zero", code == 0, code)
    grammar = (HERE / "references" / "grammar.md").read_text(encoding="utf-8")
    testrun.expect("path named", "references/grammar.md" in out, out[:400])
    testrun.expect("whole reference carried", grammar.rstrip() in out, out[-400:])


def test_rules_writer_carries_every_part_and_both_files(tmp):
    if HERE is None:
        return testrun.skip("test_rules_writer_carries_every_part_and_both_files", "set SKILL_MAKER_DIR to a skill-maker skill checkout")
    code, out, _ = run_mode(["--rules", "skill-writer", str(HERE)])
    testrun.expect("exit zero", code == 0, code)
    for part in ("## Craft", "## Process and evidence discipline",
                 "## Structure", "## Selection"):
        testrun.expect(f"{part} carried", part in out, out[:400])
    grammar = (HERE / "references" / "grammar.md").read_text(encoding="utf-8")
    testrun.expect("grammar named by path", "references/grammar.md" in out, out[:400])
    testrun.expect("grammar carried whole", grammar.rstrip() in out, out[-400:])
    testrun.expect("a distinctive SKILL.md line landed",
                   "Write one corpus, branching on a harness capability" in out, out[-400:])
    skill = (HERE / "SKILL.md").read_text(encoding="utf-8")
    testrun.expect("SKILL.md carried whole", skill.rstrip() in out, out[-400:])


def test_rules_an_unknown_agent_exits_non_zero(tmp):
    if HERE is None:
        return testrun.skip("test_rules_an_unknown_agent_exits_non_zero", "set SKILL_MAKER_DIR to a skill-maker skill checkout")
    code, out, err = run_mode(["--rules", "skill-no-such-critic", str(HERE)])
    testrun.expect("non-zero exit", code != 0, code)
    testrun.expect("the agent is named", "skill-no-such-critic" in err, err)
    testrun.expect("nothing printed to stdout", not out.strip(), out[:200])


def test_usage_documents_the_rules_mode(tmp):
    testrun.expect("rules documented",
                   "skill-maker critic-evidence --rules <agent-name> <skill-dir>"
                   in critic_evidence.USAGE, critic_evidence.USAGE)


def write_agent(directory, agent_id, rows, meta=None):
    directory.mkdir(parents=True, exist_ok=True)
    path = directory / f"agent-{agent_id}.jsonl"
    path.write_text("".join(json.dumps(r) + "\n" for r in rows), encoding="utf-8")
    if meta is not None:
        (directory / f"agent-{agent_id}.meta.json").write_text(
            json.dumps(meta), encoding="utf-8")
    return path


def assistant_row(request_id, usage):
    return {"type": "assistant", "requestId": request_id, "message": {"usage": usage}}


def usage(inp, creation, read, out):
    return {
        "input_tokens": inp,
        "cache_creation_input_tokens": creation,
        "cache_read_input_tokens": read,
        "output_tokens": out,
    }


def run_tokens_mode(argv):
    import io, contextlib
    out, err = io.StringIO(), io.StringIO()
    with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
        code = run_tokens.main(argv)
    return code, out.getvalue(), err.getvalue()


def test_run_tokens_counts_one_request_once(tmp):
    subagents = Path(tmp) / "session" / "subagents"
    write_agent(subagents, "aaa", [
        assistant_row("req_1", usage(2, 1000, 5000, 3)),
        assistant_row("req_1", usage(2, 1000, 5000, 400)),
    ])
    totals = run_tokens.read_run(subagents)["total"]
    testrun.expect("cache read counted once", totals["cache_read"] == 5000, totals)
    testrun.expect("cache creation counted once", totals["cache_creation"] == 1000, totals)
    testrun.expect("input counted once", totals["input"] == 2, totals)
    testrun.expect("last row's output wins", totals["output"] == 400, totals)


def test_run_tokens_sums_across_requests_and_agents(tmp):
    subagents = Path(tmp) / "session" / "subagents"
    write_agent(subagents, "aaa", [
        assistant_row("req_1", usage(1, 10, 100, 5)),
        assistant_row("req_2", usage(1, 20, 200, 7)),
    ])
    write_agent(subagents, "bbb", [assistant_row("req_3", usage(1, 30, 300, 9))])
    run = run_tokens.read_run(subagents)
    testrun.expect("one row per agent", len(run["agents"]) == 2, run["agents"])
    testrun.expect("total output", run["total"]["output"] == 21, run["total"])
    testrun.expect("total cache read", run["total"]["cache_read"] == 600, run["total"])
    testrun.expect("total is every field summed",
                   run["total"]["total"] == 3 + 60 + 600 + 21, run["total"])


def test_run_tokens_takes_the_session_directory_or_its_subagents_child(tmp):
    session = Path(tmp) / "session"
    write_agent(session / "subagents", "aaa", [assistant_row("req_1", usage(1, 2, 3, 4))])
    outer = run_tokens.read_run(session)["total"]
    inner = run_tokens.read_run(session / "subagents")["total"]
    testrun.expect("same figures either way", outer == inner, (outer, inner))


def test_run_tokens_labels_an_agent_from_its_meta_file(tmp):
    subagents = Path(tmp) / "session" / "subagents"
    write_agent(subagents, "aaa", [assistant_row("req_1", usage(1, 2, 3, 4))],
                meta={"agentType": "skill-vata-critic", "description": "section 3"})
    row = run_tokens.read_run(subagents)["agents"][0]
    testrun.expect("agent type carried", row["agent_type"] == "skill-vata-critic", row)
    testrun.expect("description carried", row["description"] == "section 3", row)


def test_run_tokens_prints_a_per_agent_breakdown_and_a_total(tmp):
    subagents = Path(tmp) / "session" / "subagents"
    write_agent(subagents, "aaa", [assistant_row("req_1", usage(1, 2, 3, 4))],
                meta={"agentType": "skill-order-critic", "description": "skeleton"})
    code, out, _ = run_tokens_mode([str(subagents)])
    testrun.expect("exit zero", code == 0, code)
    testrun.expect("agent named", "skill-order-critic" in out, out)
    testrun.expect("total printed", "TOTAL" in out, out)


def test_run_tokens_help_exits_zero_and_names_the_argument(tmp):
    code, out, _ = run_tokens_mode(["--help"])
    testrun.expect("exit zero", code == 0, code)
    testrun.expect("usage documented",
                   "skill-maker run-tokens <transcript-dir>" in out, out)


def test_run_tokens_reports_a_directory_with_no_agent_transcripts(tmp):
    empty = Path(tmp) / "nothing"
    empty.mkdir()
    code, out, err = run_tokens_mode([str(empty)])
    testrun.expect("non-zero exit", code != 0, code)
    testrun.expect("the directory is named", str(empty) in err, err)
    testrun.expect("nothing printed to stdout", not out.strip(), out[:200])


SCOPED = """---
name: sample
description: d
---

## Alpha

**Do the alpha thing.** Because alpha.

## Beta

**Do the beta thing.** Because beta.

## Gamma

**Do the gamma thing.** Because gamma.
"""


def git(root, *argv):
    import subprocess
    return subprocess.run(["git", "-C", str(root)] + list(argv),
                          capture_output=True, text=True, check=True).stdout


def sample_repo(tmp):
    """A git repo with the subject skill one directory down, one commit in."""
    repo = Path(tmp) / "repo"
    root = repo / "skills" / "sample"
    root.mkdir(parents=True)
    (root / "SKILL.md").write_text(SCOPED, encoding="utf-8")
    git(repo.parent, "init", "-q", str(repo))
    git(repo, "config", "user.email", "t@example.com")
    git(repo, "config", "user.name", "t")
    git(repo, "config", "commit.gpgsign", "false")
    git(repo, "add", "-A")
    git(repo, "commit", "-q", "-m", "first")
    return repo, root


def rewrite(path, old, new):
    text = path.read_text(encoding="utf-8")
    assert old in text, old
    path.write_text(text.replace(old, new), encoding="utf-8")


def test_every_section_carries_the_line_span_it_was_cut_from(tmp):
    _, root = sample_repo(tmp)
    beta = next(s for s in critic_evidence.sections(root) if s["heading"] == "## Beta")
    start, end = beta["lines"]
    body = SCOPED.splitlines()[start - 1:end]
    testrun.expect("span opens on the heading", body[0] == "## Beta", body[:1])
    testrun.expect("span stops before the next heading", "## Gamma" not in body, body)


def test_every_segment_carries_the_line_span_it_was_cut_from(tmp):
    _, root = sample_repo(tmp)
    for seg in critic_evidence.segments(root):
        start, end = seg["lines"]
        testrun.expect("span matches the id", seg["id"].endswith(f"#L{start}"), seg["id"])
        testrun.expect("span is a span", end >= start, seg)


def test_local_keeps_only_the_sections_the_ref_touched(tmp):
    _, root = sample_repo(tmp)
    rewrite(root / "SKILL.md", "Because beta.", "Because beta, and more besides.")
    built = critic_evidence.local_args("HEAD", root)
    headings = sorted(s["heading"] for s in built["extracts"]["sections"])
    testrun.expect("only the edited section", headings == ["## Beta"], headings)
    testrun.expect("scope is local", built["scope"] == "local", built["scope"])


def test_local_keeps_a_section_a_pure_deletion_emptied(tmp):
    _, root = sample_repo(tmp)
    rewrite(root / "SKILL.md", "**Do the beta thing.** Because beta.\n", "")
    built = critic_evidence.local_args("HEAD", root)
    headings = [s["heading"] for s in built["extracts"]["sections"]]
    testrun.expect("the deletion lands in Beta", "## Beta" in headings, headings)


def test_local_cuts_the_segments_to_the_same_hunks(tmp):
    _, root = sample_repo(tmp)
    rewrite(root / "SKILL.md", "Because gamma.", "Because gamma, at length.")
    built = critic_evidence.local_args("HEAD", root)
    texts = [s["text"] for s in built["extracts"]["segments"]]
    testrun.expect("the edited segment survives",
                   any("at length" in t for t in texts), texts)
    testrun.expect("the untouched ones do not",
                   not any("Because alpha" in t for t in texts), texts)


def test_local_sets_frontmatter_touched_only_when_the_frontmatter_moved(tmp):
    _, root = sample_repo(tmp)
    rewrite(root / "SKILL.md", "Because alpha.", "Because alpha, plainly.")
    body_only = critic_evidence.local_args("HEAD", root)
    testrun.expect("a body edit leaves it false",
                   body_only["frontmatterTouched"] is False, body_only["frontmatterTouched"])
    rewrite(root / "SKILL.md", "description: d", "description: d, longer")
    both = critic_evidence.local_args("HEAD", root)
    testrun.expect("a frontmatter edit sets it true",
                   both["frontmatterTouched"] is True, both["frontmatterTouched"])


def test_the_args_object_carries_rules_for_every_gate_agent(tmp):
    _, root = sample_repo(tmp)
    built = critic_evidence.global_args(root)
    missing = [a for a in critic_evidence.GATE_AGENTS if a not in built["rules"]]
    testrun.expect("no gate agent left without rules", not missing, missing)
    testrun.expect("gate 6 is not a gate 2 to 5 agent",
                   "skill-deep-critic" not in built["rules"], sorted(built["rules"]))


def test_global_keeps_every_section_and_says_so(tmp):
    _, root = sample_repo(tmp)
    built = critic_evidence.global_args(root)
    testrun.expect("scope is global", built["scope"] == "global", built["scope"])
    testrun.expect("nothing was cut",
                   len(built["extracts"]["sections"]) == len(critic_evidence.sections(root)),
                   built["extracts"]["sections"])
    testrun.expect("both extracts are text",
                   built["extracts"]["structure"].startswith("=")
                   and built["extracts"]["selection"].startswith("SCOPE:"),
                   list(built["extracts"]))


def test_local_prints_one_json_object_the_workflow_can_take_as_args(tmp):
    _, root = sample_repo(tmp)
    rewrite(root / "SKILL.md", "Because beta.", "Because beta, at length.")
    code, out, err = run_mode(["--local", "HEAD", str(root)])
    testrun.expect("exit zero", code == 0, err)
    built = json.loads(out)
    testrun.expect("subject named", built["subject"] == str(root), built["subject"])
    testrun.expect("every args key present",
                   set(built) >= {"subject", "scope", "extracts", "rules",
                                  "frontmatterTouched"},
                   sorted(built))
    testrun.expect("every extract present",
                   set(built["extracts"]) >= {"structure", "selection",
                                              "segments", "sections"},
                   sorted(built["extracts"]))


if __name__ == "__main__":
    if HERE is None:
        # critic_evidence reads its canon from the skill itself, so most tests need it.
        print("NOT RUN: set SKILL_MAKER_DIR to a skill-maker skill checkout", file=sys.stderr)
        sys.exit(2)
    sys.exit(testrun.main(globals()))
