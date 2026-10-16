#!/usr/bin/env bash
set -euo pipefail

ROOT="${1:-.}"
BUDGET="${2:-250}"
[ -d "$ROOT" ] || { echo "check-paragraphs.sh: not a directory: $ROOT" >&2; exit 2; }
case "$BUDGET" in ''|*[!0-9]*) echo "check-paragraphs.sh: budget must be an integer: $BUDGET" >&2; exit 2 ;; esac

python3 - "$ROOT" "$BUDGET" <<'PY'
import os, re, sys

root, budget = sys.argv[1], int(sys.argv[2])

FENCE   = re.compile(r'^\s*(`{3,}|~{3,})')
HEADING = re.compile(r'^\s*#{1,6}\s')
TABLE   = re.compile(r'^\s*\|')
HTML    = re.compile(r'^\s*<')
ITEM    = re.compile(r'^(\s*)(?:[-*+]\s+(?:\[[ xX]\]\s+)?|\d+[.)]\s+)')
QUOTE   = re.compile(r'^\s*>\s?')
# The PR lane's machine-generated dump. Must match check-anchors.sh's DUMP and
# the `flp-docs-pr-review` skill's filename rule; change all three together.
DUMP    = re.compile(r'^pr-\d+-dump\.md$')
def immutable_set(files):
    """Files the folder declares immutable: the PR dumps, and the brief the
    README's Source line names. Read for targets, never reported on."""
    # Every member is a realpath, because that is what the caller tests against:
    # on a platform where /tmp is a symlink the two spellings never match.
    out = {os.path.realpath(f) for f in files if DUMP.match(os.path.basename(f))}
    for f in files:
        if os.path.basename(f).lower() != 'readme.md':
            continue
        for line in open(f, encoding='utf-8').read().splitlines():
            if not line.lstrip().startswith('**Source.**'):
                continue
            m = re.search(r'\]\(\s*<?([^<>()\s]+)>?', line)
            if m and m.group(1).lower().endswith('.md'):
                out.add(os.path.realpath(os.path.join(os.path.dirname(f), m.group(1))))
    return out

DEST    = re.compile(r'\]\([^()]*\)')
URL     = re.compile(r'<https?://[^>]*>|https?://\S+')
CODE    = re.compile(r'(`+)(?:(?!\1).)*?\1')

def weight(text):
    """Characters a reader carries: URLs and code spans collapse to one token."""
    return len(CODE.sub('x', URL.sub('x', DEST.sub('](x)', text))).strip())

unclosed = []

def paragraphs(path):
    """Yield (line number, text) for every prose paragraph in the file."""
    fence, buf, start, opened_at = None, [], 0, 0
    lines = open(path, encoding='utf-8').read().splitlines()
    first = 0
    if lines and lines[0].rstrip() == '---':
        for i in range(1, len(lines)):
            if lines[i].rstrip() == '---':
                first = i + 1
                break
    for n, raw in enumerate(lines[first:], first + 1):
        m = FENCE.match(raw)
        if m:
            mark = m.group(1)
            if fence is None:
                fence, opened_at = mark, n
                if buf: yield start, ' '.join(buf); buf = []
            elif len(mark) >= len(fence) and mark[0] == fence[0]:
                fence = None
            continue
        if fence is not None:
            continue
        line = QUOTE.sub('', raw)
        if not line.strip() or HEADING.match(line) or TABLE.match(line) or HTML.match(line):
            if buf: yield start, ' '.join(buf); buf = []
            continue
        item = ITEM.match(line)
        if item:
            # Any marker starts a new claim. Only an unmarked wrapped line folds in.
            if buf: yield start, ' '.join(buf); buf = []
            start = n
            buf.append(line[item.end():].strip())
            continue
        if not buf:
            start = n
        buf.append(line.strip())
    if buf: yield start, ' '.join(buf)
    if fence is not None:
        unclosed.append((path, opened_at))

files = []
for dirpath, dirnames, filenames in os.walk(root):
    dirnames[:] = [d for d in dirnames if not d.startswith('.')]
    files += [os.path.join(dirpath, f) for f in filenames if f.endswith('.md')]
files.sort()

frozen = immutable_set(files)
over, counted = [], 0
for f in files:
    if os.path.realpath(f) in frozen:
        continue
    for line, text in paragraphs(f):
        counted += 1
        w = weight(text)
        if w > budget:
            over.append((os.path.relpath(f, root), line, w, text[:60]))

name = os.path.basename(os.path.realpath(root))
if unclosed:
    print(f'{name}: {len(unclosed)} file(s) carry a fence that never closes:')
    for f, line in unclosed:
        print(f'  {os.path.relpath(f, root)}:{line}  opened here, never closed')
    print('  Everything after it was skipped, so this run says nothing about it.')
if over:
    print(f'{name}: {len(over)} of {counted} paragraphs run past {budget} characters.')
    for f, line, w, head in over:
        print(f'  {f}:{line}  {w} chars - {head}...')
    print('  Split each into one claim per paragraph. Compressing hides the second claim.')
    sys.exit(1)
if unclosed:
    sys.exit(1)
print(f'{name}: {counted} paragraphs across {len(files)} files, none past {budget} characters.')
PY
