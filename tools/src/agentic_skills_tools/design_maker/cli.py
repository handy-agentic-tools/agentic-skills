"""design-maker: commands of the design-maker skill."""
import argparse
import sys

from ..common.doctor import run_doctor
from . import lint

TOOLS = []  # lint needs only the Python standard library


def main(argv=None):
    ap = argparse.ArgumentParser(prog="design-maker", description="Commands of the design-maker skill.")
    sub = ap.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("lint", help="mechanically lint a DESIGN.md file")
    lint.add_arguments(p)
    sub.add_parser("doctor", help="list missing external tools")
    args = ap.parse_args(argv)
    if args.cmd == "doctor":
        return run_doctor("design-maker", TOOLS)
    return lint.run(args)


if __name__ == "__main__":
    sys.exit(main())
