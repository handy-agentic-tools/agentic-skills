"""guild: commands of pr-reviewer, decision-scribe and browser-auditor."""
import argparse
import subprocess
import sys
from pathlib import Path

from agentic_skills_tools.common.doctor import Tool, run_doctor
from agentic_skills_tools.common.shell import run_script

SCRIPTS = Path(__file__).resolve().parent / "scripts"
COMMANDS = {
    "pr-dump": ("pr-dump.sh", "dump a PR's review comments to markdown"),
    "pr-reactions": ("pr-reactions.sh", "show reactions on review comments"),
    "check-decisionlog": ("check-decisionlog.sh", "check a decision log's entries"),
    "find-build": ("find_build.py", "print a Playwright browser build already on disk"),
    "browser-audit": ("harness.py", "capture and diff page measurements with Playwright"),
}
TOOLS = [
    Tool("gh", "any", "https://cli.github.com/", binary="gh"),
    Tool("jq", "any", "https://jqlang.org/download/", binary="jq"),
    Tool("node", "any", "https://nodejs.org/en/download", binary="node"),
    Tool("playwright", "any", "pip install 'agentic-skills-tools[guild]' && python3 -m playwright install",
         package="playwright"),
]


def main(argv=None):
    ap = argparse.ArgumentParser(prog="guild", description=__doc__)
    sub = ap.add_subparsers(dest="cmd", required=True)
    for name, (_, helptext) in COMMANDS.items():
        p = sub.add_parser(name, help=helptext, add_help=False)
        p.add_argument("args", nargs=argparse.REMAINDER)
    sub.add_parser("doctor", help="list missing external tools")
    a = ap.parse_args(argv)
    if a.cmd == "doctor":
        return run_doctor("guild", TOOLS)
    script = SCRIPTS / COMMANDS[a.cmd][0]
    if script.suffix == ".py":
        return subprocess.call([sys.executable, str(script), *a.args])
    return run_script(script, a.args)


if __name__ == "__main__":
    sys.exit(main())
