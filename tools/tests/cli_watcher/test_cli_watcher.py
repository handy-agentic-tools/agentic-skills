"""Tests for the installed `cli-watcher new-since` command (python -m unittest).

No network. The changelog comes from a local fixture. `claude` is a PATH stub.
The tests fail, not skip, when `cli-watcher` is not installed.
"""
import os
import shutil
import stat
import subprocess
import tempfile
import unittest
from pathlib import Path

CMD = shutil.which("cli-watcher")
FIXTURE = Path(__file__).parent / "fixtures" / "CHANGELOG.md"
CLAUDE_LINE = "2.1.10 (Claude Code)"


def run(*args, path_dirs=None):
    """Run cli-watcher. path_dirs replaces PATH when given."""
    env = dict(os.environ)
    if path_dirs is not None:
        env["PATH"] = os.pathsep.join(str(d) for d in path_dirs)
    return subprocess.run([CMD, *args], capture_output=True, text=True, env=env)


def claude_stub(directory):
    stub = Path(directory, "claude")
    stub.write_text(f"#!/bin/sh\necho '{CLAUDE_LINE}'\n")
    stub.chmod(stub.stat().st_mode | stat.S_IEXEC)
    return directory


class NewSince(unittest.TestCase):
    def setUp(self):
        self.assertIsNotNone(CMD, "cli-watcher is not installed on PATH")
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.stub_dir = claude_stub(tmp.name)
        self.path = [self.stub_dir, *os.environ["PATH"].split(os.pathsep)]

    def new_since(self, version, changelog=str(FIXTURE)):
        return run("new-since", "--changelog", changelog, version, path_dirs=self.path)

    def test_help_lists_command(self):
        r = run("--help")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("new-since", r.stdout)

    def test_no_argument_exits_2(self):
        r = run("new-since", "--changelog", str(FIXTURE), path_dirs=self.path)
        self.assertEqual(r.returncode, 2)
        self.assertIn("usage", r.stderr.lower())

    def test_extra_argument_exits_2(self):
        r = run("new-since", "--changelog", str(FIXTURE), "1.0.0", "2.0.0", path_dirs=self.path)
        self.assertEqual(r.returncode, 2)

    def test_bad_version_exits_2(self):
        r = self.new_since("abc")
        self.assertEqual(r.returncode, 2)
        self.assertIn("new-since: abc is not a version X.Y.Z", r.stderr)

    def test_missing_changelog_file_exits_2(self):
        missing = "/nonexistent/CHANGELOG.md"
        r = self.new_since("1.0.0", changelog=missing)
        self.assertEqual(r.returncode, 2)
        self.assertIn(f"could not read {missing}", r.stderr)

    def test_prints_only_newer_entries_and_listed_sections(self):
        r = self.new_since("2.1.9")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(r.stdout.splitlines(), [
            CLAUDE_LINE,
            "[2.1.10] - Added the `--alpha` flag",
            "[2.1.10] - Fixed a crash on start",
        ])

    def test_compares_versions_as_numbers(self):
        r = self.new_since("2.0.5")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(r.stdout.splitlines(), [
            CLAUDE_LINE,
            "[2.1.10] - Added the `--alpha` flag",
            "[2.1.10] - Fixed a crash on start",
            "[2.1.9] - Changed the default model",
            "[2.1.9] - Improved start-up speed",
        ])

    def test_old_version_keeps_every_listed_section(self):
        r = self.new_since("1.9.0")
        self.assertEqual(r.returncode, 0, r.stderr)
        out = r.stdout
        for line in ("[2.0.5] - Removed the legacy login",
                     "[2.0.5] - Deprecated the old config key",
                     "[2.0.5] - Updated the bundled docs",
                     "[2.0.5] - Reverted the colour change"):
            self.assertIn(line, out)
        for dropped in ("Internal:", "Refactored", "Docs only", "draft flag",
                        "first release entry"):
            self.assertNotIn(dropped, out)

    def test_newest_version_prints_nothing_new(self):
        r = self.new_since("2.1.10")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(r.stdout.splitlines(), [CLAUDE_LINE, "nothing new since 2.1.10"])

    def test_without_claude_first_line_says_so(self):
        with tempfile.TemporaryDirectory() as empty:
            r = run("new-since", "--changelog", str(FIXTURE), "2.1.10", path_dirs=[empty])
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(r.stdout.splitlines()[0], "claude not on PATH")


if __name__ == "__main__":
    unittest.main()
