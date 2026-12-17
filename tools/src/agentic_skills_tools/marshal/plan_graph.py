"""Draws a plan as a graph: cwltool --print-dot for the shape, then a rewrite
that puts each step's own identity on its node - id, label, in and out ports -
because what --print-dot writes on every node is the doc of the tool the step
runs, so a plan rendered as-is is boxes that all say the same thing.

The rewritten dot and the svg land beside the plan, never in a directory of
their own: a rendered graph is a file the reader opens next to what it draws.
The resolved copy cwltool reads and the raw dot are scratch, in a temporary
directory that leaves nothing behind.
"""
import argparse
import os
import re
import shutil
import subprocess
import sys
import tempfile

from agentic_skills_tools.marshal import planlib

ME = "plan-graph"


def rewrite_labels(plan_path, raw_path, out_path):
    """Each node carries its step's id, label and ports, not the tool doc."""
    with open(plan_path, encoding="utf-8") as fh:
        steps = planlib._yaml.load(fh).get("steps") or {}

    def escape(text):
        return text.replace("\\", "\\\\").replace('"', '\\"')

    labels = {}
    for sid, step in steps.items():
        ports_in = ",".join((step.get("in") or {}).keys())
        ports_out = ",".join(step.get("out") or [])
        labels[sid] = "\\n".join([
            sid,
            escape(str(step.get("label", sid))),
            "in: %s  out: %s" % (ports_in, ports_out),
        ])

    with open(raw_path, encoding="utf-8") as fh:
        dot = fh.read()
    node = re.compile(r'"([A-Za-z0-9_]+)" \[([^\]]*)\]')

    def fix(match):
        sid, attrs = match.group(1), match.group(2)
        if sid not in labels:
            return match.group(0)
        attrs = re.sub(r'label="[^"]*"',
                       lambda m: 'label="%s"' % labels[sid], attrs, count=1)
        return '"%s" [%s]' % (sid, attrs)

    with open(out_path, "w", encoding="utf-8") as fh:
        fh.write(node.sub(fix, dot))


def main(argv=None):
    parser = argparse.ArgumentParser(
        prog="marshal " + ME,
        description="Draws a plan as a graph beside it - <stem>.dot and <stem>.svg"
                    " - each node carrying its step's id, label and ports."
                    " Exit codes: 0 ok, 1 refusal, 2 usage.")
    parser.add_argument("plan", metavar="plan.cwl", help="the plan to draw")
    parser.add_argument("--open", action="store_true",
                        help="open the svg in whatever this machine opens one with"
                             " (env: PLAN_GRAPH_OPEN; any non-empty value but"
                             " 0/false opens, and this switch wins)")
    planlib.add_tools_dir(parser)
    planlib.add_cwltool(parser)
    args = parser.parse_args(argv)

    if not shutil.which("dot"):
        raise planlib.Usage("%s: no graphviz dot, and the svg is rendered by it.\n"
                            "  brew install graphviz" % ME)
    if not os.access(args.plan, os.R_OK):
        raise planlib.Usage("%s: cannot read %s" % (ME, args.plan))
    cwltool = planlib.find_cwltool(args.cwltool, ME)

    plan_abs = os.path.realpath(args.plan)
    stem = os.path.join(os.path.dirname(plan_abs),
                        os.path.splitext(os.path.basename(plan_abs))[0])

    with tempfile.TemporaryDirectory() as tmp:
        resolved = planlib.resolve_plan(plan_abs, args.tools_dir, tmp, ME)
        raw = os.path.join(tmp, "raw.dot")
        with open(raw, "w", encoding="utf-8") as fh:
            proc = subprocess.run([cwltool, "--print-dot", resolved],
                                  stdout=fh, stderr=subprocess.DEVNULL)
        if proc.returncode != 0:
            raise planlib.Refusal("%s: cwltool --print-dot refused %s" % (ME, args.plan))
        try:
            rewrite_labels(resolved, raw, stem + ".dot")
        except OSError as exc:
            raise planlib.Refusal("%s: could not rewrite node labels: %s" % (ME, exc))

    rendered = subprocess.run(["dot", "-Tsvg", stem + ".dot", "-o", stem + ".svg"])
    if rendered.returncode != 0:
        raise planlib.Refusal("%s: dot refused the graph" % ME)

    svg = stem + ".svg"
    print(svg)
    # The toggle exists in both forms - the --open switch and PLAN_GRAPH_OPEN -
    # and the switch wins.
    env_open = os.environ.get("PLAN_GRAPH_OPEN", "").strip().lower()
    if args.open or (env_open and env_open not in ("0", "false")):
        opener = shutil.which("xdg-open") or shutil.which("open")
        if opener:
            subprocess.run([opener, svg])
    return 0


if __name__ == "__main__":
    sys.exit(planlib.run_exit(ME, main, sys.argv[1:]))
