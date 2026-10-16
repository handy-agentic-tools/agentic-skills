"""Report the external tools a command group needs and cannot ship itself."""
import importlib.metadata
import shutil
import subprocess
from dataclasses import dataclass


@dataclass
class Tool:
    name: str       # shown to the reader
    expected: str   # version wanted, "any" when it does not matter
    install: str    # how to get it from its own source
    binary: str = ""   # a program found on PATH
    package: str = ""  # or a Python distribution found in this interpreter
    version_arg: str = "--version"


def _found(tool):
    """Return the installed version string, "" when present without one, None when missing."""
    if tool.package:
        try:
            return importlib.metadata.version(tool.package)
        except importlib.metadata.PackageNotFoundError:
            return None
    path = shutil.which(tool.binary)
    if not path:
        return None
    try:
        out = subprocess.run([path, tool.version_arg], capture_output=True, text=True, timeout=10)
        return ((out.stdout or out.stderr).strip().splitlines() or [""])[0]
    except Exception:
        return ""


def run_doctor(group, tools):
    """Print one line per tool; return 1 if any is missing, else 0."""
    missing = 0
    for t in tools:
        got = _found(t)
        if got is None:
            missing += 1
            print(f"MISSING  {t.name}  expected {t.expected}\n         install: {t.install}")
        else:
            note = f"  ({got})" if got else ""
            warn = ""
            if got and t.expected != "any" and t.package and got != t.expected:
                warn = f"  - expected {t.expected}"
            print(f"ok       {t.name}{note}{warn}")
    if missing:
        print(f"{group} doctor: {missing} missing")
        return 1
    print(f"{group} doctor: everything is present")
    return 0
