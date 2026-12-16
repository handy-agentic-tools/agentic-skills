"""Checks a plan against this skill's rules, which CWL validity says nothing about.

`cwltool --validate` answers whether the standard accepts the document. This
answers whether the plan is one somebody may be handed: whether its goal fits,
whether every criterion names its tier and carries what that tier owes, and
whether the step order is written down rather than left to a reader.

Every complaint is a `NOT READ` line naming the file, the step and what is
owed, so the list is the rewrite rather than a report about it.
"""
import argparse
import os
import re
import sys

from agentic_skills_tools.marshal import planlib

# The one YAML parser and the one missing-ruamel wording are planlib's: a
# second answer here to what a plan says would drift from the first.
_yaml = planlib.safe_yaml


def load(path):
    with open(path) as fh:
        return _yaml.load(fh)

GOAL_MAX = 250
BAND_MIN = 800
SPLIT_AT = 5000
P = "plan:"

# The working ceiling is the project's to set, because a repository whose plans
# legitimately run longer must be able to raise it without editing this skill.
# The default is the figure SKILL.md names, and the two must match. The switch
# exists in both forms - --max-chars on the command line, PLAN_MAX_CHARS in the
# environment - and the command line wins.
BAND_MAX = 3000


def resolve_ceiling(cli=None):
    """The working ceiling, from the switch that named it."""
    given, source = cli, "--max-chars"
    if given is None:
        given, source = os.environ.get("PLAN_MAX_CHARS"), "PLAN_MAX_CHARS"
    if given is None:
        return BAND_MAX
    if not given.isdigit():
        sys.exit("check-plan: %s is %r, wanted an integer like 3000" % (source, given))
    return int(given)


def field(obj, name):
    return obj.get(P + name)


def tool_of(step):
    """`plan-shell.cwl` -> `shell`, and anything else -> None.

    A path ending in one of the three names still answers here, so the tier
    checks below read such a step as the tool it meant. The `run:` check
    refuses the path itself, once, rather than leaving the step to be reported
    as a tool nobody recognises.
    """
    run = step.get("run")
    if not isinstance(run, str):
        return None
    m = re.match(r"^plan-(shell|verdict|build)\.cwl$", run.rsplit("/", 1)[-1])
    return m.group(1) if m else None


def default_of(step, key):
    got = (step.get("in") or {}).get(key)
    if isinstance(got, dict):
        return got.get("default")
    return None


def source_of(step, key):
    """The plan input this `in:` entry is wired to, or None when it is a literal."""
    got = (step.get("in") or {}).get(key)
    return got if isinstance(got, str) else None


def file_texts(doc, base, bad, allowed):
    """A plan's file-backed text inputs, resolved against the plan's directory.

    A text - a brief, a criterion - is an execution input, so it lives in a
    file beside the plan under the input's `plan:file`, and what the runner
    sends is the file's contents. The reader here resolves the same file,
    because the rules below judge the text the step receives, never the path.

    A findings file is the one text allowed to be missing: a FAIL verdict
    writes it, so a plan whose findings file is not there yet is one no run
    has refused yet. `allowed` holds those files' names.
    """
    inputs = doc.get("inputs") or {}
    texts = {}
    if not isinstance(inputs, dict):
        return texts
    for name, spec in inputs.items():
        where = spec.get(P + "file") if isinstance(spec, dict) else None
        if not (isinstance(where, str) and where):
            continue
        if os.path.isfile(os.path.join(base, where)):
            texts[name] = where
        elif where.rsplit("/", 1)[-1] in allowed:
            continue
        else:
            bad("", "input %s's plan:file names %s, which is not a file beside this plan"
                % (name, where))
    return texts


def read_text(base, where):
    with open(os.path.join(base, where), encoding="utf-8") as fh:
        return fh.read()


def input_text(name, doc, texts, base):
    """The text a wired plan input carries: its file's contents, or its default."""
    if name in texts:
        return read_text(base, texts[name])
    spec = (doc.get("inputs") or {}).get(name)
    return spec.get("default") if isinstance(spec, dict) else None


def check(path, out):
    def bad(where, what):
        out.append("NOT READ  %s%s  %s" % (path, (":" + where) if where else "", what))

    try:
        doc = load(path)
    except Exception as exc:
        bad("", "is not readable YAML: %s" % exc)
        return

    if not isinstance(doc, dict):
        bad("", "is not a CWL document")
        return
    if doc.get("class") != "Workflow":
        bad("", "is not a Workflow, so it prescribes nothing")
        return

    goal = doc.get("label")
    if not isinstance(goal, str) or not goal.strip():
        bad("", "opens with no label, so it has no goal")
    elif len(goal) > GOAL_MAX:
        bad("", "the goal is %d characters, over %d" % (len(goal), GOAL_MAX))

    for name, lo, hi in (("importance", 1, 5), ("scope", 1, 5)):
        got = field(doc, name)
        if not isinstance(got, int) or isinstance(got, bool) or not lo <= got <= hi:
            bad("", "plan:%s is %r, wanted an integer %d-%d" % (name, got, lo, hi))

    if not isinstance(field(doc, "issue"), int):
        bad("", "plan:issue does not name the issue this plan answers")

    paths = field(doc, "paths")
    if not isinstance(paths, list) or not paths:
        bad("", "plan:paths declares no path, so no collision can be computed")
    else:
        for p in paths:
            # Whitespace is prose and angle brackets are a pasted skeleton. A
            # bare word is not tested for: VERSION, LICENSE and Makefile are all
            # real paths with neither a slash nor an extension.
            # This predicate is copied in plan-index and must match it.
            if not isinstance(p, str) or not p.strip() or re.search(r"\s", p) \
               or re.search(r"<[^>]*>", p):
                bad("", "plan:paths carries %r, which is not a bare repo path" % (p,))

    est = field(doc, "estimate")
    if not isinstance(est, str) or not re.match(r"^\d+k$", est):
        bad("", "plan:estimate is %r, wanted a figure like 40k" % (est,))

    if "repo" not in (doc.get("inputs") or {}):
        bad("", "declares no `repo` input, so no step knows which worktree it runs in")

    base = os.path.dirname(os.path.abspath(path))
    steps = doc.get("steps") or {}
    if not isinstance(steps, dict):
        steps = {}
    # A verdict that records FAIL findings owes the steps that make those
    # findings reach the agent they judge; the loop over them sits after the
    # step rules, so the `tools` map it reads is complete.
    findings = []
    for vname, vstep in steps.items():
        if isinstance(vstep, dict) and tool_of(vstep) == "verdict":
            got = (vstep.get("in") or {}).get("findings")
            where = got.get("default") if isinstance(got, dict) else None
            if isinstance(where, str) and where.strip():
                findings.append((vname, where.strip()))
    texts = file_texts(doc, base, bad, {p.rsplit("/", 1)[-1] for _, p in findings})
    ins = doc.get("inputs") or {}
    planfiles = {}
    if isinstance(ins, dict):
        for name, spec in ins.items():
            where = spec.get(P + "file") if isinstance(spec, dict) else None
            if isinstance(where, str) and where:
                planfiles[name] = where
    declared = set(ins) if isinstance(ins, dict) else set()

    if not steps:
        bad("", "has no steps")
    first = True
    tiers = 0
    tools = {n: tool_of(s) for n, s in steps.items() if isinstance(s, dict)}
    for name, step in steps.items():
        if not isinstance(step, dict):
            bad(name, "is not a step")
            continue
        tool = tool_of(step)
        # A `run:` is one of two things. One of the three tools, named bare,
        # because the runner is what puts those files where a bare name
        # resolves and no directory in the checkout holds a copy to go stale.
        # Or a sub-plan, which is a file beside the plan that names it - and
        # cwltool resolves that at dispatch, so one that misses fails a run
        # rather than a read, which is the wrong end to find it at.
        run = step.get("run")
        if isinstance(run, str):
            # A plan stays portable and carries no paths: an absolute `run:`
            # bakes one machine's filesystem into the document. The runner
            # passes such a value through unchanged, but this gate is what
            # decides what a plan may contain, and it refuses it.
            if os.path.isabs(run):
                bad(name, "names %s by an absolute path, and a plan stays portable:"
                          " name the tool by its bare name, %s, or the sub-plan as"
                          " a file beside this plan"
                    % (run, run.rsplit("/", 1)[-1]))
            elif tool:
                # A relative path is refused because the runner supplies the
                # tools; the bare name is what resolves from --tools-dir.
                if "/" in run:
                    bad(name, "names %s, and the runner supplies the tools: name it "
                              "by its bare name, %s" % (run, run.rsplit("/", 1)[-1]))
            elif not os.path.isfile(
                    os.path.join(os.path.dirname(os.path.abspath(path)), run)):
                bad(name, "names %s, which is not a file beside this plan" % run)
        label = step.get("label")
        if not isinstance(label, str) or not label.strip():
            bad(name, "carries no label, so nothing on the page says what it is for")
            label = ""

        after = (step.get("in") or {}).get("after")
        if not first and not after:
            bad(name, "names no `after`, so its place in the order is not written down")
        first = False

        if tool == "build":
            for key in ("model", "done_when", "commit"):
                if default_of(step, key) in (None, ""):
                    bad(name, "dispatches an agent with no %s" % key)
            # A brief is a text, and a text lives in a file beside the plan and
            # is wired into the step, the way `command` already is.
            src = source_of(step, "brief")
            if default_of(step, "brief") in (None, ""):
                if not src:
                    bad(name, "dispatches an agent with no brief")
                elif src not in declared:
                    bad(name, "wires brief to %s, which the plan does not declare" % src)

        tier = field(step, "tier")
        if tier is None:
            if tool == "verdict":
                bad(name, "waits on a person and carries no plan:tier")
            continue
        tiers += 1
        if tier not in (1, 2, 3, 4):
            bad(name, "plan:tier is %r, wanted 1-4" % (tier,))
            continue
        if not label.startswith("[%d]" % tier):
            bad(name, "the label does not open with [%d] to match plan:tier" % tier)
        if tier in (1, 2):
            if tool != "shell":
                bad(name, "is tier %d but does not run plan-shell.cwl" % tier)
            else:
                src = source_of(step, "command")
                if not src and not (default_of(step, "command") or "").strip():
                    bad(name, "is tier %d and names no command" % tier)
                # The command is the specification of the work it judges, and a
                # brief restating that specification in prose is a second copy
                # of it. Only the machine's copy decides, so every wording the
                # two drift apart by is one the agent could not have known of.
                judged = (source_of(step, "after") or "").split("/")[0]
                if tools.get(judged) == "build" \
                   and (not src or source_of(steps[judged], "checks") != src):
                    bad(name, "judges %s's work with a command that step never reads; "
                              "declare the command as one plan input, and wire that "
                              "input into this step and into %s's checks"
                        % (judged, judged))
        else:
            if tool != "verdict":
                bad(name, "is tier %d but does not run plan-verdict.cwl" % tier)
            if not (field(step, "runner") or "").strip():
                bad(name, "is tier %d and names no plan:runner" % tier)
            crit_src = source_of(step, "criterion")
            crit = default_of(step, "criterion")
            if crit_src:
                if crit_src in declared:
                    crit = input_text(crit_src, doc, texts, base)
                else:
                    bad(name, "wires criterion to %s, which the plan does not declare"
                              % crit_src)
                    crit = None
            if not (crit or "").strip():
                bad(name, "is tier %d and names no criterion to answer" % tier)
            # A plan is read after every landing and every landing moves the
            # tree. Nothing re-runs a criterion above tier 2, so a count written
            # into one is false by the next step and the document pays for it.
            # A version carries a dot, so only a bare count is caught here.
            for n in re.findall(r"(?<![\w.])\d+(?![\w.])", crit or ""):
                bad(name, "carries the count %s, so it describes the tree it starts "
                          "from; write what names the comparison instead, and let "
                          "the run produce the number" % n)
        if tier > 1 and not (field(step, "because") or "").strip():
            bad(name, "is tier %d and no plan:because says what tier %d cannot observe"
                % (tier, tier - 1))

    # A FAIL verdict's findings must reach the agent step they judge: a
    # verdict the agent never reads cannot be fixed, and a repair whose
    # done_when passes on the defect is skipped rather than dispatched. The
    # findings file is the whole channel, so each piece of it is checked -
    # the text input that carries the file, the agent step that reads it as
    # its brief, the done_when that keeps the repair pending, and the order
    # that puts the repair before the verdict that refuses the run.
    def after_names(name):
        step = steps.get(name)
        got = (step.get("in") or {}).get("after") if isinstance(step, dict) else None
        if isinstance(got, str):
            return [got.split("/")[0]]
        if isinstance(got, list):
            return [a.split("/")[0] for a in got if isinstance(a, str)]
        return []

    def reaches(start, target):
        seen = set()
        stack = list(after_names(start))
        while stack:
            n = stack.pop()
            if n == target:
                return True
            if n not in seen and n in steps:
                seen.add(n)
                stack.extend(after_names(n))
        return False

    for vname, where in findings:
        base_name = where.rsplit("/", 1)[-1]
        if not source_of(steps[vname], "repo"):
            bad(vname, "records its findings in %s but wires no repo, the worktree"
                      " the findings file is written in" % where)
        matches = [n for n, f in planfiles.items() if f.rsplit("/", 1)[-1] == base_name]
        if not matches:
            bad(vname, "records its findings in %s, and no text input beside this"
                      " plan carries that file" % where)
            continue
        tname = matches[0]
        repair = None
        for rname, rstep in steps.items():
            if tool_of(rstep) == "build" and source_of(rstep, "brief") == tname:
                repair = rname
                break
        if repair is None:
            bad(vname, "records its findings in %s, and no agent step runs on %s"
                      " as its brief" % (where, tname))
            continue
        dw = default_of(steps[repair], "done_when")
        if source_of(steps[repair], "done_when") or base_name not in (dw or ""):
            bad(repair, "runs on %s with a done_when that passes while the findings"
                        " sit unconsumed; write one that fails until the verdict's"
                        " step has consumed them, like test ! -f %s"
                % (tname, where))
        if not reaches(vname, repair):
            bad(vname, "waits above %s, which never runs before it - a step after a"
                      " refused verdict never runs at all" % repair)

    if tiers == 0:
        bad("", "carries no criterion, so nothing in it can establish that it is done")

    # Characters, never bytes: a text with diacritics is longer in bytes than in
    # characters, and a byte counter refuses plans this rule never did.
    try:
        size = len(open(path, encoding="utf-8").read())
    except UnicodeDecodeError:
        size = len(open(path, "rb").read())
    if size > SPLIT_AT:
        bad("", "is %d characters, past the %d split point" % (size, SPLIT_AT))
    elif size > BAND_MAX:
        bad("", "is %d characters, over the %d working ceiling - cut, do not compress"
            % (size, BAND_MAX))
    elif size < BAND_MIN:
        bad("", "is %d characters, under %d - read it as missing a field"
            % (size, BAND_MIN))


def main(argv):
    parser = argparse.ArgumentParser(
        prog="marshal check-plan",
        description="Checks a plan against this skill's rules, which CWL validity"
                    " says nothing about. Exit codes: 0 ok, 1 refusal, 2 usage.")
    parser.add_argument("plans", nargs="+", metavar="plan.cwl",
                        help="the plan files to check")
    parser.add_argument("--max-chars", metavar="N", default=None,
                        help="working ceiling for a plan's size"
                             " (env: PLAN_MAX_CHARS; default: 3000)")
    args = parser.parse_args(argv)

    global BAND_MAX
    BAND_MAX = resolve_ceiling(args.max_chars)

    out = []
    for path in args.plans:
        check(path, out)
    for line in out:
        print(line)
    if out:
        return 1
    print("every plan carries its goal, its rank, its paths and a checked criterion")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
