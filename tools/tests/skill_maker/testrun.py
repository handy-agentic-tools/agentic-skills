
import os
import shutil
import tempfile
from pathlib import Path

FAILURES = []
SKIPS = []


def skill_dir():
    """The skill-maker skill the repo-content tests read: SKILL_MAKER_DIR, else None."""
    d = os.environ.get("SKILL_MAKER_DIR")
    return Path(d).resolve() if d else None


def skip(name, reason):
    SKIPS.append(f"{name}: {reason}")


def command():
    """The installed `skill-maker` command, as an argv prefix."""
    found = shutil.which("skill-maker")
    if not found:
        raise RuntimeError("skill-maker is not on PATH; install the package first")
    return [found]


def expect(name, condition, detail=""):
    if not condition:
        FAILURES.append(f"{name}: {detail}")


def main(namespace):
    tests = [v for k, v in sorted(namespace.items()) if k.startswith("test_")]
    for test in tests:
        with tempfile.TemporaryDirectory() as tmp:
            try:
                test(tmp)
            except Exception as exc:
                FAILURES.append(f"{test.__name__}: raised {exc!r}")

    for line in SKIPS:
        print(f"  SKIPPED {line}")
    skipped = len(SKIPS)
    if FAILURES:
        print(f"{len(FAILURES)} of {len(tests)} failed, {skipped} skipped\n")
        for line in FAILURES:
            print(f"  {line}")
        return 1
    print(f"{len(tests) - skipped} passed, {skipped} skipped")
    return 0
