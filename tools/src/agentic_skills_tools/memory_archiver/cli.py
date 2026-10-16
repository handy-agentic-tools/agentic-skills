"""memory-archiver: commands of the memory-archive skill."""
import argparse
import sys

from ..common.doctor import run_doctor
from . import archive

TOOLS = []  # archive needs only the Python standard library


def main(argv=None):
    ap = argparse.ArgumentParser(prog="memory-archiver", description="Commands of the memory-archive skill.")
    sub = ap.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("archive", help="snapshot all memory files into a dated doc and update the index",
                       description=archive.USAGE, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("manifest")
    sub.add_parser("doctor", help="list missing external tools")
    args = ap.parse_args(argv)
    if args.cmd == "doctor":
        return run_doctor("memory-archiver", TOOLS)
    archive.main([args.manifest])
    return 0


if __name__ == "__main__":
    sys.exit(main())
