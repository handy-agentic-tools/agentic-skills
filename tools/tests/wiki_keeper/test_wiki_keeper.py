"""Smoke tests for the installed `wiki-keeper` command (python -m unittest).

Offline: a local HTTP server serves the fixtures, and a stub stands in for defuddle.
"""
import functools
import http.server
import os
import shutil
import subprocess
import tempfile
import threading
import unittest
from pathlib import Path

CMD = shutil.which("wiki-keeper")

STUB = """#!/usr/bin/env bash
# stub defuddle: `parse URL -j|--md -o OUT`
out=""; mode=""
while [ $# -gt 0 ]; do case "$1" in -o) out="$2"; shift;; -j) mode=j;; --md) mode=md;; esac; shift; done
if [ "$mode" = j ]; then printf '{"title":"Stub Title","published":"2026-01-02"}' > "$out"
else printf 'Extracted body.\\n' > "$out"; fi
"""


def run(*args, env=None):
    return subprocess.run([CMD, *args], capture_output=True, text=True,
                          env={**os.environ, **(env or {})})


@unittest.skipIf(CMD is None, "wiki-keeper is not installed on PATH")
class WikiKeeper(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.dir = tempfile.TemporaryDirectory()
        root = Path(cls.dir.name)
        (root / "notes.md").write_text("## Notes Title\n\nPlain text.\n")
        (root / "page.html").write_text("<!DOCTYPE html>\n<html><body>x</body></html>\n")
        handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=str(root))
        handler.log_message = lambda *a: None
        cls.srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
        threading.Thread(target=cls.srv.serve_forever, daemon=True).start()
        cls.base = f"http://127.0.0.1:{cls.srv.server_address[1]}"
        cls.stub = root / "defuddle"
        cls.stub.write_text(STUB)
        cls.stub.chmod(0o755)

    @classmethod
    def tearDownClass(cls):
        cls.srv.shutdown()
        cls.dir.cleanup()

    def test_help(self):
        r = run("--help")
        self.assertEqual(r.returncode, 0)
        self.assertIn("defuddle-fetch", r.stdout)
        self.assertIn("fetch-verbatim", r.stdout)

    def test_doctor_runs(self):
        # 0 when defuddle/curl/node are present, 1 when any is missing; both are valid here
        r = run("doctor")
        self.assertIn(r.returncode, (0, 1))
        self.assertIn("wiki-keeper doctor", r.stdout)

    @unittest.skipIf(shutil.which("curl") is None, "curl is not installed")
    def test_fetch_verbatim(self):
        r = run("fetch-verbatim", f"{self.base}/notes.md", "2026-10-16")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertTrue(r.stdout.startswith("# Notes Title\n"))
        self.assertIn("> Collected: 2026-10-16", r.stdout)
        self.assertIn("Plain text.", r.stdout)
        self.assertEqual(run("fetch-verbatim", f"{self.base}/page.html").returncode, 4)
        self.assertEqual(run("fetch-verbatim", f"{self.base}/missing").returncode, 3)

    @unittest.skipIf(shutil.which("node") is None, "node is not installed")
    def test_defuddle_fetch_with_stub(self):
        r = run("defuddle-fetch", f"{self.base}/page.html", "2026-10-16",
                env={"DEFUDDLE_BIN": str(self.stub)})
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertTrue(r.stdout.startswith("# Stub Title\n"))
        self.assertIn("> Published: 2026-01-02", r.stdout)
        self.assertIn("Extracted body.", r.stdout)


if __name__ == "__main__":
    unittest.main()
