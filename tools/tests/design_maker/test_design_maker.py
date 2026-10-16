"""Smoke tests for the installed `design-maker` command (python -m unittest)."""
import json
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

CMD = shutil.which("design-maker")

GOOD = """---
name: Demo
colors:
  primary: "#112233"
layout:
  gutter: 16px
---
## Colors

- Primary carries the brand on {colors.primary}.

## Layout

- Content sits on a single column.
"""


def run(*args):
    return subprocess.run([CMD, *args], capture_output=True, text=True)


@unittest.skipIf(CMD is None, "design-maker is not installed on PATH")
class DesignMaker(unittest.TestCase):
    def test_help(self):
        r = run("--help")
        self.assertEqual(r.returncode, 0)
        self.assertIn("lint", r.stdout)

    def test_doctor(self):
        self.assertEqual(run("doctor").returncode, 0)

    def test_lint_clean_and_broken(self):
        with tempfile.TemporaryDirectory() as d:
            good = Path(d, "DESIGN.md")
            good.write_text(GOOD)
            r = run("lint", str(good), "--json")
            self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
            self.assertFalse([f for f in json.loads(r.stdout) if f["severity"] == "error"])
            bad = Path(d, "BAD.md")
            bad.write_text(GOOD.replace("{colors.primary}", "{colors.nope}"))
            r = run("lint", str(bad))
            self.assertEqual(r.returncode, 1)
            self.assertIn("broken-ref", r.stdout)


if __name__ == "__main__":
    unittest.main()
