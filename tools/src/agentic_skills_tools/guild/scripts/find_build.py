#!/usr/bin/env python3
"""Print the path of a Playwright browser build already on disk.

Looks where Playwright itself installs browsers: PLAYWRIGHT_BROWSERS_PATH when
set, else ~/Library/Caches/ms-playwright (macOS), $XDG_CACHE_HOME/ms-playwright
or ~/.cache/ms-playwright (Linux), %LOCALAPPDATA%/ms-playwright (Windows).
"""

import os
import pathlib
import platform
import re
import sys

RELATIVE = {
    "Darwin": {
        "chromium": ["chrome-mac*/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing",
                     "chrome-mac*/Chromium.app/Contents/MacOS/Chromium"],
        "firefox": ["firefox/*.app/Contents/MacOS/firefox"],
        "webkit": ["pw_run.sh"],
    },
    "Linux": {
        "chromium": ["chrome-linux*/chrome"],
        "firefox": ["firefox/firefox"],
        "webkit": ["pw_run.sh"],
    },
    "Windows": {
        "chromium": ["chrome-win*/chrome.exe"],
        "firefox": ["firefox/firefox.exe"],
        "webkit": ["Playwright.exe"],
    },
}
ENGINES = ("chromium", "firefox", "webkit")


def cache_dir(system=None, env=None, home=None):
    """Return the directory Playwright keeps its browsers in on this machine."""
    system = system or platform.system()
    env = os.environ if env is None else env
    home = pathlib.Path(home) if home else pathlib.Path.home()
    custom = env.get("PLAYWRIGHT_BROWSERS_PATH", "")
    if custom and custom != "0":
        return pathlib.Path(custom).expanduser()
    if system == "Darwin":
        return home / "Library/Caches/ms-playwright"
    if system == "Windows":
        return pathlib.Path(env.get("LOCALAPPDATA", home / "AppData/Local")) / "ms-playwright"
    return pathlib.Path(env.get("XDG_CACHE_HOME") or home / ".cache") / "ms-playwright"


def find(engine, cache, system=None):
    """Return the builds of `engine` in `cache`, newest first."""
    patterns = RELATIVE.get(system or platform.system(), RELATIVE["Linux"])[engine]
    found = []
    for d in sorted(cache.glob(f"{engine}-*"), key=lambda p: int(re.sub(r"\D", "", p.name) or 0),
                    reverse=True):
        if "tip-of-tree" in d.name:
            continue
        for pattern in patterns:
            hit = next((p for p in sorted(d.glob(pattern)) if p.is_file()), None)
            if hit:
                found.append(hit)
                break
    return found


def main():
    args = [x for x in sys.argv[1:] if x != "--all"]
    show_all = "--all" in sys.argv
    if len(args) != 1 or args[0] not in ENGINES:
        sys.exit("usage: guild find-build chromium|firefox|webkit [--all]")
    engine = args[0]

    if os.environ.get("PLAYWRIGHT_BROWSERS_PATH") == "0":
        sys.exit("PLAYWRIGHT_BROWSERS_PATH=0 keeps browsers inside the playwright package; "
                 "find the build there and pass --executable-path")
    cache = cache_dir()
    if not cache.is_dir():
        sys.exit(f"no Playwright cache at {cache} - no builds installed yet\n"
                 f"  python3 -m playwright install {engine}")

    found = find(engine, cache)
    if not found:
        sys.exit(f"no {engine} build found in {cache}\n  python3 -m playwright install {engine}")

    for f in (found if show_all else found[:1]):
        print(f)


if __name__ == "__main__":
    main()
