"""cli-watcher: commands of the flp-cli-features skill."""
import argparse
import sys

from ..common.doctor import run_doctor
from . import new_since

TOOLS = []  # new-since needs only the Python standard library; claude is optional


def main(argv=None):
    ap = argparse.ArgumentParser(prog="cli-watcher", description="Commands of the flp-cli-features skill.")
    sub = ap.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("new-since", help="print Claude Code changelog entries newer than a version",
                       description=new_since.USAGE, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--changelog", default=new_since.DEFAULT_URL, metavar="<file-or-url>",
                   help="the changelog to read: a http(s) URL to download, or a local file (default: the Claude Code changelog on GitHub)")
    p.add_argument("version", metavar="<last-checked-version>",
                   help="the version the catalogue already covers, in the form X.Y.Z")
    sub.add_parser("doctor", help="list missing external tools")
    args = ap.parse_args(argv)
    if args.cmd == "doctor":
        return run_doctor("cli-watcher", TOOLS)
    return new_since.main(args.changelog, args.version)


if __name__ == "__main__":
    sys.exit(main())
