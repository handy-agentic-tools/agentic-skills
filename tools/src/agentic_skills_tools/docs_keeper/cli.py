"""docs-keeper: checks for project documentation."""
import argparse
import sys
from pathlib import Path

from agentic_skills_tools.common.doctor import Tool, run_doctor
from agentic_skills_tools.common.shell import run_script

SCRIPTS = Path(__file__).resolve().parent / "scripts"
COMMANDS = {
    "check-anchors": ("check-anchors.sh", "check that links and anchors between docs resolve"),
    "check-paragraphs": ("check-paragraphs.sh", "check paragraphs against the length budget"),
}
TOOLS = [
    Tool("bash", "any", "install bash from your OS package manager", binary="bash"),
    Tool("python3", ">=3.9", "https://www.python.org/downloads/", binary="python3"),
]


def main(argv=None):
    ap = argparse.ArgumentParser(prog="docs-keeper", description=__doc__)
    sub = ap.add_subparsers(dest="cmd", required=True)
    for name, (_, helptext) in COMMANDS.items():
        p = sub.add_parser(name, help=helptext, add_help=False)
        p.add_argument("args", nargs=argparse.REMAINDER)
    sub.add_parser("doctor", help="list missing external tools")
    a = ap.parse_args(argv)
    if a.cmd == "doctor":
        return run_doctor("docs-keeper", TOOLS)
    return run_script(SCRIPTS / COMMANDS[a.cmd][0], a.args)


if __name__ == "__main__":
    sys.exit(main())
