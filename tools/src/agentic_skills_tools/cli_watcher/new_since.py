#!/usr/bin/env python3
"""Print the Claude Code changelog entries newer than a version."""

import re
import shutil
import subprocess
import sys
import urllib.request

USAGE = """Print the Claude Code changelog entries newer than a version.

Usage:
    cli-watcher new-since [--changelog <file-or-url>] <last-checked-version>

<last-checked-version> - the version the catalogue already covers, in the form X.Y.Z.
--changelog             - where to read the changelog. A value that starts with
                          http:// or https:// is downloaded. Any other value is
                          a local file. Default: the Claude Code changelog on GitHub.

Line 1 is always the installed Claude Code version. When claude is not on PATH,
line 1 is "claude not on PATH".

An entry is kept when it starts with - Added, - Changed, - Removed, - Deprecated,
- Fixed, - Improved, - Updated or - Reverted. Each kept line prints as
"[X.Y.Z] <the original line>". The lines keep the changelog file order.
"""

DEFAULT_URL = "https://raw.githubusercontent.com/anthropics/claude-code/main/CHANGELOG.md"
VERSION_ARG = re.compile(r"^\d+\.\d+\.\d+$")
VERSION_HEADING = re.compile(r"^## (\d+)\.(\d+)\.(\d+)$")
KEEP_PREFIXES = ("- Added", "- Changed", "- Removed", "- Deprecated",
                 "- Fixed", "- Improved", "- Updated", "- Reverted")


def _print_claude_line():
    """Print the installed claude version. Say it when claude is not on PATH."""
    if not shutil.which("claude"):
        print("claude not on PATH")
        return
    try:
        out = subprocess.run(["claude", "--version"], capture_output=True,
                             text=True, timeout=30)
        lines = (out.stdout or "").splitlines()
    except (OSError, subprocess.SubprocessError):
        lines = []
    print(lines[0] if lines else "claude not on PATH")


def _load_changelog(source):
    """Return the changelog text, or None after printing the reason on stderr."""
    if source.startswith("http://") or source.startswith("https://"):
        try:
            with urllib.request.urlopen(source, timeout=30) as response:
                return response.read().decode("utf-8")
        except Exception:
            print(f"could not download {source}", file=sys.stderr)
            return None
    try:
        with open(source, encoding="utf-8") as handle:
            return handle.read()
    except OSError:
        print(f"could not read {source}", file=sys.stderr)
        return None


def _print_newer_entries(text, last):
    """Print every kept entry of a newer version. Return how many lines printed."""
    last_triple = tuple(int(part) for part in last.split("."))
    printed = 0
    current = None
    for line in text.splitlines():
        heading = VERSION_HEADING.match(line)
        if heading:
            triple = (int(heading.group(1)), int(heading.group(2)), int(heading.group(3)))
            current = (triple, f"{heading.group(1)}.{heading.group(2)}.{heading.group(3)}")
            continue
        if current and current[0] > last_triple and line.startswith(KEEP_PREFIXES):
            print(f"[{current[1]}] {line}")
            printed += 1
    return printed


def main(changelog, version):
    """Run the command. Return the exit code."""
    if not VERSION_ARG.match(version):
        print(f"new-since: {version} is not a version X.Y.Z", file=sys.stderr)
        return 2
    _print_claude_line()
    text = _load_changelog(changelog)
    if text is None:
        return 2
    if not _print_newer_entries(text, version):
        print(f"nothing new since {version}")
    return 0
