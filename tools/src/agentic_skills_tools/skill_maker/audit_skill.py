USAGE = """Mechanical conformance checks for a skill directory.

Every check here is deterministic: it reports what the files contain, never a
judgement about whether the content is any good. Judgement is the critic's job.

Usage, which must match the command SKILL.md documents:
    skill-maker audit <skill-dir>
Exit code is 1 when anything is reported, so a caller can gate on it.
"""

import ast
import re
import sys
from pathlib import Path

SKILL_CHAR_LIMIT = 30_000  # SKILL.md names this constant and must match it
SKILL_CHAR_WARN = 27_000  # SKILL.md names this constant and must match it
BLOCK_CHAR_LIMIT = 250
# Unsourced working assumption: English markdown runs about four characters to
# the token. Counting these same files with Anthropic's own tokenizer would
# settle it, and the estimate is printed with a ~ because nothing here has.
CHARS_PER_TOKEN = 4
SCAFFOLD_MARKERS = ("SKELETON", "NOT YET FILLED", "TODO", "FIXME", "XXX")
OUTWARD_CITATION = re.compile(r"https?://|arxiv\.org|doi\.org|\bPMLR\b|\bICML\b|\bNeurIPS\b")
INLINE_CODE = re.compile(r"`[^`]*`")
URL = re.compile(r"https?://\S+")
GUARD_OK = re.compile(r"^(When|Given)\b[^,]{0,90},")
GUARD_BAD = re.compile(r"^(For|On|Unless|If|Where|While|After|Before|Once|During|With)\b[^,]{0,90},")
GUARD_WORD = re.compile(r"\b(only if|only when|only on|when|unless|while|where|if)\b", re.I)
CLAUSE_VERB = re.compile(
    r"\b(out|know|knows|decide|decides|say|says|name|names|state|states|ask|asks"
    r"|see|sees|check|checks|tell|tells|show|shows|settle|settles|matter|matters)\s+$",
    re.I)
PROHIBITION = re.compile(r"^(Never|Don't|Do not|No|Nothing|Neither|Avoid)\b")
BOUNDARY_HEADING = re.compile(r"\b(never|not|no|forbidden|prohibited)\b", re.I)
SECTION_REASON = re.compile(r"^Why:\s")
MODAL_OK = {"MUST", "SHOULD", "MAY"}
MODAL_ANY = re.compile(
    r"\b(MUST NOT|MUST|SHOULD NOT|SHOULD|SHALL NOT|SHALL|MAY NOT|MAY|NEVER|ALWAYS"
    r"|NEED NOT|REQUIRED|RECOMMENDED|OPTIONAL|PROHIBITED)\b")
SKILL_DIR = "${CLAUDE_SKILL_DIR}"
SCRIPT_TOKEN = re.compile(r"((?:[^\s`()\[\]]*/)?scripts/[\w.-]+\.(?:sh|py|js))")
INTERPRETER = re.compile(r"(?:^|[\s`(])(bash|sh|python3?|node)\s+$")
HOME_INSTALL = re.compile(r"~/\.claude/skills/(?![.…])")
SKIP_DIRS = {"__pycache__", ".git", "node_modules"}
ROOT_SKIP_DIRS = {"review"}
ROOT_SKIP_FILES = {"README.md"}


def skipped(path, root):
    parts = path.relative_to(root).parts
    return (any(part in SKIP_DIRS for part in parts)
            or parts[0] in ROOT_SKIP_DIRS
            or (len(parts) == 1 and parts[0] in ROOT_SKIP_FILES))


def strip_literals(text):
    return URL.sub("", INLINE_CODE.sub("", text))


def read_lines(path):
    return path.read_text(encoding="utf-8").splitlines()


def outside_fences(lines):
    fenced = False
    start = 0
    if lines and lines[0].strip() == "---":
        for i in range(1, len(lines)):
            if lines[i].strip() == "---":
                start = i + 1
                break
    for i, line in enumerate(lines[start:], start + 1):
        if line.lstrip().startswith("```"):
            fenced = not fenced
            continue
        if not fenced:
            yield i, line


def blocks(lines):
    item_start = re.compile(r"^\s*(?:[-*+]\s|\d+\.\s)")
    buf, start = [], None
    for lineno, line in outside_fences(lines):
        if not line.strip() or line.lstrip().startswith(("|", "---", "#")):
            if buf:
                yield start, " ".join(buf)
                buf, start = [], None
            continue
        if item_start.match(line):
            if buf:
                yield start, " ".join(buf)
            buf, start = [line.strip()], lineno
            continue
        if start is None:
            buf, start = [line.strip()], lineno
        else:
            buf.append(line.strip())
    if buf:
        yield start, " ".join(buf)


def markdown_files(root):
    for p in sorted(root.rglob("*.md")):
        if not skipped(p, root):
            yield p


BUNDLE_DICT = "RULE_BUNDLES"


def bundle_names(root):
    """Every name the subject's own code addresses in a module-level `RULE_BUNDLES`.

    The subject's source is parsed, never imported: an audit runs against skills
    this process has no business executing, and an import of the subject's
    `critic_evidence.py` would close a cycle back onto this module. The cost is
    that only a literal dict assigned at module level is seen, so a mapping some
    skill builds at run time reads here as no mapping at all.
    """
    names = set()
    for path in sorted(root.rglob("*.py")):
        if skipped(path, root):
            continue
        try:
            tree = ast.parse(path.read_text(encoding="utf-8"))
        except (SyntaxError, ValueError, UnicodeDecodeError):
            continue
        consts, bundles = {}, None
        for node in tree.body:
            if not isinstance(node, ast.Assign) or len(node.targets) != 1:
                continue
            target = node.targets[0]
            if not isinstance(target, ast.Name):
                continue
            if isinstance(node.value, ast.Constant) and isinstance(node.value.value, str):
                consts[target.id] = node.value.value
            elif target.id == BUNDLE_DICT:
                bundles = node.value
        if bundles is None:
            continue
        for node in ast.walk(bundles):
            if isinstance(node, ast.Constant) and isinstance(node.value, str):
                names.add(node.value)
            elif isinstance(node, ast.Name) and node.id in consts:
                names.add(consts[node.id])
    return {n.lstrip("#").strip() for n in names if n.strip()}


def token_estimate(text):
    return len(text) // CHARS_PER_TOKEN


def check_sizes(root, out):
    skill = root / "SKILL.md"
    if not skill.exists():
        out("missing", f"{root.name}/SKILL.md does not exist")
        return
    text = skill.read_text(encoding="utf-8")
    size = len(text)
    tokens = f"~{token_estimate(text)} tokens"
    if size > SKILL_CHAR_LIMIT:
        out("size", f"SKILL.md {size} characters, {tokens}, "
                    f"{size - SKILL_CHAR_LIMIT} over the {SKILL_CHAR_LIMIT} limit")
    elif size > SKILL_CHAR_WARN:
        out("near", f"SKILL.md {size} characters, {tokens}, "
                    f"{SKILL_CHAR_LIMIT - size} left of {SKILL_CHAR_LIMIT}")


BLOCKING_FINDINGS = {"missing", "frontmatter"}

ALLOWED_FRONTMATTER = {"name", "description", "license", "allowed-tools",
                       "metadata", "compatibility"}
# SKILL.md quotes the description cap from here and must match it
FIELD_LIMITS = {"name": 64, "description": 500, "compatibility": 500}


def frontmatter(lines):
    if not lines or lines[0].strip() != "---":
        return None
    fields, key = {}, None
    for line in lines[1:]:
        if line.strip() == "---":
            return fields
        m = re.match(r"^([A-Za-z][\w-]*):\s*(.*)$", line)
        if m:
            key = m.group(1)
            value = m.group(2).strip()
            fields[key] = "" if value in (">", "|", ">-", "|-") else value
        elif key and line.startswith((" ", "\t")):
            fields[key] = (fields[key] + " " + line.strip()).strip()
    return None


def check_frontmatter(root, out):
    skill = root / "SKILL.md"
    if not skill.exists():
        return
    fields = frontmatter(read_lines(skill))
    if fields is None:
        out("frontmatter", "SKILL.md has no closed YAML frontmatter block")
        return
    for key in sorted(set(fields) - ALLOWED_FRONTMATTER):
        out("frontmatter", f"unexpected key `{key}` - allowed: {', '.join(sorted(ALLOWED_FRONTMATTER))}")
    for key in ("name", "description"):
        if not fields.get(key):
            out("frontmatter", f"`{key}` is missing or empty")
    for key, limit in FIELD_LIMITS.items():
        value = fields.get(key, "")
        if len(value) > limit:
            out("frontmatter", f"`{key}` is {len(value)} chars, over the {limit} limit")
    name = fields.get("name", "")
    if name and not re.fullmatch(r"[a-z0-9]+(?:-[a-z0-9]+)*", name):
        out("frontmatter", f"`name` must be kebab-case with no leading, trailing or doubled hyphen: {name}")
    if any(c in fields.get("description", "") for c in "<>"):
        out("frontmatter", "`description` cannot contain angle brackets")


def check_blocks(root, out):
    for path in markdown_files(root):
        rel = path.relative_to(root)
        for lineno, text in blocks(read_lines(path)):
            n = len(strip_literals(text))
            if n > BLOCK_CHAR_LIMIT:
                out("block", f"{rel}:{lineno} {n} chars - {text[:56]}...")


def check_bullets(root, out):
    plain = re.compile(r"^\s*[-*+]\s(?!\[[ x]\])")
    for path in markdown_files(root):
        rel = path.relative_to(root)
        for lineno, line in outside_fences(read_lines(path)):
            if plain.match(line):
                out("bullet", f"{rel}:{lineno} plain bullet - {line.strip()[:56]}")


HEAD_OPEN = ("How", "What", "Which", "Where", "Whether", "When", "Given")
HEAD_CHAR_LIMIT = 80  # grammar.md names this cap and the 60-character optimum


def check_headings(root, out):
    cited = bundle_names(root)
    for path in markdown_files(root):
        cited.update(re.findall(r"`#{2,3} ([^`]+)`", path.read_text(encoding="utf-8")))
    for path in markdown_files(root):
        rel = path.relative_to(root)
        heads = [
            (lineno, len(m.group(1)), line.strip())
            for lineno, line in outside_fences(read_lines(path))
            if (m := re.match(r"^(#{1,6})\s", line))
        ]
        for lineno, level, text in heads:
            if level > 3:
                out("depth", f"{rel}:{lineno} level {level} - {text[:56]}")
            body = text.lstrip("#").strip()
            if len(body) > HEAD_CHAR_LIMIT:
                out("headlen", f"{rel}:{lineno} {len(body)} chars - {body[:56]}")
            words = body.split()
            if 2 <= level <= 3 and words and body not in cited and words[0] not in HEAD_OPEN:
                out("headshape", f"{rel}:{lineno} {body[:56]}")
        for idx, (lineno, level, text) in enumerate(heads):
            children = 0
            for _, other_level, _ in heads[idx + 1:]:
                if other_level <= level:
                    break
                if other_level == level + 1:
                    children += 1
            if children == 1:
                out("lone", f"{rel}:{lineno} one lone subsection under {text[:44]}")


def check_why(root, out):
    lead = re.compile(r"^\*\*([^*]+)\*\*")
    marker = re.compile(r"^\s*(?:\d+\.|[-*+])\s")
    for path in markdown_files(root):
        rel = path.relative_to(root)
        lines = list(outside_fences(read_lines(path)))
        heading, prev_had_why, reason_level = "", False, None
        i = 0
        while i < len(lines):
            lineno, line = lines[i]
            if line.startswith("#"):
                level = len(line) - len(line.lstrip("#"))
                if reason_level is not None and level <= reason_level:
                    reason_level = None
                heading, prev_had_why = line, False
                i += 1
                continue
            if SECTION_REASON.match(line):
                reason_level = len(heading) - len(heading.lstrip("#"))
                i += 1
                continue
            if marker.match(line) or not lead.match(line):
                i += 1
                continue
            block, j = [], i
            while j < len(lines) and lines[j][1].strip():
                block.append(lines[j][1])
                j += 1
            why = lead.sub("", " ".join(block), count=1).strip()
            fallback = line.startswith("**Given ") and prev_had_why
            if (not why and not fallback and reason_level is None
                    and not BOUNDARY_HEADING.search(heading)):
                out("why", f"{rel}:{lineno} {line[:56]}")
            prev_had_why = bool(why)
            i = j


def check_leads(root, out):
    lead = re.compile(r"^(\*\*[^*]+\*\*)")
    name_list = re.compile(r"^\*\*[^*]+\*\*[\s,;]{0,3}\*\*")
    marker = re.compile(r"^\s*(?:\d+\.|[-*+])\s")
    for path in markdown_files(root):
        rel = path.relative_to(root)
        for lineno, line in outside_fences(read_lines(path)):
            if marker.match(line):
                continue
            line = line.lstrip()
            probe = INLINE_CODE.sub(lambda m: "\x00" * len(m.group(0)), line)
            if name_list.match(probe):
                continue
            m = lead.match(probe)
            if m and not line[: m.end(1)].rstrip("*").rstrip().endswith((".", ":", "?")):
                out("lead", f"{rel}:{lineno} {line[: m.end(1)][:56]}")


def rule_leads(root):
    lead = re.compile(r"^\*\*([^*]+)\*\*")
    name_list = re.compile(r"^\*\*[^*]+\*\*[\s,;]{0,3}\*\*")
    marker = re.compile(r"^\s*(?:\d+\.|[-*+])\s")
    for path in markdown_files(root):
        rel = path.relative_to(root)
        heading = ""
        for lineno, line in outside_fences(read_lines(path)):
            if re.match(r"^#{1,6}\s", line):
                heading = line.strip()
                continue
            if marker.match(line):
                continue
            line = line.lstrip()
            probe = INLINE_CODE.sub(lambda m: "\x00" * len(m.group(0)), line)
            if name_list.match(probe):
                continue
            m = lead.match(probe)
            if m:
                yield rel, lineno, line[2 : m.end(1)], heading


def check_guards(root, out):
    for rel, lineno, text, _heading in rule_leads(root):
        text = strip_literals(text)
        wrong = GUARD_BAD.match(text)
        if wrong:
            out("guardform", f"{rel}:{lineno} opens `{wrong.group(1)}` - {text[:52]}")
            continue
        ok = GUARD_OK.match(text)
        start = ok.end() if ok else 0
        for m in GUARD_WORD.finditer(text, start):
            if CLAUSE_VERB.search(text[:m.start()]):
                continue
            out("guard", f"{rel}:{lineno} {text[:60]}")
            break


def check_prohibitions(root, out):
    for rel, lineno, text, heading in rule_leads(root):
        if BOUNDARY_HEADING.search(heading):
            continue
        if PROHIBITION.match(strip_literals(text)):
            out("prohibition", f"{rel}:{lineno} {text[:60]}")


def check_modals(root, out):
    for rel, lineno, text, _heading in rule_leads(root):
        hits = MODAL_ANY.findall(strip_literals(text))
        outside = [h for h in hits if h not in MODAL_OK]
        if outside:
            out("modal", f"{rel}:{lineno} `{outside[0]}` is not in MODAL_OK - {text[:44]}")
        elif len(hits) > 1:
            out("modal", f"{rel}:{lineno} {len(hits)} modals in one lead - {text[:48]}")


def check_measured(root, out):
    audit = root / "scripts" / "audit_skill.py"
    if not audit.is_file():
        return
    defined = set(re.findall(r"^def (check_\w+)\(", audit.read_text(encoding="utf-8"), re.M))
    if not defined:
        return
    docs = "\n".join(p.read_text(encoding="utf-8") for p in markdown_files(root))
    named = set(re.findall(r"`(check_\w+)`", docs))
    for check in sorted(defined - named):
        out("unnamed", f"`{check}` measures something no rule names")
    for check in sorted(named - defined):
        out("phantom", f"`{check}` is named by a rule but no such check exists")


def check_markers(root, out):
    for path in markdown_files(root):
        rel = path.relative_to(root)
        for lineno, line in outside_fences(read_lines(path)):
            bare = INLINE_CODE.sub("", line)
            for marker in SCAFFOLD_MARKERS:
                if marker in bare:
                    out("scaffold", f"{rel}:{lineno} {marker}")


def check_citations(root, out):
    for path in markdown_files(root):
        rel = path.relative_to(root)
        for lineno, line in outside_fences(read_lines(path)):
            if OUTWARD_CITATION.search(line):
                out("citation", f"{rel}:{lineno} {line.strip()[:56]}")


def check_links(root, out):
    docs = "\n".join(p.read_text(encoding="utf-8") for p in markdown_files(root))
    code = "\n".join(
        p.read_text(encoding="utf-8") for p in sorted(root.rglob("*.py"))
        if not skipped(p, root)
    )
    corpus = docs + "\n" + code
    tracked = [
        p for p in sorted(root.rglob("*"))
        if p.is_file()
        and p.suffix in {".md", ".py", ".html"}
        and not skipped(p, root)
        and p.name != "SKILL.md"
    ]
    addressed = bundle_names(root)
    for path in tracked:
        rel = path.relative_to(root)
        if path.stem in addressed:
            continue
        own = path.read_text(encoding="utf-8") if path.suffix in {".md", ".py"} else ""
        others = corpus.replace(own, "") if own else corpus
        module = rel.with_suffix("").as_posix().replace("/", ".")
        if not any(ref in others for ref in (rel.as_posix(), path.name, module)):
            out("orphan", f"{rel} is referenced by nothing in the skill")
    for ref in sorted(set(re.findall(r"`([\w./-]+/[\w.-]+\.(?:md|py|html))`", docs))):
        head, _, tail = ref.partition("/")
        inside = tail if head == root.name else ref
        sibling = root.parent / head
        if head != root.name and (sibling / "SKILL.md").exists():
            if (sibling / tail).exists():
                continue
        if not (root / inside).exists():
            out("dangling", f"{ref} is referenced but does not exist")


def check_scripts(root, out):
    if not (root / "scripts").is_dir():
        return
    skill_md = root / "SKILL.md"
    fields = frontmatter(read_lines(skill_md)) if skill_md.exists() else None
    granted = (fields or {}).get("allowed-tools", "")
    for path in markdown_files(root):
        rel = path.relative_to(root)
        for lineno, line in enumerate(read_lines(path), 1):
            if HOME_INSTALL.search(line):
                out("homepath", f"{rel}:{lineno} ~/.claude/skills/… - an installed skill is not there")
            for m in SCRIPT_TOKEN.finditer(line):
                ref = m.group(1)
                before, after = line[:m.start()], line[m.end():]
                if before.endswith("]("):
                    continue
                found_interp = INTERPRETER.search(before)
                interp = found_interp.group(1) if found_interp else ""
                if not interp and not re.match(r"\s+\S", after):
                    continue
                if not ref.startswith(SKILL_DIR + "/scripts/"):
                    out("scriptpath", f"{rel}:{lineno} {ref} - write the path as {SKILL_DIR}/scripts/…")
                    continue
                entry = f"Bash({interp} {SKILL_DIR}/scripts/" if interp else f"Bash({SKILL_DIR}/scripts/"
                if entry not in granted:
                    out("scriptperm", f"{rel}:{lineno} {ref} needs `allowed-tools: {entry}*)`")


def check_assets(root, out):
    """Every file under `assets/` is addressed by the skill, of any suffix.

    `check_links` tracks only {.md, .py, .html}, so a template, an icon or a
    font sitting in `assets/` is orphaned invisibly. This check owns that
    directory whole: nothing under it passes unaddressed, and a backticked
    `assets/…` path in the prose points at a file that exists. The subject's
    own test scripts stay out of the corpus: a test exercises fixtures in a
    throwaway copy of a skill, so its `assets/…` paths reference nothing
    about the assets this skill bundles.
    """
    assets = root / "assets"
    corpus = "\n".join(
        p.read_text(encoding="utf-8")
        for p in sorted(root.rglob("*"))
        if p.is_file() and p.suffix in {".md", ".py"}
        and not p.name.startswith("test_") and not skipped(p, root)
    )
    addressed = bundle_names(root)
    if assets.is_dir():
        for path in sorted(assets.rglob("*")):
            if not path.is_file() or skipped(path, root):
                continue
            rel = path.relative_to(root)
            if path.stem in addressed:
                continue
            own = path.read_text(encoding="utf-8") if path.suffix == ".md" else ""
            others = corpus.replace(own, "") if own else corpus
            if rel.as_posix() not in others:
                out("orphan", f"{rel} is referenced by nothing in the skill")
    for ref in sorted(set(re.findall(r"`(assets/[\w./-]+)`", corpus))):
        if not (root / ref).exists():
            out("dangling", f"{ref} is referenced but does not exist")


CHECKS = (check_sizes, check_frontmatter, check_blocks, check_bullets,
          check_headings, check_leads, check_why, check_guards, check_prohibitions,
          check_modals, check_measured, check_markers, check_citations,
          check_links, check_assets, check_scripts)

LABELS = {
    "missing": "No SKILL.md",
    "size": "Over the size limit",
    "near": "Near the size limit - move a section into a reference file",
    "frontmatter": "Frontmatter contract",
    "block": f"Over {BLOCK_CHAR_LIMIT} chars - candidates to SPLIT, not to shorten",
    "bullet": "Plain bullets (use table / numbered / - [ ] / paragraph)",
    "lead": "Command runs past its bold lead - close the sentence inside the bold",
    "why": "A rule with no why - a boundary or a fallback covered above it is the exception",
    "guard": "Guard behind the imperative, or a second guard in one rule",
    "guardform": "Guard clause spelled other than `When` (event) or `Given` (state)",
    "prohibition": "Bare prohibition - write the command it negates",
    "modal": "An uppercase modal outside MUST / SHOULD / MAY, or more than one per lead",
    "unnamed": "Gate 1 measures something no rule names",
    "phantom": "A rule names a check that does not exist",
    "depth": "Headings deeper than ###",
    "lone": "Headings with a single subsection",
    "headshape": "Heading names a mechanism - open it on the decision the section settles",
    "headlen": f"Over {HEAD_CHAR_LIMIT} chars - heading length hard limit",
    "scaffold": "Leftover scaffold markers",
    "citation": "Outward citations in prose",
    "orphan": "Files neither the prose nor the code references",
    "dangling": "References to files that don't exist",
    # check_assets reuses the orphan and dangling kinds over assets/
    "scriptpath": f"Script invocation an installed skill cannot resolve - anchor it on {SKILL_DIR}",
    "scriptperm": "Script invocation with no matching `allowed-tools` grant - it prompts every call",
    "homepath": f"Hand-install path - an installed skill is in the plugin cache, so anchor on {SKILL_DIR}",
}


def main(argv):
    if len(argv) != 2:
        print(USAGE.strip())
        return 2
    root = Path(argv[1]).resolve()
    if not root.is_dir():
        print(f"not a directory: {root}")
        return 2

    found = {}
    for check in CHECKS:
        check(root, lambda kind, msg: found.setdefault(kind, []).append(msg))

    if not found:
        print(f"{root.name}: no mechanical findings.")
        print("This checks form, not meaning - see \"Report a skill clean on every gate\"")  # quotes the SKILL.md lead and must match it
        print("in SKILL.md for what it cannot see. Those need the critics.")
        return 0

    print("These are inputs to \"How to refactor an old skill\" in references/auditing.md,")
    print("not a task list. Work it in order; length falls out of it.")

    for kind, label in LABELS.items():
        if kind in found:
            print(f"\n{label} ({len(found[kind])})")
            for msg in found[kind]:
                print(f"  {msg}")
    print(f"\n{sum(len(v) for v in found.values())} findings in {root.name}")
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
