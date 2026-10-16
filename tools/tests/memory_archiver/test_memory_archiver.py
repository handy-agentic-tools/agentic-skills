"""Smoke tests for the installed `memory-archiver` command (python -m unittest)."""
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

CMD = shutil.which("memory-archiver")


def run(*args):
    return subprocess.run([CMD, *args], capture_output=True, text=True)


@unittest.skipIf(CMD is None, "memory-archiver is not installed on PATH")
class MemoryArchiver(unittest.TestCase):
    def test_help(self):
        r = run("--help")
        self.assertEqual(r.returncode, 0)
        self.assertIn("archive", r.stdout)

    def test_doctor(self):
        self.assertEqual(run("doctor").returncode, 0)

    def test_archive_snapshot_and_immutability(self):
        with tempfile.TemporaryDirectory() as d:
            mem, arc = Path(d, "memory"), Path(d, "archive")
            mem.mkdir()
            (mem / "MEMORY.md").write_text("- index\n")
            (mem / "alpha.md").write_text("---\nname: alpha\n---\nAlpha body.\n")
            (mem / "beta.md").write_text("Beta body.\n")
            man = Path(d, "manifest")
            man.write_text(f"date: 2026-10-16\nsnapshot: 2026-10-16.md\ntitle: Smoke\n"
                           f"context: Test capture.\nmemory_dir: {mem}\narchive_dir: {arc}\n")
            r = run("archive", str(man))
            self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
            snap = (arc / "2026-10-16.md").read_text()
            self.assertIn("## alpha", snap)
            self.assertIn("name: alpha", snap)
            self.assertIn("## beta", snap)
            self.assertNotIn("index", snap.split("\n", 3)[3])
            self.assertIn("2 memories", (arc / "_index.md").read_text())
            r = run("archive", str(man))
            self.assertNotEqual(r.returncode, 0)
            self.assertIn("immutable", r.stderr)


if __name__ == "__main__":
    unittest.main()
