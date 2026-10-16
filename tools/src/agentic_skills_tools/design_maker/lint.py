#!/usr/bin/env python3

import argparse
import json
import re
import sys

CANONICAL_TAIL = ["layout", "components"]


def split_file(raw):
    if not raw.startswith("---\n"):
        return "", raw
    _, fm, body = raw.split("---\n", 2)
    return fm, body


def front_matter_keys(fm):
    keys = set()
    for line in fm.splitlines():
        m = re.match(r'\s*("?[A-Za-z0-9_.-]+"?)\s*:', line)
        if m:
            keys.add(m.group(1).strip('"'))
    return keys


def top_level_groups(fm):
    groups = []
    for line in fm.splitlines():
        m = re.match(r'^([a-z][a-z0-9-]*):\s*$', line)
        if m:
            groups.append(m.group(1))
    return groups


def sections(body):
    out = []
    for m in re.finditer(r'^## (.+?)\s*$', body, re.M):
        out.append((m.group(1).lower(), m.group(1)))
    return out


def strip_code(text):
    return re.sub(r'```.*?```', '', text, flags=re.S)


def lint(raw):
    findings = []

    def add(sev, rule, msg):
        findings.append({"severity": sev, "rule": rule, "message": msg})

    fm, body = split_file(raw)
    if not fm:
        add("error", "no-front-matter", "File has no `---` fenced YAML front matter at the top.")
        return findings

    keys = front_matter_keys(fm)
    groups = top_level_groups(fm)
    secs = sections(body)
    sec_lower = [s[0] for s in secs]

    if "name" not in keys:
        add("error", "missing-name", "Front matter has no `name` key (the only required key).")

    pre = body.split("## ", 1)[0].strip()
    if pre:
        first = pre.splitlines()[0][:60]
        add("warning", "preamble",
            f"Content before the first `##`: {first!r}… — that context belongs in CLAUDE.md/AGENTS.md; delete it.")

    gset, sset = set(groups), set(sec_lower)
    for g in groups:
        if g not in sset:
            add("error", "group-without-section", f"Group `{g}` has no `## {g.title()}` section.")
    for low, rawname in secs:
        if low not in gset:
            add("error", "section-without-group",
                f"Section `## {rawname}` annotates no front-matter group; redistribute its statements and delete it.")

    seen = set()
    for low, rawname in secs:
        if low in seen:
            add("error", "duplicate-heading", f"Duplicate section `## {rawname}` — a conformant consumer rejects the file.")
        seen.add(low)

    present_tail = [g for g in CANONICAL_TAIL if g in gset]
    expected = [g for g in groups if g not in CANONICAL_TAIL] + present_tail
    actual = [s for s in sec_lower if s in gset]
    if actual != expected:
        add("warning", "section-order",
            f"Section order is {actual}; expected value groups first, then layout, then components: {expected}.")

    if "colors" in gset and "primary" not in keys:
        add("warning", "missing-primary", "`colors` is present but no `primary` token is defined.")

    refs = sorted(set(re.findall(r'\{([a-z0-9._-]+)\}', raw)))
    for r in refs:
        segs = r.split(".")
        token = segs[1] if len(segs) >= 2 else None
        if token is None or token not in keys:
            add("error", "broken-ref", f"Reference `{{{r}}}` does not resolve to a front-matter key.")

    value_groups = [g for g in groups if g not in CANONICAL_TAIL and g != "components"]
    for g in value_groups:
        sec_body = section_body(body, g)
        if sec_body and re.search(r'^\|.*\|.*\|', sec_body, re.M):
            add("warning", "value-token-with-row",
                f"`## {g.title()}` contains a table; a value group states rules, not a row per token.")

    for g in value_groups:
        sec_body = section_body(body, g)
        if sec_body:
            plain = [ln for ln in sec_body.splitlines()
                     if ln.strip() and not ln.lstrip().startswith(("-", "*", "|", "#", "`"))]
            if len(plain) >= 2:
                add("warning", "value-group-not-list",
                    f"`## {g.title()}` has bare sentences ({len(plain)}); value rules are a `-` bullet list, else they render as one paragraph.")

    body_nc = strip_code(body)

    for m in re.finditer(r'\b(never|avoid|must not|cannot|do not|don\'t)\b', body_nc, re.I):
        line = body_nc[:m.start()].count("\n") + 1
        add("flag", "prohibition",
            f"Possible prohibition {m.group(0)!r} in body (~line {line}); confirm it is a real ban, then flip to the positive fact.")

    for m in re.finditer(r'\b\d+(?:\.\d+)?(?:px|rem|em|ch)\b|\b\d+%|rgba?\(', body_nc):
        line = body_nc[:m.start()].count("\n") + 1
        add("flag", "restated-value",
            f"Possible restated token value {m.group(0)!r} in body (~line {line}); the front matter is the normative source.")

    return findings


def section_body(body, name):
    m = re.search(rf'^## {re.escape(name)}\s*$(.*?)(?=^## |\Z)', body, re.M | re.S | re.I)
    return m.group(1) if m else ""


def add_arguments(ap):
    ap.add_argument("path")
    ap.add_argument("--json", action="store_true", help="emit findings as JSON")


def main(argv=None):
    ap = argparse.ArgumentParser(description="Mechanical DESIGN.md linter.")
    add_arguments(ap)
    return run(ap.parse_args(argv))


def run(args):

    raw = open(args.path, encoding="utf-8").read()
    findings = lint(raw)

    if args.json:
        print(json.dumps(findings, indent=2))
    else:
        order = {"error": 0, "warning": 1, "flag": 2}
        for f in sorted(findings, key=lambda x: order.get(x["severity"], 9)):
            print(f"[{f['severity']:7}] {f['rule']}: {f['message']}")
        errors = sum(1 for f in findings if f["severity"] == "error")
        warns = sum(1 for f in findings if f["severity"] == "warning")
        flags = sum(1 for f in findings if f["severity"] == "flag")
        print(f"\n{errors} error(s), {warns} warning(s), {flags} flag(s) to confirm.")

    return 1 if any(f["severity"] == "error" for f in findings) else 0


if __name__ == "__main__":
    sys.exit(main())
