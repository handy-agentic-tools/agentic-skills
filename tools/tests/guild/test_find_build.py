"""find_build finds Playwright browsers on Linux and macOS (run: python -m unittest)."""
import os
import pathlib
import subprocess
import tempfile
import unittest

from agentic_skills_tools.guild.scripts import find_build as fb


def touch(path):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("")


class CacheDir(unittest.TestCase):
    def test_linux_default(self):
        self.assertEqual(fb.cache_dir("Linux", {}, "/h"), pathlib.Path("/h/.cache/ms-playwright"))

    def test_linux_xdg(self):
        self.assertEqual(fb.cache_dir("Linux", {"XDG_CACHE_HOME": "/x"}, "/h"),
                         pathlib.Path("/x/ms-playwright"))

    def test_macos_default(self):
        self.assertEqual(fb.cache_dir("Darwin", {}, "/h"),
                         pathlib.Path("/h/Library/Caches/ms-playwright"))

    def test_env_override(self):
        for system in ("Linux", "Darwin"):
            self.assertEqual(fb.cache_dir(system, {"PLAYWRIGHT_BROWSERS_PATH": "/pw"}, "/h"),
                             pathlib.Path("/pw"))


class Find(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.cache = pathlib.Path(self.tmp.name)

    def tearDown(self):
        self.tmp.cleanup()

    def test_linux_newest_first(self):
        touch(self.cache / "chromium-1100/chrome-linux/chrome")
        touch(self.cache / "chromium-1200/chrome-linux64/chrome")
        touch(self.cache / "chromium-tip-of-tree-9999/chrome-linux/chrome")
        got = fb.find("chromium", self.cache, "Linux")
        self.assertEqual([p.parts[-3] for p in got], ["chromium-1200", "chromium-1100"])

    def test_linux_firefox_webkit(self):
        touch(self.cache / "firefox-1400/firefox/firefox")
        touch(self.cache / "webkit-2000/pw_run.sh")
        self.assertEqual(len(fb.find("firefox", self.cache, "Linux")), 1)
        self.assertEqual(len(fb.find("webkit", self.cache, "Linux")), 1)

    def test_macos(self):
        touch(self.cache / "chromium-1200/chrome-mac-arm64/Google Chrome for Testing.app"
              "/Contents/MacOS/Google Chrome for Testing")
        touch(self.cache / "firefox-1400/firefox/Nightly.app/Contents/MacOS/firefox")
        self.assertEqual(len(fb.find("chromium", self.cache, "Darwin")), 1)
        self.assertEqual(len(fb.find("firefox", self.cache, "Darwin")), 1)

    def test_command_uses_env_path(self):
        touch(self.cache / "chromium-1200/chrome-linux/chrome")
        env = dict(os.environ, PLAYWRIGHT_BROWSERS_PATH=str(self.cache))
        out = subprocess.run(["guild", "find-build", "chromium"], env=env,
                             capture_output=True, text=True)
        if os.uname().sysname == "Linux":
            self.assertEqual(out.returncode, 0, out.stderr)
            self.assertTrue(out.stdout.strip().endswith("chrome-linux/chrome"))

    def test_command_missing_cache(self):
        env = dict(os.environ, PLAYWRIGHT_BROWSERS_PATH=str(self.cache / "none"))
        out = subprocess.run(["guild", "find-build", "chromium"], env=env,
                             capture_output=True, text=True)
        self.assertNotEqual(out.returncode, 0)
        self.assertIn("no Playwright cache", out.stderr)


if __name__ == "__main__":
    unittest.main()
