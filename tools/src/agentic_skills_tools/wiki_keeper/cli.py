"""wiki-keeper: commands of the llm-wiki skill (packaged shell scripts)."""
import argparse
import sys
from pathlib import Path

from ..common.doctor import Tool, run_doctor
from ..common.shell import run_script

SCRIPTS = Path(__file__).resolve().parent / "scripts"

TOOLS = [
    Tool("defuddle", "any", "npm i -g defuddle-cli", binary="defuddle"),
    Tool("curl", "any", "https://curl.se/download.html or your OS package manager", binary="curl"),
    Tool("node", "any", "https://nodejs.org/en/download", binary="node"),
]

COMMANDS = {
    "defuddle-fetch": ("defuddle-fetch.sh", "fetch an HTML page as clean Markdown with a source header"),
    "fetch-verbatim": ("fetch-verbatim.sh", "fetch a plain-text/Markdown URL verbatim with a source header"),
}


def main(argv=None):
    ap = argparse.ArgumentParser(prog="wiki-keeper", description="Commands of the llm-wiki skill.")
    sub = ap.add_subparsers(dest="cmd", required=True)
    for name, (_, help_) in COMMANDS.items():
        p = sub.add_parser(name, help=help_, description=help_)
        p.add_argument("url")
        p.add_argument("collected", nargs="?", help="collected date (default: today)")
    sub.add_parser("doctor", help="list missing external tools")
    args = ap.parse_args(argv)
    if args.cmd == "doctor":
        return run_doctor("wiki-keeper", TOOLS)
    rest = [args.url] + ([args.collected] if args.collected else [])
    return run_script(SCRIPTS / COMMANDS[args.cmd][0], rest)


if __name__ == "__main__":
    sys.exit(main())
