"""Prints one row per plan: what it declares, so shell can join it to the tracker.

The ranking and the collision check both need a plan's `plan:` fields, and both
are shell pipelines. This is the one place either of them parses a plan, so the
two cannot come to differ about what a plan says. check-plan parses one too,
for the rules rather than the fields; the bare-path predicate below is copied
there and must match check-plan's.

    issue <TAB> importance <TAB> scope <TAB> estimate <TAB> paths <TAB> file <TAB> goal

A plan the rules cannot read gets a `NOT READ` row in its place and makes the
exit status 1, so a caller never silently drops it from a comparison.
"""
import argparse
import os
import re
import sys

from agentic_skills_tools.marshal import planlib

# The one YAML parser and the one missing-ruamel wording are planlib's.
_yaml = planlib.safe_yaml


def load(path):
    with open(path) as fh:
        return _yaml.load(fh)


def row(path):
    try:
        doc = load(path)
    except Exception as exc:
        return "NOT READ\t%s\tis not readable YAML: %s" % (path, exc)
    if not isinstance(doc, dict):
        return "NOT READ\t%s\tis not a CWL document" % path

    issue = doc.get("plan:issue")
    if not isinstance(issue, int) or isinstance(issue, bool):
        return "NOT READ\t%s\tplan:issue does not name an issue" % path

    imp, sc = doc.get("plan:importance"), doc.get("plan:scope")
    ok = lambda v: isinstance(v, int) and not isinstance(v, bool) and 1 <= v <= 5
    rank = "%d\t%d" % (imp, sc) if ok(imp) and ok(sc) else "\t"

    paths = doc.get("plan:paths")
    if not isinstance(paths, list) or not paths:
        return "NOT READ\t%s\tdeclares no plan:paths" % path
    clean = []
    for p in paths:
        # Whitespace is prose and angle brackets are a pasted skeleton. A bare
        # word is not tested for: VERSION, LICENSE and Makefile are real paths.
        if not isinstance(p, str) or not p.strip() or re.search(r"\s", p) \
           or re.search(r"<[^>]*>", p):
            return "NOT READ\t%s\tnot a bare repo path: %r" % (path, p)
        clean.append(p)

    goal = doc.get("label") or ""
    est = doc.get("plan:estimate") or ""
    return "%d\t%s\t%s\t%s\t%s\t%s" % (
        issue, rank, est, ",".join(clean), path, str(goal).replace("\t", " "))


def inputs(path):
    """The names of a plan's workflow inputs, so a runner knows which it fills."""
    doc = load(path)
    got = (doc or {}).get("inputs") or {}
    return list(got) if isinstance(got, dict) else []


def verdict_findings(doc):
    """The paths, from the repository root, a plan's verdict steps record
    FAIL findings in.

    A FAIL's findings are the next run's repair brief, so the verdict writes
    them beside the plan and the runner both injects that file's contents and
    refuses a repository that would commit them.
    """
    paths = []
    steps = (doc or {}).get("steps") or {}
    if not isinstance(steps, dict):
        return paths
    for step in steps.values():
        if not isinstance(step, dict):
            continue
        run = step.get("run")
        if not (isinstance(run, str) and run.rsplit("/", 1)[-1] == "plan-verdict.cwl"):
            continue
        got = (step.get("in") or {}).get("findings")
        where = got.get("default") if isinstance(got, dict) else None
        if isinstance(where, str) and where:
            paths.append(where)
    return paths


def texts(path):
    """A plan's file-backed text inputs, as name<TAB>path[<TAB>findings], for
    the runner.

    A text - a brief, a criterion - lives in a file beside the plan, named by
    the input's `plan:file`. The runner reads the file and passes its contents
    as the input's value, so what a step receives is the text and never a path.

    A text whose file is one a verdict records FAIL findings in carries the
    third column: no run has written it yet, so the runner passes an empty
    value rather than refusing - the repair step that reads it skips on its
    own done_when until a FAIL puts findings there.
    """
    doc = load(path) or {}
    got = (doc or {}).get("inputs") or {}
    marked = {p.rsplit("/", 1)[-1] for p in verdict_findings(doc)}
    rows = []
    if isinstance(got, dict):
        for name, spec in got.items():
            where = spec.get("plan:file") if isinstance(spec, dict) else None
            if isinstance(where, str) and where:
                row = "%s\t%s" % (name, where)
                if where.rsplit("/", 1)[-1] in marked:
                    row += "\tfindings"
                rows.append(row)
    return rows


def main(argv=None):
    parser = argparse.ArgumentParser(
        prog="marshal plan-index",
        description="Prints one row per plan: what it declares, so shell can"
                    " join it to the tracker. Exit codes: 0 ok, 1 refusal, 2 usage.")
    # The mode exists in both forms - a switch here, PLAN_INDEX_MODE in the
    # environment - and the switch wins.
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--inputs", action="store_true",
                      help="print each plan's workflow input names, for the runner"
                           " (env: PLAN_INDEX_MODE)")
    mode.add_argument("--texts", action="store_true",
                      help="print each plan's file-backed text inputs as"
                           " name<TAB>path[<TAB>findings], for the runner"
                           " (env: PLAN_INDEX_MODE)")
    mode.add_argument("--findings", action="store_true",
                      help="print the paths a plan's verdict steps record"
                           " FAIL findings in (env: PLAN_INDEX_MODE)")
    parser.add_argument("plans", nargs="+", metavar="plan.cwl",
                        help="the plan files to read")
    args = parser.parse_args(argv)

    chosen = next((name for name in ("inputs", "texts", "findings")
                   if getattr(args, name)), None)
    if chosen is None:
        env_mode = os.environ.get("PLAN_INDEX_MODE", "")
        if env_mode:
            if env_mode not in ("inputs", "texts", "findings"):
                parser.error("PLAN_INDEX_MODE is %r, wanted one of"
                             " inputs, texts, findings" % env_mode)
            chosen = env_mode
    if chosen == "inputs":
        for path in args.plans:
            for name in inputs(path):
                print(name)
        return 0
    if chosen == "texts":
        for path in args.plans:
            for text in texts(path):
                print(text)
        return 0
    if chosen == "findings":
        for path in args.plans:
            for where in verdict_findings(load(path)):
                print(where)
        return 0
    bad = 0
    for path in args.plans:
        line = row(path)
        if line.startswith("NOT READ"):
            bad = 1
        print(line)
    return bad


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
