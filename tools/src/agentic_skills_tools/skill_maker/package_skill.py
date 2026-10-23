#!/usr/bin/env python3
USAGE = """
Skill Packager

Creates a distributable .skill file of a skill folder.

Derived from Anthropic's skill-creator (Apache License 2.0); modified for this skill.

Usage, which must match the command references/handover.md documents:
    skill-maker package <skill-dir> [output-directory]

Example:
    skill-maker package . ./dist
"""

import fnmatch
import sys
import zipfile
from pathlib import Path
from agentic_skills_tools.skill_maker.audit_skill import BLOCKING_FINDINGS, CHECKS, ROOT_SKIP_DIRS, SKIP_DIRS

EXCLUDE_GLOBS = {"*.pyc"}
EXCLUDE_FILES = {".DS_Store"}


def should_exclude(rel_path: Path) -> bool:
    parts = rel_path.parts
    if any(part in SKIP_DIRS for part in parts):
        return True
    if len(parts) > 1 and parts[1] in ROOT_SKIP_DIRS:
        return True
    name = rel_path.name
    if name in EXCLUDE_FILES:
        return True
    return any(fnmatch.fnmatch(name, pat) for pat in EXCLUDE_GLOBS)


def package_skill(skill_path, output_dir=None):
    skill_path = Path(skill_path).resolve()

    if not skill_path.exists():
        print(f"❌ Error: Skill folder not found: {skill_path}")
        return None

    if not skill_path.is_dir():
        print(f"❌ Error: Path is not a directory: {skill_path}")
        return None

    skill_md = skill_path / "SKILL.md"
    if not skill_md.exists():
        print(f"❌ Error: SKILL.md not found in {skill_path}")
        return None

    print("🔍 Auditing skill...")
    blocking, advisory = [], []
    for check in CHECKS:
        check(skill_path, lambda kind, msg:
              (blocking if kind in BLOCKING_FINDINGS else advisory).append(msg))
    if blocking:
        print(f"❌ {len(blocking)} blocking finding(s) - the skill would not install:")
        for msg in blocking:
            print(f"   {msg}")
        return None
    if advisory:
        print(f"⚠️  {len(advisory)} style finding(s). Run: skill-maker audit {skill_path}\n")
    else:
        print("✅ No mechanical findings\n")

    skill_name = skill_path.name
    if output_dir:
        output_path = Path(output_dir).resolve()
        output_path.mkdir(parents=True, exist_ok=True)
    else:
        output_path = Path.cwd()

    skill_filename = output_path / f"{skill_name}.skill"

    try:
        with zipfile.ZipFile(skill_filename, 'w', zipfile.ZIP_DEFLATED) as zipf:
            for file_path in skill_path.rglob('*'):
                if not file_path.is_file():
                    continue
                arcname = file_path.relative_to(skill_path.parent)
                if should_exclude(arcname):
                    print(f"  Skipped: {arcname}")
                    continue
                zipf.write(file_path, arcname)
                print(f"  Added: {arcname}")

        print(f"\n✅ Successfully packaged skill to: {skill_filename}")
        return skill_filename

    except Exception as e:
        print(f"❌ Error creating .skill file: {e}")
        return None


def main(argv=None):
    if argv is not None:
        sys.argv = argv
    if len(sys.argv) < 2:
        print(USAGE.strip())
        sys.exit(1)

    skill_path = sys.argv[1]
    output_dir = sys.argv[2] if len(sys.argv) > 2 else None

    print(f"📦 Packaging skill: {skill_path}")
    if output_dir:
        print(f"   Output directory: {output_dir}")
    print()

    result = package_skill(skill_path, output_dir)

    if result:
        sys.exit(0)
    else:
        sys.exit(1)


if __name__ == "__main__":
    main()
