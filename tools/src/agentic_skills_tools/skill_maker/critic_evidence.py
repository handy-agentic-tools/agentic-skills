#!/usr/bin/env python3
USAGE = """
Critic evidence

The two extracts a critic cannot be trusted to scope for itself, per the
scoping rule under "How to run the review loop" in SKILL.md.

`--structure` emits headings, section order and numbered sequences, and
nothing else: no rule lead, no paragraph body, no table, no checklist item.
Those belong to Craft, which reads the whole file.

`--selection` emits the subject's own frontmatter checklist, then the `name` and
`description` of the subject, of every skill installed beside it and of every
skill a plugin ships, and no other line of any skill's body. A description is all an agent
has at selection time, so anything the body would settle is the finding.

`--segments` and `--sections` emit JSON the gate driver maps one agent over.
A segment is the unit `references/grammar.md` governs: one heading line, one
paragraph, one whole table, or one whole run of like list items. A section is a
heading and everything under it up to the next heading of any level, whole,
because gate 4 hands one agent one section and nothing else.

`--rules` emits the rule set a gate agent or the writer needs, so the spawn prompt
carries it and the agent opens no file to find it: the canon's head, the canon part
that binds that agent - every part, where the agent holds all of them - the canon
item names it holds, the verdict contract, and the reference files the bundle
names. The rules come from skill-maker, never from the subject, exactly as they do
for `--structure` and `--selection`.

`--local` and `--global` emit the whole `args` object gates 2 to 5 take: the four
extracts above, `rules` keyed by every agent type `workflows/review-gates.js` spawns,
`subject`, `scope` and `frontmatterTouched`. `--local` cuts the sections and the
segments to the ones the given git revision's diff reaches, from the line spans this script minted
them with, so the mapping comes from the code that made the ids rather than from a
caller reconstructing it. `--global` leaves every one of them in.

Usage, which must match the commands SKILL.md documents:
    skill-maker critic-evidence --structure <skill-dir>
    skill-maker critic-evidence --selection <skill-dir>
    skill-maker critic-evidence --segments <skill-dir>
    skill-maker critic-evidence --sections <skill-dir>
    skill-maker critic-evidence --rules <agent-name> <skill-dir>
    skill-maker critic-evidence --local <git-rev> <skill-dir>
    skill-maker critic-evidence --global <skill-dir>
"""

import argparse
import os
import json
import re
import sys
from pathlib import Path

from agentic_skills_tools.skill_maker import audit_skill

HEADING = re.compile(r"^#{1,6} ")
NUMBERED = re.compile(r"^\d+\. ")
CHECKBOX = re.compile(r"^- \[[ x]\] ")
SUBJECT_MARK = "  <-- SUBJECT"
PLUGIN_ROOT = Path.home() / ".claude" / "plugins" / "cache"
PLUGIN_GLOB = "*/*/*/skills/*/SKILL.md"


def markdown_files(root):
    root = Path(root)
    files = sorted(audit_skill.markdown_files(root))
    skill = root / "SKILL.md"
    if skill in files:
        yield skill
    for p in files:
        if p != skill:
            yield p


SCOPE = (
    "SCOPE: the rules this extract is judged against, then every markdown file the"
    " skill ships, in load order. Kept: headings and"
    " numbered steps, the step's bold lead included. Stripped: every why, every rule"
    " lead outside a numbered step, every table, every checklist item, every fenced"
    " block, and the frontmatter."
)


# The installed skill-maker skill, whose agents/ and references/ hold the canon.
# SKILL_MAKER_DIR overrides it, for a clone.
SKILLS_ROOT = Path.home() / ".claude" / "skills"
SKILL_MAKER = Path(os.environ.get("SKILL_MAKER_DIR") or SKILLS_ROOT / "skill-maker").resolve()

RULES_HEADER = "THE RULES THIS EXTRACT IS JUDGED AGAINST - skill-maker's, not the subject's"

SIBLING_SCOPE = (
    "SCOPE: the rules this extract is judged against, then the `name` and `description`\n"
    "of every skill the harness can load, plugins\n"
    "included, the subject marked. Kept: the subject's own frontmatter checklist, where it\n"
    "has one. Stripped: every body, the subject's included."
)


STRUCTURE_RULE_WORDS = ("heading", "section")


def part_rules(words):
    lead = re.compile(r"^\*\*([^*]+)\*\*")
    out = []
    for path in audit_skill.markdown_files(SKILL_MAKER):
        for _, line in audit_skill.outside_fences(audit_skill.read_lines(path)):
            m = lead.match(line)
            if m and any(w in m.group(1).lower() for w in words):
                out.append(line.rstrip())
    return out


def step_head(line):
    lead = re.match(r"^\d+\. \*\*[^*]+\*\*", line)
    if lead:
        return lead.group(0)
    start = NUMBERED.match(line).end()
    cut = re.search(r"[.:;] ", line[start:])
    return line[: start + cut.start() + 1] if cut else line


def skeleton(root):
    out = ["=" * 70, SCOPE, "=" * 70]
    rules = part_rules(STRUCTURE_RULE_WORDS)
    if rules:
        out += ["=" * 70, RULES_HEADER, "=" * 70] + rules + [""]
    root = Path(root)
    for path in markdown_files(root):
        if not path.is_file():
            continue
        out += ["=" * 70, f"FILE: {path.relative_to(root)}", "=" * 70]
        fenced = frontmatter = False
        for n, raw in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
            line = raw.rstrip()
            if line.strip() == "---" and n == 1:
                frontmatter = True
                continue
            if frontmatter:
                frontmatter = line.strip() != "---"
                continue
            if line.startswith("```"):
                fenced = not fenced
                continue
            if fenced:
                continue
            if HEADING.match(line):
                out.append(f"{n:4}  {line}")
            elif NUMBERED.match(line):
                out.append(f"{n:4}  {step_head(line)}")
    return "\n".join(out) + "\n"


def frontmatter_fields(path):
    lines = path.read_text(encoding="utf-8").splitlines()
    if not lines or lines[0].strip() != "---":
        return {}
    end = next((i for i, l in enumerate(lines[1:], 1) if l.strip() == "---"), None)
    if end is None:
        return {}
    fields, key = {}, None
    for line in lines[1:end]:
        if line[:1] not in (" ", "\t") and ":" in line:
            key, _, val = line.partition(":")
            key = key.strip()
            fields[key] = val.strip()
        elif key:
            fields[key] += " " + line.strip()
    return fields


def frontmatter_checklist(root):
    path = Path(root) / "SKILL.md"
    if not path.is_file():
        return []
    out, inside = [], False
    for line in path.read_text(encoding="utf-8").splitlines():
        if HEADING.match(line):
            inside = "frontmatter" in line.lower()
            continue
        if inside and CHECKBOX.match(line):
            out.append(line)
    return out


def siblings(root, plugin_root=PLUGIN_ROOT):
    root = Path(root).resolve()
    out = [SIBLING_SCOPE, ""]
    checklist = frontmatter_checklist(SKILL_MAKER)
    if checklist:
        out += ["=" * 70, RULES_HEADER, "=" * 70]
        out += checklist + [""]
    seen = set()
    dirs = sorted(SKILLS_ROOT.iterdir()) if SKILLS_ROOT.is_dir() else []
    if root.parent != SKILLS_ROOT:
        dirs += sorted(root.parent.iterdir())
    for d in dirs:
        if d.resolve() in seen:
            continue
        seen.add(d.resolve())
        path = d / "SKILL.md"
        if not path.is_file():
            continue
        fields = frontmatter_fields(path)
        mark = SUBJECT_MARK if d.resolve() == root else ""
        out.append(f"## {fields.get('name', d.name)}{mark}")
        out.append(fields.get("description", "(none)"))
        out.append("")
    plugin_root = Path(plugin_root)
    if plugin_root.is_dir():
        for path in sorted(plugin_root.glob(PLUGIN_GLOB)):
            fields = frontmatter_fields(path)
            marketplace, plugin = path.relative_to(plugin_root).parts[:2]
            name = fields.get("name", path.parent.name)
            out.append(f"## {plugin}:{name}@{marketplace}")
            out.append(fields.get("description", "(none)"))
            out.append("")
    return "\n".join(out) + "\n"


TABLE_ROW = re.compile(r"^\s*\|")
LIST_ITEM = re.compile(r"^\s*(?:[-*+]|\d+\.)\s")
CHECKBOX_ITEM = re.compile(r"^\s*[-*+]\s\[[ xX]\]\s")
NUMBERED_ITEM = re.compile(r"^\s*\d+\.\s")
INDENTED = re.compile(r"^\s+\S")


def body_lines(path):
    """Every line of a markdown file below its frontmatter, each tagged fenced or not.

    A fence delimiter counts as fenced, so a caller keeping code keeps the
    delimiters with it and a caller dropping code drops them.
    """
    lines = path.read_text(encoding="utf-8").splitlines()
    start = 0
    if lines and lines[0].strip() == "---":
        for i in range(1, len(lines)):
            if lines[i].strip() == "---":
                start = i + 1
                break
    fenced = False
    for n, raw in enumerate(lines[start:], start + 1):
        if raw.lstrip().startswith("```"):
            fenced = not fenced
            yield n, raw.rstrip(), True
            continue
        yield n, raw.rstrip(), fenced


def prose_lines(path):
    """Every line grammar governs: the body, with every fenced block dropped."""
    for n, line, fenced in body_lines(path):
        if not fenced:
            yield n, line


def item_kind(line):
    if CHECKBOX_ITEM.match(line):
        return "list:checkbox"
    if NUMBERED_ITEM.match(line):
        return "list:numbered"
    return "list:bullet"


def line_kind(line):
    if HEADING.match(line):
        return "heading"
    if TABLE_ROW.match(line):
        return "table"
    if LIST_ITEM.match(line):
        return item_kind(line)
    return "para"


def file_segments(path, rel):
    """One entry per grammar segment: a heading, a paragraph, a table, a run of like items."""
    out = []
    kind, buf, start, pending, last = None, [], None, [], None

    def flush():
        nonlocal kind, buf, start, pending, last
        if buf:
            out.append({"id": f"{rel}#L{start}", "path": rel, "text": "\n".join(buf),
                        "lines": [start, last]})
        kind, buf, start, pending, last = None, [], None, [], None

    for n, line in prose_lines(path):
        if not line.strip():
            if kind in (None, "para", "heading"):
                flush()
            else:
                pending.append("")
            continue
        this = line_kind(line)
        if kind and kind.startswith("list:") and this == "para" and INDENTED.match(line) and not pending:
            buf.append(line)
            last = n
            continue
        if kind != this or this == "heading":
            flush()
            kind, start = this, n
        else:
            buf += pending
            pending = []
        buf.append(line)
        last = n
    flush()
    return out


def segments(root):
    root = Path(root)
    out = []
    for path in markdown_files(root):
        if path.is_file():
            out += file_segments(path, path.relative_to(root).as_posix())
    return out


def slug(heading):
    text = heading.lstrip("#").strip().lower()
    text = re.sub(r"[^a-z0-9]+", "-", text).strip("-")
    return text or "section"


def file_sections(path, rel):
    """One entry per heading: the heading line, then its body up to the next heading."""
    out, taken = [], {}
    heading, buf, open_, first, last = None, [], False, None, 0
    for n, line, fenced in body_lines(path):
        last = n
        if not fenced and HEADING.match(line):
            if open_:
                out.append((heading, buf, first, n - 1))
            heading, buf, open_, first = line.strip(), [], True, n
            continue
        if open_:
            buf.append(line)
    if open_:
        out.append((heading, buf, first, last))

    entries = []
    for head, body, start, end in out:
        base = slug(head)
        taken[base] = taken.get(base, 0) + 1
        name = base if taken[base] == 1 else f"{base}-{taken[base]}"
        entries.append({
            "id": f"{rel}#{name}",
            "path": rel,
            "heading": head,
            "text": "\n".join(body).strip("\n"),
            "lines": [start, end],
        })
    return entries


def sections(root):
    root = Path(root)
    out = []
    for path in markdown_files(root):
        if path.is_file():
            out += file_sections(path, path.relative_to(root).as_posix())
    return out


CANON_REL = "references/authoring-canon.md"
GRAMMAR_REL = "references/grammar.md"
VERDICT_PART = "## Which verdict to file"
CRAFT_PART = "## Craft"
PROCESS_PART = "## Process and evidence discipline"
STRUCTURE_PART = "## Structure"
SELECTION_PART = "## Selection"

ITEMS_HEADER = "THE CANON ITEMS THAT BIND {agent}, and no others"
EVERY_ITEM = "every item of every part above"

RULE_BUNDLES = {
    "skill-scope-critic": {
        "part": PROCESS_PART,
        "items": ["Scope creep in the edit"],
        "references": [],
    },
    "skill-grammar-critic": {
        "part": CRAFT_PART,
        "items": [
            "Lead is an obligation, not an observation",
            "One rule per block",
            "Pronoun binds to its nearest antecedent",
            "One uppercase modal per lead",
            "Guard leads the imperative",
            "Guard keyword is `When` or `Given`",
            "A fallback has its own block, not a trailing `otherwise`",
            "Command, not prohibition",
        ],
        "references": [GRAMMAR_REL],
    },
    "skill-vata-critic": {
        "part": CRAFT_PART,
        "items": [
            "Lean",
            "No cargo-cult or defensive additions",
            "Every rule explains why it matters, in the rule itself or once for"
            " the section whose rules share the reason",
        ],
        "references": [],
    },
    "skill-heading-critic": {
        "part": CRAFT_PART,
        "items": ["A heading names a decision, against the section's own body"],
        "references": [GRAMMAR_REL],
    },
    "skill-protocol-critic": {
        "part": CRAFT_PART,
        "items": [
            "Form by content shape",
            "One form per run of like items",
            "A loop carries one `Repeat:` and one `Exit:`",
        ],
        "references": [GRAMMAR_REL],
    },
    "skill-order-critic": {
        "part": STRUCTURE_PART,
        "items": ["Section order"],
        "references": [],
    },
    "skill-siblings-critic": {
        "part": STRUCTURE_PART,
        "items": ["A heading names a decision, across siblings"],
        "references": [GRAMMAR_REL],
    },
    "skill-selection-critic": {
        "part": SELECTION_PART,
        "items": [
            "Third person",
            "What it does, when to use it, and the words a user would type",
            "Given a sibling on the same words, one description defers",
            "Exclusion clause names the sibling that owns each excluded case",
            "Slightly pushy",
        ],
        "references": [],
    },
    "skill-duplication-critic": {
        "part": PROCESS_PART,
        "items": ["Duplicated knowledge", "Inconsistent axis"],
        "references": [],
    },
    "skill-deep-critic": {
        "part": None,
        "items": [],
        "references": [GRAMMAR_REL],
    },
    "skill-writer": {
        "part": None,
        "items": [],
        "references": [GRAMMAR_REL, "SKILL.md"],
    },
}


def canon_parts(root=SKILL_MAKER):
    """The canon's head, then one entry per `## ` part, each whole and with its heading."""
    lines = (Path(root) / CANON_REL).read_text(encoding="utf-8").splitlines()
    head, parts, current = [], {}, None
    for line in lines:
        if line.startswith("## "):
            current = line.strip()
            parts[current] = [current]
            continue
        (parts[current] if current else head).append(line.rstrip())
    joined = {k: "\n".join(v).strip("\n") for k, v in parts.items()}
    return "\n".join(head).strip("\n"), joined


def rules(agent, root=SKILL_MAKER):
    """The whole rule set one gate agent or the writer holds, assembled for its spawn prompt."""
    bundle = RULE_BUNDLES[agent]
    head, parts = canon_parts(root)
    out = [head, ""]
    if bundle["part"] is None:
        bound = [text for name, text in parts.items() if name != VERDICT_PART]
    else:
        bound = [parts[bundle["part"]]]
    for text in bound:
        out += [text, ""]
    named = [f"- {item}" for item in bundle["items"]] or [f"- {EVERY_ITEM}"]
    out += ["=" * 70, ITEMS_HEADER.format(agent=agent), "=" * 70] + named + [""]
    out += [parts[VERDICT_PART], ""]
    for rel in bundle["references"]:
        text = (Path(root) / rel).read_text(encoding="utf-8").rstrip()
        out += ["=" * 70, f"FILE: {rel}", "=" * 70, text, ""]
    return "\n".join(out) + "\n"


GATE_AGENTS = (
    "skill-scope-critic",
    "skill-grammar-critic",
    "skill-vata-critic",
    "skill-heading-critic",
    "skill-protocol-critic",
    "skill-order-critic",
    "skill-siblings-critic",
    "skill-selection-critic",
    "skill-duplication-critic",
)
"""Every agent type `workflows/review-gates.js` spawns as a critic at a gate, and must match
the types it names.

The workflow also spawns `skill-review-runner`, which judges nothing, so it stays out.
`skill-deep-critic` is gate 6, which the caller spawns itself, so its bundle - every
part of the canon - would double the payload of a run that never reads it.
"""

HUNK = re.compile(r"^@@ -\S+ \+(\d+)(?:,(\d+))? @@")


def git_output(root, *argv):
    import subprocess
    done = subprocess.run(["git", "-C", str(root)] + list(argv),
                          capture_output=True, text=True)
    if done.returncode != 0:
        raise RuntimeError(f"git {' '.join(argv)} failed in {root}: {done.stderr.strip()}")
    return done.stdout


def touched_lines(ref, root):
    """Every line of the subject the given git revision's diff reaches, keyed by path under the skill."""
    root = Path(root).resolve()
    prefix = git_output(root, "rev-parse", "--show-prefix").strip()
    diff = git_output(root, "diff", "--unified=0", ref, "--", ".")
    reached, rel = {}, None
    for line in diff.splitlines():
        if line.startswith("+++ "):
            name = line[4:].strip()
            rel = None if name == "/dev/null" else name[2:] if name.startswith("b/") else name
            if rel is not None and prefix:
                rel = rel[len(prefix):] if rel.startswith(prefix) else None
            continue
        m = HUNK.match(line)
        if not (m and rel):
            continue
        start = int(m.group(1))
        count = 1 if m.group(2) is None else int(m.group(2))
        # A hunk that only deletes names the line before the cut, so both sides of the
        # cut count as reached: a deletion at a heading belongs to the section it emptied
        # as much as to the one above it.
        span = range(start, start + count) if count else (start, start + 1)
        reached.setdefault(rel, set()).update(span)
    return reached


def in_scope(items, reached):
    """The items whose own line span the diff reaches, in the order they were cut."""
    out = []
    for item in items:
        hit = reached.get(item["path"])
        start, end = item["lines"]
        if hit and any(start <= n <= end for n in hit):
            out.append(item)
    return out


def frontmatter_span(root):
    """The subject's frontmatter as a line span, or None where it has none."""
    path = Path(root) / "SKILL.md"
    if not path.is_file():
        return None
    lines = path.read_text(encoding="utf-8").splitlines()
    if not lines or lines[0].strip() != "---":
        return None
    end = next((i + 1 for i, l in enumerate(lines[1:], 1) if l.strip() == "---"), None)
    return (1, end) if end else None


def gate_args(root, scope, cut_sections, cut_segments, frontmatter_touched):
    """The whole `args` object gates 2 to 5 take, so no caller assembles one by hand."""
    return {
        "subject": str(root),
        "scope": scope,
        "frontmatterTouched": frontmatter_touched,
        "extracts": {
            "structure": skeleton(root),
            "selection": siblings(root),
            "segments": cut_segments,
            "sections": cut_sections,
        },
        "rules": {agent: rules(agent) for agent in GATE_AGENTS},
    }


def global_args(root):
    # Global reads every section, so the frontmatter is in scope by definition and gate 5
    # has nothing to skip.
    return gate_args(root, "global", sections(root), segments(root), True)


def local_args(ref, root):
    reached = touched_lines(ref, root)
    span = frontmatter_span(root)
    hit = reached.get("SKILL.md", set())
    touched = bool(span and any(span[0] <= n <= span[1] for n in hit))
    return gate_args(root, "local", in_scope(sections(root), reached),
                     in_scope(segments(root), reached), touched)


def main(argv=None):
    ap = argparse.ArgumentParser(description=USAGE.strip().splitlines()[0])
    group = ap.add_mutually_exclusive_group(required=True)
    group.add_argument("--structure", action="store_true")
    group.add_argument("--selection", action="store_true")
    group.add_argument("--segments", action="store_true")
    group.add_argument("--sections", action="store_true")
    group.add_argument("--rules", nargs=2, metavar=("AGENT_NAME", "SKILL_DIR"))
    group.add_argument("--local", nargs=2, metavar=("GIT-REV", "SKILL_DIR"))
    group.add_argument("--global", dest="global_", action="store_true")
    ap.add_argument("skill_dir", nargs="?")
    a = ap.parse_args(argv)
    if a.local:
        print(json.dumps(local_args(a.local[0], a.local[1]), indent=2))
        return 0
    if a.rules:
        agent = a.rules[0]
        if agent not in RULE_BUNDLES:
            print(f"unknown agent: {agent}", file=sys.stderr)
            return 1
        print(rules(agent), end="")
        return 0
    if a.skill_dir is None:
        ap.error("this mode takes one skill directory")
    if a.global_:
        print(json.dumps(global_args(a.skill_dir), indent=2))
    elif a.structure:
        print(skeleton(a.skill_dir), end="")
    elif a.selection:
        print(siblings(a.skill_dir), end="")
    elif a.segments:
        print(json.dumps(segments(a.skill_dir), indent=2))
    else:
        print(json.dumps(sections(a.skill_dir), indent=2))
    return 0


if __name__ == "__main__":
    sys.exit(main())
