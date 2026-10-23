#!/usr/bin/env python3

import os
import sys

USAGE = """Snapshot ALL agent-memory files into an immutable dated doc + update the archive index.

Usage:
    memory-archiver archive MANIFEST

MANIFEST - one `key: value` per line, no inline comments:

    date:  snapshot:  title:  context:  memory_dir:  archive_dir:

A filled-in example, and the workflow around this script, live in the
SKILL.md next to this file; this file does not repeat them.
"""

REQUIRED = ("date", "snapshot", "title", "context", "memory_dir", "archive_dir")


def parse_manifest(path):
    with open(path, encoding="utf-8") as f:
        raw = f.read()
    meta = {}
    for line in raw.splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        if ":" not in line:
            sys.exit(f"manifest: not a key:value line: {line!r}")
        k, v = line.split(":", 1)
        meta[k.strip()] = v.strip()
    missing = [k for k in REQUIRED if k not in meta]
    if missing:
        sys.exit(f"manifest: missing required key(s): {', '.join(missing)}")
    if not meta["snapshot"].startswith(meta["date"]):
        sys.exit(f"manifest: snapshot {meta['snapshot']!r} does not start with "
                 f"date {meta['date']!r} - the filename is the date.")
    unfilled = [k for k in ("memory_dir", "archive_dir") if "<" in meta[k] or ">" in meta[k]]
    if unfilled:
        sys.exit(f"manifest: placeholder left unfilled in: {', '.join(unfilled)}")
    return meta


def split_frontmatter(text):
    if not text.startswith("---"):
        return "", text
    rest = text[3:]
    end = rest.find("\n---")
    if end == -1:
        return "", text
    fm = rest[:end]
    body = rest[end + 4:]
    return fm.strip("\n"), body.lstrip("\n")


def main(argv=None):
    argv = sys.argv[1:] if argv is None else list(argv)
    if len(argv) != 1:
        sys.exit(USAGE)
    meta = parse_manifest(argv[0])

    mem_dir = os.path.expanduser(meta["memory_dir"])
    arc_dir = os.path.expanduser(meta["archive_dir"])
    for key, path in (("memory_dir", mem_dir), ("archive_dir", arc_dir)):
        if not os.path.isabs(path):
            sys.exit(f"ABORT - {key} must be an absolute path: {path}")
    if not os.path.isdir(mem_dir):
        sys.exit(f"ABORT - memory_dir is not a directory: {mem_dir}")

    snap_path = os.path.join(arc_dir, meta["snapshot"])
    if os.path.exists(snap_path):
        sys.exit(f"ABORT - {snap_path} already exists and snapshots are immutable.\n"
                 "A new capture needs a new dated filename (same-day recapture: 2026-08-04b.md).")

    slugs = sorted(
        f[:-3] for f in os.listdir(mem_dir)
        if f.endswith(".md") and f != "MEMORY.md"
    )
    if not slugs:
        sys.exit(f"ABORT - no memory files found in {mem_dir}")

    records = []
    unreadable = []
    for slug in slugs:
        fpath = os.path.join(mem_dir, f"{slug}.md")
        if not os.path.isfile(fpath):
            unreadable.append(slug)
            continue
        with open(fpath, encoding="utf-8") as f:
            text = f.read()
        fm, body = split_frontmatter(text)
        records.append({
            "slug": slug,
            "frontmatter": fm,
            "body": body.rstrip("\n"),
            "symlink": os.path.islink(fpath),
        })
    if unreadable:
        sys.exit(f"ABORT - {len(unreadable)} unreadable memory file(s), no snapshot written:\n  "
                 + "\n  ".join(unreadable))

    out = [f"# Archive snapshot - {meta['date']} · {meta['title']}", "", meta["context"], ""]
    for r in records:
        out.append(f"## {r['slug']}")
        if r["symlink"]:
            out.append("- symlink: yes (the entry is a link - never delete in reduction)")
        out.append("")
        if r["frontmatter"]:
            out.append("```yaml")
            out.append(r["frontmatter"])
            out.append("```")
            out.append("")
        out.append(r["body"])
        out.append("")
    os.makedirs(arc_dir, exist_ok=True)
    with open(snap_path, "w", encoding="utf-8") as f:
        f.write("\n".join(out).rstrip("\n") + "\n")

    rebuild_index(arc_dir, meta, len(records))

    syms = [r["slug"] for r in records if r["symlink"]]
    print(f"OK - snapshot {meta['snapshot']}: {len(records)} memories, verbatim.")
    print(f"  {snap_path}")
    print(f"  symlinks flagged: {len(syms)}" + (": " + ", ".join(syms) if syms else ""))
    print(f"  index: {os.path.join(arc_dir, '_index.md')}")


def rebuild_index(arc_dir, meta, count):
    idx_path = os.path.join(arc_dir, "_index.md")
    row = f"- [{meta['date']} · {meta['title']}]({meta['snapshot']}) - {count} memories"
    if os.path.isfile(idx_path):
        with open(idx_path, "a", encoding="utf-8") as f:
            f.write(row + "\n")
        return
    lines = [
        "# Memory archive index", "",
        "Dated snapshots of live memory. Each snapshot is an immutable capture of every",
        "memory file at that date, excluding the MEMORY.md index - a new capture is a new",
        "dated file, never an edit of an old one.",
        "", "## Snapshots (capture order)", "", row,
    ]
    with open(idx_path, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")


if __name__ == "__main__":
    main()
