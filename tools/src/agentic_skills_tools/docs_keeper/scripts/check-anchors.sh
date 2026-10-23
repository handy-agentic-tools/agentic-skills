#!/usr/bin/env bash
set -euo pipefail

ROOT="${1:-.}"
[ -d "$ROOT" ] || { echo "check-anchors.sh: not a directory: $ROOT" >&2; exit 2; }

python3 - "$ROOT" <<'PY'
import os, re, sys, unicodedata

root = sys.argv[1]

HEADING   = re.compile(r'^(#{1,6})\s+(.*\S)\s*$')
FENCE     = re.compile(r'^\s*(`{3,}|~{3,})')
EXPLICIT  = re.compile(r'<a\s+id="([^"]+)"')
# A span closes on the same run of backticks that opened it. Matching a single
# pair let a doubled span - ``[`x`](x.md#y)`` - close early and leak its link.
CODE      = re.compile(r'(`+)(?:(?!\1).)*?\1')
# The PR lane's machine-generated dump. Must match check-paragraphs.sh's DUMP
# and the `flp-docs-pr-review` skill's filename rule; change all three together.
DUMP      = re.compile(r'^pr-\d+-dump\.md$')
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

# CommonMark's four destination forms, not just the bare one: a plain path, an
# angle-bracketed path (the only way to write one containing a space), and either
# of those followed by a link title. A regex that matched only the bare form let
# the other three through in silence, which is the worst of the three outcomes.
LINK      = re.compile(r'\]\(\s*(?:<([^<>]*)>|([^()\s]+))(?:\s+(?:"[^"]*"|\'[^\']*\'|\([^()]*\)))?\s*\)')

def slugify(text):
    # Normalise before the filter, not after. A decomposed "á" is a plain "a"
    # plus a combining mark, the mark is not isalnum(), and the filter below
    # would drop it - silently turning an accented heading into an unaccented
    # slug that no correctly written link reaches.
    text = unicodedata.normalize('NFC', text)
    text = re.sub(r'\[([^\]]*)\]\([^)]*\)', r'\1', text)
    out = []
    for ch in text.lower():
        # This filter is what removes backticks and asterisks: neither is
        # alnum, so a heading's emphasis and code markers fall out here and
        # the text they wrapped stays. Stripping them beforehand was dead.
        #
        # The underscore is deliberately kept. It is a letter as far as the
        # slug rule goes, and this family prescribes headings that are
        # filenames, so dropping it made "### application_controller.rb" a
        # heading no correctly written link could reach. The cost is that
        # "_emph_" slugs differently here than on GitHub - see the spec.
        if ch.isalnum() or ch in '_- ':
            out.append('-' if ch == ' ' else ch)
    return ''.join(out)

unclosed = {}

def scan(path):
    """Return (targets, links). Fenced regions are skipped for both."""
    targets, links, seen = set(), [], {}
    fence, opened_at = None, 0
    for n, raw in enumerate(open(path, encoding='utf-8').read().splitlines(), 1):
        m = FENCE.match(raw)
        if m:
            mark = m.group(1)
            if fence is None:
                fence, opened_at = mark, n
            elif len(mark) >= len(fence) and mark[0] == fence[0]:
                fence = None
            continue
        if fence is not None:
            continue
        nocode = CODE.sub('', raw)
        # Same strip the link side uses: an <a id> quoted inside a code span is
        # a rule showing the form of an anchor, not an anchor. Minting it as a
        # target passes a dead link as live - the fenced-block case by another door.
        for i in EXPLICIT.findall(nocode):
            targets.add(i)
        h = HEADING.match(raw)
        if h:
            s = slugify(h.group(2))
            if s in seen:
                seen[s] += 1
                s = f'{s}-{seen[s]}'
            else:
                seen[s] = 0
            targets.add(s)
            continue
        for angled, bare in LINK.findall(nocode):
            links.append((n, angled or bare))
    if fence is not None and os.path.realpath(path) not in frozen:
        # scan() runs once per file for targets and once for links; keying on the
        # path keeps one report rather than two.
        unclosed[path] = opened_at
    return targets, links

files = []
for dirpath, dirnames, filenames in os.walk(root):
    dirnames[:] = [d for d in dirnames if not d.startswith('.')]
    for f in filenames:
        if f.endswith('.md'):
            files.append(os.path.join(dirpath, f))
files.sort()

# Settle this before the first scan: scan() consults it for the fence report.
# Every file is read for targets below; none in this set is reported on.
frozen = immutable_set(files)

targets = {}
for f in files:
    targets[os.path.realpath(f)] = scan(f)[0]

broken, skipped, unresolvable, dead, checked = [], [], [], [], 0
for f in files:
    if os.path.realpath(f) in frozen:
        continue
    _, links = scan(f)
    for line, href in links:
        if href.startswith(('http://', 'https://', 'mailto:')):
            continue
        # A skeleton placeholder is not a link to resolve.
        if '<' in href or '>' in href:
            continue
        rel, _, frag = href.partition('#')
        frag = unicodedata.normalize('NFC', frag)
        is_md = rel.lower().endswith('.md')
        # No fragment and not Markdown: a link to code or an asset. There is
        # nothing here that resolves it, and reporting every one would bury the
        # links that do resolve.
        if not frag and not is_md:
            continue
        target_file = os.path.realpath(f) if not rel \
            else os.path.realpath(os.path.join(os.path.dirname(f), rel))
        if target_file not in targets:
            # Never counted as resolving: a folder whose docs all link outward
            # would otherwise report every link green. Three reasons, kept apart
            # because each has a different remedy - a wider root fixes only the
            # second, and nothing fixes the third but writing the file.
            if not is_md and rel:
                unresolvable.append((os.path.relpath(f, root), line, href))
            elif os.path.exists(target_file):
                skipped.append((os.path.relpath(f, root), line, href))
            else:
                dead.append((os.path.relpath(f, root), line, href))
            continue
        checked += 1
        if not frag:
            continue
        have = {unicodedata.normalize('NFC', t) for t in targets[target_file]}
        if frag not in have:
            broken.append((os.path.relpath(f, root), line, href))

def report_skipped():
    if unclosed:
        print(f'{name}: {len(unclosed)} file(s) carry a fence that never closes:')
        for f, line in sorted(unclosed.items()):
            print(f'  {os.path.relpath(f, root)}:{line}  opened here, never closed')
        print('  Everything after it was skipped, so this run says nothing about it.')
    if dead:
        print(f'{name}: {len(dead)} link(s) DEAD - the target file does not exist:')
        for f, line, href in dead:
            print(f'  {f}:{line}  {href}')
        print('  No root resolves these. Write the file, or strike the link.')
    if skipped:
        print(f'{name}: {len(skipped)} link(s) NOT CHECKED - target outside {root}:')
        for f, line, href in skipped:
            print(f'  {f}:{line}  {href}')
        print('  Re-run from a root that contains those targets to resolve them.')
    if unresolvable:
        print(f'{name}: {len(unresolvable)} link(s) NOT RESOLVABLE - target is not Markdown:')
        for f, line, href in unresolvable:
            print(f'  {f}:{line}  {href}')
        print('  Expected for a code link. No root resolves these; read them by eye.')

name = os.path.basename(os.path.realpath(root))
if broken or dead or unclosed:
    if broken:
        print(f'{name}: {len(broken)} of {checked} resolvable anchor links do not resolve.')
        for f, line, href in broken:
            print(f'  {f}:{line}  {href}')
    report_skipped()
    sys.exit(1)
print(f'{name}: {checked} links resolve across {len(files)} files, '
      f'{len(skipped)} not checked, {len(unresolvable)} not resolvable.')
report_skipped()
PY
