"""Both halves of what makes a plan runnable: the standard accepts the document,
and this skill's own rules hold over it. Either one alone passes a plan the
other refuses, so nothing dispatches a plan that has not been through both.

The standard is shown a resolved copy of the plan, written into a temporary
directory: the same rewrite of every `run:` into an absolute path the runner
dispatches, so a bare tool name resolves for the standard exactly as it will
at the run. A read leaves nothing behind, which is the difference between
this and a run.
"""
import argparse
import os
import subprocess
import sys
import tempfile

from agentic_skills_tools.marshal import check_plan, planlib


def run(plans, tools_dir, cwltool, me="validate-plan", max_chars=None):
    rc = 0
    with tempfile.TemporaryDirectory() as tmp:
        for n, plan in enumerate(plans, 1):
            dest = os.path.join(tmp, str(n))
            resolved = planlib.resolve_plan(plan, tools_dir, dest, me)
            proc = subprocess.run([cwltool, "--validate", resolved],
                                  capture_output=True, text=True)
            if proc.returncode != 0:
                # The line names the plan as it was authored, because that is
                # the file whose reader has to change something.
                print("NOT READ  %s  the standard refuses it:" % plan)
                out = (proc.stdout + proc.stderr).rstrip("\n")
                for line in out.splitlines():
                    print("          %s" % line)
                rc = 1

    check_plan.BAND_MAX = check_plan.resolve_ceiling(max_chars)
    complaints = []
    for plan in plans:
        check_plan.check(plan, complaints)
    for line in complaints:
        print(line)
    if complaints:
        rc = 1
    if rc == 0:
        print("every plan carries its goal, its rank, its paths and a checked criterion")
    return rc


def main(argv=None):
    me = "validate-plan"
    parser = argparse.ArgumentParser(
        prog="marshal " + me,
        description="The standard's check of a plan and this skill's own rules"
                    " over it, together. Exit codes: 0 ok, 1 refusal, 2 usage.")
    parser.add_argument("plans", nargs="+", metavar="plan.cwl",
                        help="the plan files to validate")
    planlib.add_tools_dir(parser)
    planlib.add_cwltool(parser)
    parser.add_argument("--max-chars", metavar="N", default=None,
                        help="working ceiling for a plan's size"
                             " (env: PLAN_MAX_CHARS; default: 3000)")
    args = parser.parse_args(argv)
    for plan in args.plans:
        if not os.access(plan, os.R_OK):
            raise planlib.Usage("%s: cannot read %s" % (me, plan))
    cwltool = planlib.find_cwltool(args.cwltool, me)
    return run(args.plans, args.tools_dir, cwltool, me, args.max_chars)


if __name__ == "__main__":
    sys.exit(planlib.run_exit("validate-plan", main, sys.argv[1:]))
