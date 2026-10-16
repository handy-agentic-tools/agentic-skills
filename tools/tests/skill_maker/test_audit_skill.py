
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import testrun
from agentic_skills_tools.skill_maker import audit_skill

def run(root, check):
    found = []
    check(Path(root), lambda kind, msg: found.append((kind, msg)))
    return found


def skill(tmp, skill_md, **extra):
    root = Path(tmp)
    (root / "SKILL.md").write_text(skill_md, encoding="utf-8")
    for rel, body in extra.items():
        p = root / rel.replace("__", "/")
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(body, encoding="utf-8")
    return root


FRONTMATTER = "---\nname: t\ndescription: " + "x " * 200 + "\n---\n\n"


def test_near_the_size_limit_warns_before_the_limit_is_broken(tmp):
    body = "x" * (audit_skill.SKILL_CHAR_WARN + 100)
    root = skill(tmp, body)
    found = run(root, audit_skill.check_sizes)
    testrun.expect("near-limit fires", any(k == "near" for k, _ in found), found)
    testrun.expect("near-limit is not the over-limit finding", not any(k == "size" for k, _ in found), found)


def test_a_small_skill_gets_no_size_finding(tmp):
    root = skill(tmp, "# Small\n\n**A rule.** Its why.\n")
    found = run(root, audit_skill.check_sizes)
    testrun.expect("small skill clean", found == [], found)


def test_size_is_counted_in_characters_not_bytes(tmp):
    body = "·" * (audit_skill.SKILL_CHAR_WARN - 100)
    root = skill(tmp, body)
    found = run(root, audit_skill.check_sizes)
    testrun.expect("a two-byte character counts once", found == [],
           f"graded a {len(body)}-character file by its {len(body.encode())} bytes: {found}")


def test_the_size_finding_carries_a_token_estimate(tmp):
    body = "x" * (audit_skill.SKILL_CHAR_LIMIT + 100)
    root = skill(tmp, body)
    found = run(root, audit_skill.check_sizes)
    msgs = [m for k, m in found if k == "size"]
    testrun.expect("over-limit fires", msgs, found)
    testrun.expect("the finding names characters", all("characters" in m for m in msgs), msgs)
    testrun.expect("the finding carries an estimate", all("~" in m and "tokens" in m for m in msgs), msgs)


def test_the_token_estimate_divides_by_the_named_ratio(tmp):
    body = "x" * 4000
    got = audit_skill.token_estimate(body)
    testrun.expect("estimate follows the ratio", got == 4000 // audit_skill.CHARS_PER_TOKEN,
           f"{got} is not 4000 // {audit_skill.CHARS_PER_TOKEN}")


def test_frontmatter_valid_passes(tmp):
    root = skill(tmp, "---\nname: good-name\ndescription: A fine trigger.\n---\n\n**A rule.** Why.\n")
    testrun.expect("valid frontmatter passes", not run(root, audit_skill.check_frontmatter),
           "flagged a well-formed frontmatter")


def test_frontmatter_name_not_kebab(tmp):
    root = skill(tmp, "---\nname: Bad_Name\ndescription: A trigger.\n---\n\ntext\n")
    testrun.expect("bad name fires", run(root, audit_skill.check_frontmatter), "missed a non-kebab name")


def test_frontmatter_description_too_long(tmp):
    root = skill(tmp, "---\nname: n\ndescription: " + "x" * 1100 + "\n---\n\ntext\n")
    testrun.expect("long description fires", run(root, audit_skill.check_frontmatter),
           "missed a description over 500 chars")


def test_frontmatter_description_over_500_fires(tmp):
    root = skill(tmp, "---\nname: n\ndescription: " + "x" * 600 + "\n---\n\ntext\n")
    msgs = [m for k, m in run(root, audit_skill.check_frontmatter) if "description" in m]
    testrun.expect("description over 500 fires", any("500" in m for m in msgs), msgs)


def test_frontmatter_description_at_500_passes(tmp):
    root = skill(tmp, "---\nname: n\ndescription: " + "x" * 500 + "\n---\n\ntext\n")
    testrun.expect("description at 500 passes", run(root, audit_skill.check_frontmatter) == [],
           run(root, audit_skill.check_frontmatter))


def test_frontmatter_folded_value_measured(tmp):
    body = "---\nname: n\ndescription: start\n  " + "x" * 1100 + "\n---\n\ntext\n"
    root = skill(tmp, body)
    testrun.expect("folded value measured", run(root, audit_skill.check_frontmatter),
           "measured only the first line of a folded description")


def test_frontmatter_block_indicator_is_not_content(tmp):
    body = "---\nname: n\ndescription: >\n  Does a thing: and then another. Use when asked.\n---\n\ntext\n"
    root = skill(tmp, body)
    testrun.expect("block indicator not content", not run(root, audit_skill.check_frontmatter),
           "read YAML's folded-scalar indicator as an angle bracket in the description")


def test_frontmatter_real_angle_bracket_fires(tmp):
    root = skill(tmp, "---\nname: n\ndescription: Fills a <placeholder>. Use when asked.\n---\n\ntext\n")
    testrun.expect("real angle bracket fires", run(root, audit_skill.check_frontmatter),
           "missed an angle bracket in the description text")


def test_frontmatter_unexpected_key(tmp):
    root = skill(tmp, "---\nname: n\ndescription: d\nnonsense: x\n---\n\ntext\n")
    testrun.expect("unexpected key fires", run(root, audit_skill.check_frontmatter),
           "allowed an unknown frontmatter key")


def test_style_findings_are_not_blocking(tmp):
    root = skill(tmp, FRONTMATTER + "**A lead that runs on** into its own why.\n")
    kinds = {k for k, _ in run(root, audit_skill.check_leads)}
    testrun.expect("style is advisory", kinds and not (kinds & audit_skill.BLOCKING_FINDINGS),
           "a style finding was classed as blocking")


def test_frontmatter_findings_are_blocking(tmp):
    root = skill(tmp, "---\nname: Bad_Name\ndescription: A trigger.\n---\n\ntext\n")
    kinds = {k for k, _ in run(root, audit_skill.check_frontmatter)}
    testrun.expect("frontmatter is blocking", kinds & audit_skill.BLOCKING_FINDINGS,
           "a frontmatter finding was not classed as blocking")


def test_block_over_limit(tmp):
    root = skill(tmp, FRONTMATTER + "**Rule.** " + "word " * 80 + "\n")
    testrun.expect("block fires", run(root, audit_skill.check_blocks), "no finding on a 400-char block")


def test_frontmatter_exempt(tmp):
    root = skill(tmp, FRONTMATTER + "**Short rule.** Fine.\n")
    testrun.expect("frontmatter exempt", not run(root, audit_skill.check_blocks),
           "measured the frontmatter description")


def test_fenced_code_exempt(tmp):
    root = skill(tmp, FRONTMATTER + "```\n- Skill path: <path>\n- Task: <prompt>\n```\n")
    testrun.expect("fence exempt", not run(root, audit_skill.check_bullets),
           "flagged bullets inside a code fence")


def test_plain_bullet_fires(tmp):
    root = skill(tmp, FRONTMATTER + "- a plain bullet\n")
    testrun.expect("bullet fires", run(root, audit_skill.check_bullets), "missed a plain bullet")


def test_task_list_allowed(tmp):
    root = skill(tmp, FRONTMATTER + "- [ ] a checklist item\n")
    testrun.expect("task list allowed", not run(root, audit_skill.check_bullets),
           "flagged a task-list item as a plain bullet")


def test_heading_depth(tmp):
    root = skill(tmp, FRONTMATTER + "## A\n\n### B\n\n#### C\n\n### D\n")
    kinds = [k for k, _ in run(root, audit_skill.check_headings)]
    testrun.expect("depth fires", "depth" in kinds, "missed a level-4 heading")


def test_lone_subsection(tmp):
    root = skill(tmp, FRONTMATTER + "## A\n\n### only child\n\ntext\n")
    kinds = [k for k, _ in run(root, audit_skill.check_headings)]
    testrun.expect("lone fires", "lone" in kinds, "missed a heading with one subsection")


def test_why_fires(tmp):
    root = skill(tmp, FRONTMATTER + "**Close every round with one commit.**\n")
    kinds = [k for k, _ in run(root, audit_skill.check_why)]
    testrun.expect("why fires", "why" in kinds, "missed a lead with nothing after it")


def test_why_accepts_a_wrapped_why(tmp):
    root = skill(tmp, FRONTMATTER + "**Close every round with one commit.**\nOtherwise no critic\ncan separate one round from another.\n")
    testrun.expect("wrapped why accepted", not run(root, audit_skill.check_why),
           "flagged a rule whose why wraps to the next line")


def test_why_boundary_exempt(tmp):
    root = skill(tmp, FRONTMATTER + "## What a skill must never contain\n\n**No malware.**\n")
    testrun.expect("boundary exempt", not run(root, audit_skill.check_why),
           "flagged a rule under a boundary heading")


def test_why_fallback_exempt(tmp):
    root = skill(tmp, FRONTMATTER + "**Spawn a subagent per source.** Reading in one context loses the detail.\n\n**Given no subagents, do the reading inline.**\n")
    testrun.expect("fallback exempt", not run(root, audit_skill.check_why),
           "flagged a fallback whose why sits in the rule above it")


def test_why_fires_in_a_section_that_states_no_shared_reason(tmp):
    root = skill(tmp, FRONTMATTER + "## What a gate reports\n\n**Close every round with one commit.**\n")
    kinds = [k for k, _ in run(root, audit_skill.check_why)]
    testrun.expect("why still fires", "why" in kinds,
           "a section with no shared reason stopped reporting a rule with no why")


def test_a_section_reason_covers_every_rule_under_it(tmp):
    body = FRONTMATTER + "## What a gate reports\n\nWhy: one reason every rule here shares.\n\n**Close every round with one commit.**\n"
    root = skill(tmp, body)
    found = run(root, audit_skill.check_why)
    testrun.expect("section reason accepted", found == [],
           f"flagged a rule whose reason sits at the head of its section: {found}")


def test_a_section_reason_reaches_subsections_and_stops_at_the_next_section(tmp):
    body = (FRONTMATTER + "## What a gate reports\n\nWhy: one reason every rule here shares.\n\n"
            "### How a round closes\n\n**Close every round with one commit.**\n\n"
            "## What a gate skips\n\n**Skip the sections the change left alone.**\n")
    root = skill(tmp, body)
    msgs = [m for k, m in run(root, audit_skill.check_why) if k == "why"]
    testrun.expect("reason reaches the subsection", not any("commit" in m for m in msgs), msgs)
    testrun.expect("reason stops at the next section", any("Skip" in m for m in msgs), msgs)


def test_citation_fires(tmp):
    root = skill(tmp, FRONTMATTER + "**Cite nothing outward.** See https://example.com/paper\n")
    kinds = [k for k, _ in run(root, audit_skill.check_citations)]
    testrun.expect("citation fires", "citation" in kinds, "missed an outward URL")


def test_citation_inside_a_fence_exempt(tmp):
    root = skill(tmp, FRONTMATTER + "```\nSee https://example.com/paper\n```\n")
    testrun.expect("fenced citation exempt", not run(root, audit_skill.check_citations),
           "flagged a URL inside a fenced block")


def test_a_heading_over_80_characters_fires(tmp):
    long = "## " + "x" * 81 + "\n"  # heading body exactly 81 chars, one past the hard limit
    root = skill(tmp, FRONTMATTER + long + "text\n")
    msgs = [m for k, m in run(root, audit_skill.check_headings) if k == "headlen"]
    testrun.expect("over-80 heading fires", msgs != [], msgs)


def test_a_heading_at_exactly_80_characters_gets_no_length_finding(tmp):
    body = "## " + "x" * 80 + "\n"  # heading body exactly 80 chars, on the hard limit
    root = skill(tmp, FRONTMATTER + body + "text\n")
    msgs = [m for k, m in run(root, audit_skill.check_headings) if k == "headlen"]
    testrun.expect("80-char heading clean", msgs == [], msgs)


def test_a_heading_one_under_the_limit_gets_no_length_finding(tmp):
    body = "## " + "x" * 79 + "\n"  # heading body exactly 79 chars, one under the hard limit
    root = skill(tmp, FRONTMATTER + body + "text\n")
    msgs = [m for k, m in run(root, audit_skill.check_headings) if k == "headlen"]
    testrun.expect("79-char heading clean", msgs == [], msgs)


def test_a_60_character_heading_at_the_optimum_is_clean(tmp):
    body = "## " + "x" * 60 + "\n"  # heading body exactly 60 chars, the optimum
    root = skill(tmp, FRONTMATTER + body + "text\n")
    msgs = [m for k, m in run(root, audit_skill.check_headings) if k == "headlen"]
    testrun.expect("60-char heading clean", msgs == [], msgs)


def test_heading_shape(tmp):
    root = skill(tmp, FRONTMATTER + "## The refactoring protocol\n\ntext\n")
    kinds = [k for k, _ in run(root, audit_skill.check_headings)]
    testrun.expect("headshape fires", "headshape" in kinds,
           "missed a heading whose opening word is not in HEAD_OPEN")


def test_heading_shape_named_part_exempt(tmp):
    root = skill(tmp, FRONTMATTER + "## Craft\n\nYour part is `## Craft`.\n")
    kinds = [k for k, _ in run(root, audit_skill.check_headings)]
    testrun.expect("named part exempt", "headshape" not in kinds,
           "flagged a heading cited elsewhere as a name")


BUNDLES = (
    'CRAFT_PART = "## Craft"\n'
    'RULE_BUNDLES = {\n'
    '    "skill-grammar-critic": {"part": CRAFT_PART, "items": [], "references": []},\n'
    '}\n'
)


def bundled(tmp, body, code=BUNDLES, **files):
    root = skill(tmp, body)
    (root / "scripts").mkdir(exist_ok=True)
    if code is not None:
        (root / "scripts" / "critic_evidence.py").write_text(code, encoding="utf-8")
    for rel, text in files.items():
        p = root / rel
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(text, encoding="utf-8")
    return root


def test_heading_shape_code_named_part_exempt(tmp):
    root = bundled(tmp, FRONTMATTER + "## Craft\n\ntext\n")
    kinds = [k for k, _ in run(root, audit_skill.check_headings)]
    testrun.expect("code-named part exempt", "headshape" not in kinds,
           "flagged a heading the skill's own RULE_BUNDLES addresses by name")


def test_heading_shape_still_fires_without_a_code_reference(tmp):
    root = bundled(tmp, FRONTMATTER + "## Craft\n\n## The refactoring protocol\n\ntext\n")
    msgs = [m for k, m in run(root, audit_skill.check_headings) if k == "headshape"]
    testrun.expect("unaddressed heading still fires", any("refactoring" in m for m in msgs), msgs)


def test_an_agent_file_a_rule_bundle_keys_is_not_an_orphan(tmp):
    root = bundled(tmp, FRONTMATTER + "**A rule.** Nothing in the docs points anywhere.\n",
                   **{"agents/skill-grammar-critic.md": "# critic\n"})
    msgs = [m for k, m in run(root, audit_skill.check_links) if k == "orphan"]
    testrun.expect("keyed agent file is not an orphan",
           not any("skill-grammar-critic" in m for m in msgs),
           f"reported a file the skill's own RULE_BUNDLES names as unreferenced: {msgs}")


def test_a_file_no_rule_bundle_names_is_still_an_orphan(tmp):
    root = bundled(tmp, FRONTMATTER + "**A rule.** Nothing in the docs points anywhere.\n",
                   **{"agents/skill-ghost-critic.md": "# ghost\n"})
    msgs = [m for k, m in run(root, audit_skill.check_links) if k == "orphan"]
    testrun.expect("unnamed file still an orphan", any("skill-ghost-critic" in m for m in msgs), msgs)


def test_a_subject_with_no_rule_bundles_is_read_as_before(tmp):
    root = bundled(tmp, FRONTMATTER + "## Craft\n\n**A rule.** Nothing points anywhere.\n",
                   code=None, **{"scripts/helper.py": "# helper.py does its own thing\n"})
    heads = [k for k, _ in run(root, audit_skill.check_headings)]
    links = [m for k, m in run(root, audit_skill.check_links) if k == "orphan"]
    testrun.expect("no bundles, heading still fires", "headshape" in heads, heads)
    testrun.expect("no bundles, orphan still fires", any("helper.py" in m for m in links), links)


def test_the_audit_reads_rule_bundles_without_importing_the_subject(tmp):
    root = bundled(tmp, FRONTMATTER + "## Craft\n\ntext\n",
                   code='raise SystemExit("imported")\n' + BUNDLES)
    kinds = [k for k, _ in run(root, audit_skill.check_headings)]
    testrun.expect("subject code is parsed, not run", "headshape" not in kinds,
           "either executed the subject's module or missed its RULE_BUNDLES")


def test_the_audit_runs_standalone_from_any_directory(tmp):
    here = testrun.skill_dir()
    if here is None:
        return testrun.skip("test_the_audit_runs_standalone_from_any_directory", "set SKILL_MAKER_DIR to a skill-maker skill checkout")
    proc = subprocess.run(testrun.command() + ["audit", str(here)],
                          cwd=tmp, capture_output=True, text=True)
    testrun.expect("skill-maker audit runs standalone",
                   proc.returncode in (0, 1) and not proc.stderr.strip(), proc.stderr[-300:])


def test_marker_in_backticks_exempt(tmp):
    root = skill(tmp, FRONTMATTER + "**No `TODO` markers survive.** They mean unfinished.\n")
    testrun.expect("marker exempt", not run(root, audit_skill.check_markers),
           "flagged a marker named inside backticks")


def test_marker_bare_fires(tmp):
    root = skill(tmp, FRONTMATTER + "Section TODO: write this later.\n")
    testrun.expect("marker fires", run(root, audit_skill.check_markers), "missed a bare TODO")


def test_lead_must_close(tmp):
    root = skill(tmp, FRONTMATTER + "**Reference files clearly** with guidance on when.\n")
    testrun.expect("lead fires", run(root, audit_skill.check_leads),
           "missed a command running past its bold lead")


def test_lead_closed_is_fine(tmp):
    root = skill(tmp, FRONTMATTER + "**Close the sentence inside the bold.** Then explain.\n")
    testrun.expect("closed lead passes", not run(root, audit_skill.check_leads),
           "flagged a properly closed bold lead")


def test_lead_name_list_exempt(tmp):
    root = skill(tmp, FRONTMATTER + "**Over-asking**, **Laundering** and **Caving** need the trail.\n")
    testrun.expect("name list exempt", not run(root, audit_skill.check_leads),
           "flagged a sentence that opens with bold names")


def test_lead_indented_paragraph_is_checked(tmp):
    root = skill(tmp, FRONTMATTER + "1. A step.\n\n   **A rule that runs on**, and its why.\n")
    testrun.expect("indented lead fires", run(root, audit_skill.check_leads),
           "missed a command running past its bold lead inside a list item")


def test_lead_list_item_label_exempt(tmp):
    root = skill(tmp, FRONTMATTER + "1. **Metadata** - always in context.\n2. **Body** - on trigger.\n")
    testrun.expect("list item label exempt", not run(root, audit_skill.check_leads),
           "flagged a bold label naming a list item")


def test_bare_filename_not_a_reference(tmp):
    root = skill(tmp, FRONTMATTER + "**Bundle it.** Write it once as `create_docx.py`.\n")
    kinds = [k for k, _ in run(root, audit_skill.check_links)]
    testrun.expect("bare filename ignored", "dangling" not in kinds,
           "treated a bare filename in prose as a broken reference")


def test_dangling_path_fires(tmp):
    root = skill(tmp, FRONTMATTER + "**Read it.** See `references/missing.md`.\n")
    kinds = [k for k, _ in run(root, audit_skill.check_links)]
    testrun.expect("dangling fires", "dangling" in kinds, "missed a reference to a file that isn't there")


def test_self_reference_is_not_a_reference(tmp):
    root = skill(tmp, FRONTMATTER + "**A rule.** Nothing in the docs points anywhere.\n")
    (root / "scripts").mkdir()
    (root / "scripts" / "helper.py").write_text("# helper.py does its own thing\n", encoding="utf-8")
    kinds = [k for k, _ in run(root, audit_skill.check_links)]
    testrun.expect("self-reference ignored", "orphan" in kinds,
           "counted a file's mention of itself as an inbound reference")


def test_sibling_skill_reference_resolves(tmp):
    family = Path(tmp)
    sibling = family / "other-skill"
    (sibling / "references").mkdir(parents=True)
    (sibling / "SKILL.md").write_text("---\nname: other-skill\ndescription: d\n---\n\ntext\n", encoding="utf-8")
    (sibling / "references" / "shared.md").write_text("# shared\n", encoding="utf-8")
    root = family / "this-skill"
    root.mkdir()
    (root / "SKILL.md").write_text(
        FRONTMATTER + "**Read it once.** See `other-skill/references/shared.md`.\n", encoding="utf-8")
    kinds = [k for k, _ in run(root, audit_skill.check_links)]
    testrun.expect("sibling reference resolves", "dangling" not in kinds,
           "reported a live sibling-skill reference as dangling")


def test_missing_sibling_reference_still_fires(tmp):
    root = Path(tmp) / "this-skill"
    root.mkdir()
    (root / "SKILL.md").write_text(
        FRONTMATTER + "**Read it once.** See `no-such-skill/references/shared.md`.\n", encoding="utf-8")
    kinds = [k for k, _ in run(root, audit_skill.check_links)]
    testrun.expect("missing sibling fires", "dangling" in kinds,
           "let a reference to a nonexistent sibling skill pass")


def test_a_guard_behind_the_imperative_fires(tmp):
    root = skill(tmp, "**Edit a writeable clone when the installed path is read-only.** Its why.\n")
    kinds = [k for k, _ in run(root, audit_skill.check_guards)]
    testrun.expect("trailing guard fires", "guard" in kinds, kinds)


def test_a_guard_ahead_of_the_imperative_passes(tmp):
    root = skill(tmp, "**When the installed path is read-only, edit a writeable clone.** Its why.\n")
    testrun.expect("leading When passes", run(root, audit_skill.check_guards) == [],
           run(root, audit_skill.check_guards))


def test_given_opens_a_state_guard(tmp):
    root = skill(tmp, "**Given a critic you did not spawn, pass its name as not-run.** Its why.\n")
    testrun.expect("leading Given passes", run(root, audit_skill.check_guards) == [],
           run(root, audit_skill.check_guards))


def test_a_lead_with_no_guard_is_not_a_guard_finding(tmp):
    root = skill(tmp, "**Keep the trail in `review/` under the skill.** Its why.\n")
    testrun.expect("unguarded lead passes", run(root, audit_skill.check_guards) == [],
           run(root, audit_skill.check_guards))


def test_a_leading_guard_outside_the_two_keywords_fires(tmp):
    root = skill(tmp, "**For large reference files, include a table of contents.** Its why.\n")
    kinds = [k for k, _ in run(root, audit_skill.check_guards)]
    testrun.expect("wrong guard keyword fires", "guardform" in kinds, kinds)


def test_a_guard_word_inside_inline_code_is_not_a_guard(tmp):
    root = skill(tmp, "**Write the keyword `when` at the front of the clause.** Its why.\n")
    testrun.expect("mentioned keyword passes", run(root, audit_skill.check_guards) == [],
           run(root, audit_skill.check_guards))


def test_an_interrogative_clause_is_not_a_guard(tmp):
    root = skill(tmp, "**Work out where in the cycle the user already is, and take them forward.** Its why.\n")
    testrun.expect("interrogative complement passes", run(root, audit_skill.check_guards) == [],
           run(root, audit_skill.check_guards))


def test_a_standalone_prohibition_fires(tmp):
    root = skill(tmp, "## How a round reports\n\n**Never report a skill clean off the script alone.** Its why.\n")
    kinds = [k for k, _ in run(root, audit_skill.check_prohibitions)]
    testrun.expect("standalone prohibition fires", "prohibition" in kinds, kinds)


def test_a_prohibition_under_a_boundary_heading_passes(tmp):
    root = skill(tmp, "## What a skill must never contain\n\n**No malware, no exploit code, nothing that exfiltrates data.**\n")
    testrun.expect("boundary prohibition passes", run(root, audit_skill.check_prohibitions) == [],
           run(root, audit_skill.check_prohibitions))


def test_a_positive_command_with_a_negative_contrast_passes(tmp):
    root = skill(tmp, "## Findings\n\n**Fix the class, not the example.** Its why.\n")
    testrun.expect("contrast clause passes", run(root, audit_skill.check_prohibitions) == [],
           run(root, audit_skill.check_prohibitions))


def test_a_check_named_by_no_rule_fires(tmp):
    root = skill(tmp, "# T\n\n**A rule.** Naming no check at all.\n")
    (root / "scripts").mkdir()
    (root / "scripts" / "audit_skill.py").write_text(
        "def check_widgets(root, out):\n    pass\n", encoding="utf-8")
    kinds = [k for k, _ in run(root, audit_skill.check_measured)]
    testrun.expect("unnamed check fires", "unnamed" in kinds, kinds)


def test_a_rule_naming_a_check_that_does_not_exist_fires(tmp):
    root = skill(tmp, "# T\n\n**A rule, which `check_widgets` measures.** Its why.\n")
    (root / "scripts").mkdir()
    (root / "scripts" / "audit_skill.py").write_text(
        "def check_other(root, out):\n    pass\n", encoding="utf-8")
    kinds = [k for k, _ in run(root, audit_skill.check_measured)]
    testrun.expect("phantom check fires", "phantom" in kinds, kinds)


def test_a_check_named_by_a_rule_passes(tmp):
    root = skill(tmp, "# T\n\n**A rule, which `check_widgets` measures.** Its why.\n")
    (root / "scripts").mkdir()
    (root / "scripts" / "audit_skill.py").write_text(
        "def check_widgets(root, out):\n    pass\n", encoding="utf-8")
    testrun.expect("matched check passes", run(root, audit_skill.check_measured) == [],
           run(root, audit_skill.check_measured))


def test_a_skill_bundling_no_audit_script_is_not_measured(tmp):
    root = skill(tmp, "# T\n\n**A rule.** Its why.\n")
    testrun.expect("no audit script, no finding", run(root, audit_skill.check_measured) == [],
           run(root, audit_skill.check_measured))


def test_an_uppercase_modal_outside_the_allowed_set_fires(tmp):
    root = skill(tmp, "**A round ALWAYS ends by opening the next one.** Its why.\n")
    kinds = [k for k, _ in run(root, audit_skill.check_modals)]
    testrun.expect("ALWAYS fires", "modal" in kinds, kinds)


def test_two_uppercase_modals_in_one_lead_fire(tmp):
    root = skill(tmp, "**The author MUST outline and MUST agree the skeleton.** Its why.\n")
    kinds = [k for k, _ in run(root, audit_skill.check_modals)]
    testrun.expect("two modals fire", "modal" in kinds, kinds)


def test_one_allowed_uppercase_modal_passes(tmp):
    root = skill(tmp, "**The skeleton MUST be agreed before any prose.** Its why.\n")
    testrun.expect("single MUST passes", run(root, audit_skill.check_modals) == [],
           run(root, audit_skill.check_modals))


def test_a_mentioned_modal_in_backticks_is_not_a_modal(tmp):
    root = skill(tmp, "**Explain why a rule matters instead of stacking `MUST` and `NEVER`.** Its why.\n")
    testrun.expect("mentioned modal passes", run(root, audit_skill.check_modals) == [],
           run(root, audit_skill.check_modals))


ALLOWED = "---\nname: t\ndescription: A trigger.\nallowed-tools: Bash(bash ${CLAUDE_SKILL_DIR}/scripts/*)\n---\n\n"


def test_a_relative_script_invocation_fires(tmp):
    root = skill(tmp, ALLOWED + "Run `bash scripts/check.sh <folder>` over it.\n",
                 scripts__check__sh="#!/bin/bash\n")
    kinds = [k for k, _ in run(root, audit_skill.check_scripts)]
    testrun.expect("relative invocation fires", "scriptpath" in kinds, kinds)


def test_a_hardcoded_home_invocation_fires(tmp):
    body = ALLOWED + "Run `bash ~/.claude/skills/t/scripts/check.sh log.md` from the folder.\n"
    root = skill(tmp, body, scripts__check__sh="#!/bin/bash\n")
    kinds = [k for k, _ in run(root, audit_skill.check_scripts)]
    testrun.expect("hardcoded home path fires", "scriptpath" in kinds, kinds)


def test_a_resolvable_invocation_without_allowed_tools_fires(tmp):
    body = FRONTMATTER + "Run `bash ${CLAUDE_SKILL_DIR}/scripts/check.sh <folder>` over it.\n"
    root = skill(tmp, body, scripts__check__sh="#!/bin/bash\n")
    kinds = [k for k, _ in run(root, audit_skill.check_scripts)]
    testrun.expect("ungranted invocation fires", "scriptperm" in kinds, kinds)


def test_a_granted_resolvable_invocation_passes(tmp):
    body = ALLOWED + "Run `bash ${CLAUDE_SKILL_DIR}/scripts/check.sh <folder>` over it.\n"
    root = skill(tmp, body, scripts__check__sh="#!/bin/bash\n")
    found = run(root, audit_skill.check_scripts)
    testrun.expect("granted invocation passes", found == [], found)


def test_an_interpreter_the_grant_omits_fires(tmp):
    body = ALLOWED + "Run `python3 ${CLAUDE_SKILL_DIR}/scripts/lint.py <file>` over it.\n"
    root = skill(tmp, body, scripts__lint__py="print(1)\n")
    kinds = [k for k, _ in run(root, audit_skill.check_scripts)]
    testrun.expect("uncovered interpreter fires", "scriptperm" in kinds, kinds)


def test_a_named_script_is_not_an_invocation(tmp):
    body = ALLOWED + "The `scripts/check.sh` default must match this figure.\n"
    root = skill(tmp, body, scripts__check__sh="#!/bin/bash\n")
    found = run(root, audit_skill.check_scripts)
    testrun.expect("a named script passes", found == [], found)


def test_a_markdown_link_to_a_script_is_not_an_invocation(tmp):
    body = ALLOWED + "Its test is [check.sh](scripts/check.sh) and nothing else.\n"
    root = skill(tmp, body, scripts__check__sh="#!/bin/bash\n")
    found = run(root, audit_skill.check_scripts)
    testrun.expect("a markdown link passes", found == [], found)


def test_a_fenced_invocation_is_measured(tmp):
    body = FRONTMATTER + "Run it:\n\n```sh\nbash scripts/check.sh <folder>\n```\n"
    root = skill(tmp, body, scripts__check__sh="#!/bin/bash\n")
    kinds = [k for k, _ in run(root, audit_skill.check_scripts)]
    testrun.expect("fenced invocation fires", "scriptpath" in kinds, kinds)


def test_command_substitution_is_an_interpreter_position(tmp):
    body = ALLOWED.replace("bash ", "python3 ") + "BUILD=$(python3 ${CLAUDE_SKILL_DIR}/scripts/find.py chromium)\n"
    root = skill(tmp, body, scripts__find__py="print(1)\n")
    found = run(root, audit_skill.check_scripts)
    testrun.expect("command substitution passes", found == [], found)


def test_a_home_install_path_fires(tmp):
    body = ALLOWED + "Set `S=~/.claude/skills/t/scripts` and run the capture from there.\n"
    root = skill(tmp, body, scripts__check__sh="#!/bin/bash\n")
    kinds = [k for k, _ in run(root, audit_skill.check_scripts)]
    testrun.expect("home install path fires", "homepath" in kinds, kinds)


def test_the_elided_home_path_is_not_a_hand_install_path(tmp):
    body = ALLOWED + "A `~/.claude/skills/…` path addresses a copy nobody installed.\n"
    root = skill(tmp, body, scripts__check__sh="#!/bin/bash\n")
    found = run(root, audit_skill.check_scripts)
    testrun.expect("elided home path passes", found == [], found)


def test_a_home_path_outside_the_skills_dir_passes(tmp):
    body = ALLOWED + "It writes under `~/.claude/projects/` and nowhere else.\n"
    root = skill(tmp, body, scripts__check__sh="#!/bin/bash\n")
    found = run(root, audit_skill.check_scripts)
    testrun.expect("unrelated home path passes", found == [], found)


def test_a_sibling_importing_script_runs_from_any_directory(tmp):
    for name in ("critic-evidence", "package"):
        proc = subprocess.run(testrun.command() + [name],
                              cwd=tmp, capture_output=True, text=True)
        testrun.expect(f"{name} finds its siblings by path",
                       "ModuleNotFoundError" not in proc.stderr, proc.stderr[-200:])


def test_root_readme_is_not_skill_content(tmp):
    root = skill(tmp, FRONTMATTER + "**A rule.** Nothing in the docs points anywhere.\n")
    (root / "README.md").write_text("# skill\n\nHow the parts fit.\n\n- a plain bullet\n", encoding="utf-8")
    kinds = [k for k, _ in run(root, audit_skill.check_links)]
    testrun.expect("root README is not an orphan", "orphan" not in kinds,
           "flagged the maintainer README as unreferenced skill content")
    bullets = [d for _, d in run(root, audit_skill.check_bullets)]
    testrun.expect("root README is not graded", bullets == [],
           f"graded the maintainer README against the authoring canon: {bullets}")


def test_nested_readme_is_still_skill_content(tmp):
    root = skill(tmp, FRONTMATTER + "**A rule.** Nothing in the docs points anywhere.\n")
    (root / "references").mkdir()
    (root / "references" / "README.md").write_text("# nested\n\n- a plain bullet\n", encoding="utf-8")
    bullets = [d for _, d in run(root, audit_skill.check_bullets)]
    testrun.expect("nested README is graded", bullets != [],
           "exempted a README that is not at the skill root")


def test_an_asset_nothing_points_at_fires(tmp):
    root = skill(tmp, FRONTMATTER + "**A rule.** Nothing in the docs points anywhere.\n",
                 **{"assets/logo.svg": "<svg/>\n"})
    msgs = [m for k, m in run(root, audit_skill.check_assets) if k == "orphan"]
    testrun.expect("unreferenced asset fires", any("logo.svg" in m for m in msgs), msgs)


def test_an_asset_of_any_suffix_is_measured(tmp):
    root = skill(tmp, FRONTMATTER + "**A rule.** Nothing in the docs points anywhere.\n",
                 **{"assets/template.txt": "Hello {{name}}\n"})
    msgs = [m for k, m in run(root, audit_skill.check_assets) if k == "orphan"]
    testrun.expect("txt asset still fires", any("template.txt" in m for m in msgs), msgs)


def test_a_bare_basename_mention_does_not_address_an_asset(tmp):
    root = skill(tmp, FRONTMATTER + "**A rule.** Nothing in the docs points anywhere.\n",
                 **{"assets/notes.txt": "scratch\n",
                    "references/guide.md": "A comment mentioning notes.txt in passing.\n"})
    msgs = [m for k, m in run(root, audit_skill.check_assets) if k == "orphan"]
    testrun.expect("basename mention is not addressing", any("notes.txt" in m for m in msgs), msgs)


def test_an_asset_the_prose_points_at_passes(tmp):
    root = skill(tmp, FRONTMATTER + "**Fill from `assets/template.txt`.** Its why.\n",
                 **{"assets/template.txt": "Hello {{name}}\n"})
    testrun.expect("referenced asset passes", run(root, audit_skill.check_assets) == [],
           run(root, audit_skill.check_assets))


def test_an_asset_path_that_does_not_exist_fires(tmp):
    root = skill(tmp, FRONTMATTER + "**Fill from `assets/missing.txt`.** Its why.\n")
    kinds = [k for k, _ in run(root, audit_skill.check_assets)]
    testrun.expect("dangling asset fires", "dangling" in kinds, kinds)


def test_a_skill_bundling_no_assets_is_clean(tmp):
    root = skill(tmp, FRONTMATTER + "**A rule.** Its why.\n")
    testrun.expect("no assets, no findings", run(root, audit_skill.check_assets) == [],
           run(root, audit_skill.check_assets))


def test_a_review_asset_is_not_measured(tmp):
    root = skill(tmp, FRONTMATTER + "**A rule.** Nothing in the docs points anywhere.\n",
                 **{"review/scratch.txt": "notes\n"})
    testrun.expect("review dir exempt", run(root, audit_skill.check_assets) == [],
           run(root, audit_skill.check_assets))


def test_a_test_scripts_fixture_paths_do_not_fire(tmp):
    root = skill(tmp, FRONTMATTER + "**A rule.** Its why.\n",
                 **{"scripts/test_subject.py":
                    "FIXTURE = `assets/fixture.txt`  # lives in a throwaway copy\n"})
    testrun.expect("test fixture path is silent", run(root, audit_skill.check_assets) == [],
           run(root, audit_skill.check_assets))


def test_a_skill_bundling_no_scripts_is_clean(tmp):
    root = skill(tmp, FRONTMATTER + "**A rule.** Its why.\n")
    found = run(root, audit_skill.check_scripts)
    testrun.expect("no scripts, no findings", found == [], found)


if __name__ == "__main__":
    sys.exit(testrun.main(globals()))
