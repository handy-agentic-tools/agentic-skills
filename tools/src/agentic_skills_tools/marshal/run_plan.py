"""Runs a plan. Everything about the order, the retries and which gate runs is
in the plan and in cwltool; nothing here asks an agent what happened.

A run is resumable: the same command is what answers a check a person owes,
and each step's own `done_when` is what stops it doing its work twice. That
only holds while the tree has not moved off the commit the run started from,
which is what `base` below pins.

What cwltool is handed is a resolved copy of the plan under the run dir:
every `run:` value rewritten to an absolute path - the three tool names from
--tools-dir, sub-plans from beside the authored plan - so the bare names a
portable plan carries resolve without anything being staged or copied.
"""
import argparse
import hashlib
import os
import re
import subprocess
import sys
from datetime import datetime, timezone

from agentic_skills_tools.marshal import plan_index, planlib, validate_plan

ME = "run-plan"


def git(root, *args):
    return subprocess.run(["git", "-C", root, *args], capture_output=True, text=True)


def read_plan_conf(root):
    """The identity and the two policy keys a repository declares.

    Parsed line by line rather than executed: the file is data, and running it
    would do whatever a repository put in it. Line numbers ride along, because
    a refusal below names the line a value sits on.
    """
    values = {"author_name": "", "author_email": "", "sign": "", "push": ""}
    lines = {"sign": 0, "push": 0}
    conf = os.path.join(root, "plan.conf")
    if os.access(conf, os.R_OK):
        with open(conf, encoding="utf-8") as fh:
            for lineno, raw in enumerate(fh, 1):
                key, _, value = raw.rstrip("\n").partition("=")
                key = re.sub(r"\s", "", key)
                # A blank line and a commented one name no key, and the checks
                # below would otherwise read a commented-out key as a value
                # nobody can spell.
                if not key or key.startswith("#"):
                    continue
                if key in values:
                    values[key] = value.strip()
                    if key in lines:
                        lines[key] = lineno
    return values, lines


def halted_of(log_text):
    """The reason a reader ran this, which cwltool prints a screen back."""
    out, printing = [], False
    for line in log_text.splitlines():
        if line.startswith("HALTED"):
            printing = True
        if printing:
            out.append(line)
            if line.startswith("Rerun"):
                printing = False
    out.extend(line for line in log_text.splitlines() if line.startswith("REFUSED"))
    return out


def steps_and_commits(log_text, start):
    """Every step that is not skipped reports the HEAD it ended on, committing
    or not, so the SHA alone cannot say which step made it: a step that commits
    nothing reports the one it inherited. The commit is the step where the SHA
    first moves, which is why this walks the log in order against the commit
    the run started from, rather than deduplicating the SHAs afterwards."""
    rows, prev, job = [], start, ""
    for line in log_text.splitlines():
        m = re.search(r"\[(job|step) ([A-Za-z0-9_-]+)\]", line)
        if m:
            job = m.group(2)
        if line.startswith("--- HEAD "):
            fields = line.split()
            if len(fields) >= 3 and fields[2] != prev:
                rows.append("  %-24s %s" % (job, fields[2]))
                prev = fields[2]
    return rows


def main(argv=None):
    parser = argparse.ArgumentParser(
        prog="marshal " + ME, allow_abbrev=False,
        description="Runs a plan. Exit codes: 0 ok, 1 refusal, 2 usage.",
        epilog="Anything after the plan that this runner does not know is handed"
               " to cwltool as the run's own inputs (--looked pass, ...).")
    parser.add_argument("plan", metavar="plan.cwl", help="the plan to run")
    planlib.add_tools_dir(parser)
    parser.add_argument("--run-dir", metavar="DIR", default=os.environ.get("PLAN_RUN_DIR"),
                        help="where this run's state and record live"
                             " (env: PLAN_RUN_DIR; default: <plan-dir>/<stem>.plan-run/)")
    planlib.add_cwltool(parser)
    parser.add_argument("--claude", metavar="PATH", default=os.environ.get("PLAN_CLAUDE"),
                        help="the agent binary plan-build steps dispatch"
                             " (env: PLAN_CLAUDE; forwarded when the plan declares"
                             " a claude input)")
    args, extra = parser.parse_known_args(argv)

    plan = args.plan
    if not os.access(plan, os.R_OK):
        raise planlib.Usage("%s: cannot read %s" % (ME, plan))
    cwltool = planlib.find_cwltool(args.cwltool, ME)
    root = planlib.repo_root(ME)

    # The copy this skill used to write into every repository. Nothing reads it
    # any more, a copy goes stale in silence, and nothing enumerates the
    # repositories holding one - so the run that finds one is where that reader
    # is told. On the three files tracked, never on a `tools/` directory: a
    # repository may keep one of its own that has nothing to do with this
    # skill, and an untracked file is not a copy git carries.
    stale = git(root, "ls-files", "--", "tools/plan-shell.cwl",
                "tools/plan-verdict.cwl", "tools/plan-build.cwl").stdout.split()
    if stale:
        raise planlib.Refusal(
            "%s: this repository tracks a copy of a tool file this skill ships:\n%s"
            "  A plan names its tools by their bare names and the runner supplies them,\n"
            "  so the copy is read by nothing and goes stale where nobody looks:\n"
            "    git rm --cached %s"
            % (ME, "".join("    %s\n" % f for f in stale), " ".join(stale)))

    # A FAIL verdict records its findings beside the plan, and the repair step
    # that reads them commits the tree it finds - so a file nothing ignores
    # lands inside that commit, and deleting it at the next verdict leaves the
    # tree dirty. The remedy is the same one the run record has.
    doc = plan_index.load(plan)
    for where in plan_index.verdict_findings(doc):
        if git(root, "check-ignore", "-q", where).returncode != 0:
            raise planlib.Refusal(
                "%s: a FAIL verdict would record its findings in %s, and nothing"
                " ignores it.\n"
                "  The repair step commits the tree it finds, so the findings would"
                " land\n  inside its commit. Add to .gitignore:\n    %s"
                % (ME, where, where))

    if validate_plan.run([plan], args.tools_dir, cwltool, ME) != 0:
        return 1

    dirty = git(root, "status", "--porcelain", "--untracked-files=no").stdout
    if dirty:
        raise planlib.Refusal(
            "%s: the worktree has uncommitted changes, and a plan's steps commit.\n%s"
            % (ME, "".join("  %s\n" % line for line in dirty.splitlines())))

    # The identity is the repository's, so the same plan run from another
    # machine produces the same author.
    values, lines = read_plan_conf(root)
    conf = os.path.join(root, "plan.conf")
    if not values["author_name"] or not values["author_email"]:
        raise planlib.Refusal(
            "%s: this repository names no author for the commits a plan makes.\n"
            "  Write both lines in %s:\n"
            "    author_name = A Name\n    author_email = an@address" % (ME, conf))

    # Unsigned is the default because a signature says a person vouched for the
    # commit, and nobody read this one. A repository that wants one says so
    # here, and the key stays its own config's to name: cwltool rewrites HOME
    # and does not preserve one - measured - so the machine's global git config
    # reaches no job.
    if values["sign"] in ("", "no"):
        gpgsign = "false"
    elif values["sign"] == "yes":
        gpgsign = "true"
    else:
        raise planlib.Refusal(
            "%s: %s line %d says 'sign = %s', and sign is yes or no.\n"
            "    sign = yes   every commit this run makes is signed, with the key\n"
            "                 this repository's own git config names\n"
            "    sign = no    none of them is, which is what leaving it out means"
            % (ME, conf, lines["sign"], values["sign"]))

    # A push is the one thing a run does that leaves the machine, so it happens
    # only where this file names the remote to push to.
    push = values["push"]
    if lines["push"]:
        if not push or re.search(r"\s", push):
            raise planlib.Refusal(
                "%s: %s line %d says 'push = %s', and push names one remote.\n"
                "    push = origin   the branch this run is on reaches that remote\n"
                "                    once the run finishes\n"
                "  The branch is the one the run is on, so the value names no branch."
                % (ME, conf, lines["push"], push))

    branch = ""
    if push:
        branch = git(root, "symbolic-ref", "--short", "-q", "HEAD").stdout.strip()
        if not branch:
            raise planlib.Refusal(
                "%s: %s names a push target and this run is on no branch.\n"
                "  A run pushes the branch it is on, and a detached HEAD is not one."
                % (ME, conf))
        if branch == "main":
            raise planlib.Refusal(
                "%s: %s names a push target and this run is on main.\n"
                "  A plan's steps commit, so a run that pushed would land this unit's\n"
                "  work on the branch everything else merges into. Cut a branch first."
                % (ME, conf))

    # The run dir is the project's to place (AGENTS.md names it); the default
    # sits beside the plan, keyed on its own stem.
    plan_abs = os.path.realpath(plan)
    if args.run_dir:
        rundir = os.path.abspath(args.run_dir)
    else:
        stem = os.path.splitext(os.path.basename(plan_abs))[0]
        rundir = os.path.join(os.path.dirname(plan_abs), stem + ".plan-run")

    # This record is written before any step runs, so an agent step's `git add
    # -A` finds it sitting in the tree and commits it beside the work - which
    # is what the ignore rule below exists to stop, wherever the dir sits.
    if rundir != root and rundir.startswith(root + os.sep):
        rel = os.path.relpath(rundir, root)
        # A repository that already committed a record is the state this
        # refusal exists to stop, and an ignore line does not untrack what git
        # already tracks, so that reader needs the other remedy named.
        if git(root, "ls-files", "--", rundir).stdout.split():
            raise planlib.Refusal(
                "%s: this repository tracks %s, one machine's record of one run.\n"
                "  Every commit a step makes carries it until it is untracked:\n"
                "    git rm -r --cached %s" % (ME, rundir, rel))
        # The probe carries a trailing separator because the directory does not
        # exist yet: git matches a dir-only ignore pattern (*.plan-run/) against
        # a path spelled as a directory, and a bare name of a directory nobody
        # made reads as a file - measured.
        if git(root, "check-ignore", "-q", os.path.join(rundir, "")).returncode != 0:
            raise planlib.Refusal(
                "%s: %s is inside the repository and nothing ignores it,\n"
                "  so a step would commit this run's own record. Add to .gitignore:\n"
                "    %s/" % (ME, rundir, rel))
    os.makedirs(rundir, exist_ok=True)

    # --verify is what makes a failure empty: plain `rev-parse HEAD` prints the
    # string HEAD on an unborn branch and fails, so the base would be recorded
    # as that string and every later run would refuse against it.
    head = git(root, "rev-parse", "--verify", "HEAD")
    if head.returncode != 0:
        raise planlib.Refusal(
            "%s: %s has no commit to start from, and a plan resumes against one.\n"
            "  Commit something first - the run records that commit as its base."
            % (ME, root))
    head = head.stdout.strip()

    # The plan is pinned the way the base commit is. A feature branch carries
    # the plan it was cut with, so an edit landing on the integration branch
    # afterwards leaves two plans for one issue; the run answers to the one it
    # started with.
    hash_object = subprocess.run(["git", "hash-object", plan],
                                 capture_output=True, text=True)
    if hash_object.returncode == 0:
        plan_id = hash_object.stdout.strip()
    else:
        with open(plan, "rb") as fh:
            plan_id = hashlib.sha1(fh.read()).hexdigest()
    pin_file = os.path.join(rundir, "plan")
    if os.path.isfile(pin_file):
        with open(pin_file, encoding="utf-8") as fh:
            if fh.read().strip() != plan_id:
                raise planlib.Refusal(
                    "%s: the plan has changed since this run started, and its"
                    " finished steps\n"
                    "  were skipped against the plan it began with. Delete %s\n"
                    "  to run the edited plan from the start." % (ME, rundir))
    else:
        with open(pin_file, "w", encoding="utf-8") as fh:
            fh.write(plan_id + "\n")

    base_file = os.path.join(rundir, "base")
    if os.path.isfile(base_file):
        with open(base_file, encoding="utf-8") as fh:
            base = fh.read().strip()
        if git(root, "merge-base", "--is-ancestor", base, head).returncode != 0:
            raise planlib.Refusal(
                "%s: the tree has moved off %s, the commit this run started from,\n"
                "  so a cached step's commit may no longer be reachable. Delete %s\n"
                "  to start the plan over, or check out a descendant of %s."
                % (ME, base, rundir, base))
    else:
        with open(base_file, "w", encoding="utf-8") as fh:
            fh.write(head + "\n")

    declared = plan_index.inputs(plan)
    job = ["--repo", root]
    if "home" in declared:
        job = ["--home", os.environ.get("HOME", "")] + job
    if "claude" in declared and args.claude:
        job = ["--claude", args.claude] + job

    # A text - a brief, a criterion - lives in a file beside the plan under its
    # input's `plan:file`, and this is where the file becomes the input's
    # value: the contents are passed as if written in the plan, and no step
    # ever sees a path. It happens here, before cwltool, because CWL
    # interpolates a valueFrom and would eat a `$(...)` inside the text; a
    # value arriving on the command line reaches the shell unchanged.
    # validate-plan above has already refused a plan whose file resolves to
    # nothing beside it.
    plan_dir = os.path.dirname(plan_abs)
    for row in plan_index.texts(plan):
        parts = row.split("\t")
        name, tfile = parts[0], parts[1]
        marked = parts[2] if len(parts) > 2 else ""
        path = os.path.join(plan_dir, tfile)
        # A findings file is written by the run itself, the moment a verdict
        # FAILs, so the runs before that FAIL find no file and the repair
        # step's brief arrives empty - the state its own done_when skips it in.
        if not os.path.isfile(path) and marked == "findings":
            job = ["--" + name, ""] + job
            continue
        with open(path, encoding="utf-8") as fh:
            job = ["--" + name, fh.read()] + job
    job += extra

    stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    log = os.path.join(rundir, "run-%s.log" % stamp)

    resolved = planlib.resolve_plan(plan_abs, args.tools_dir,
                                    os.path.join(rundir, "resolved"), ME)

    # No --cachedir: cwltool writes each job's outputs into the cache directory
    # and then removes it when the run ends, so a second run finds the status
    # file and no directory beside it, and re-runs the step anyway. A step's
    # own `done_when` is what makes a rerun skip work already done, and it
    # checks the repository rather than a hash of the command line.
    # cwltool hands a job PATH and nothing else of the environment. An agent
    # that authenticates from the machine's own login reads USER to find it,
    # and answers `loggedIn: false` without it however valid the login is -
    # measured. It is preserved rather than declared as an input because no
    # plan has a reason to name a different user than the one the run is
    # happening as.
    # Every git call a step makes reads these, the ones a plan author wrote by
    # hand included, which is what `git -c` on a tool's own commit would not
    # reach. GIT_CONFIG_* carries the `sign` decision into every step either
    # way, which is what settles it against a repository whose own config says
    # the opposite.
    env = dict(os.environ)
    env["GIT_AUTHOR_NAME"] = env["GIT_COMMITTER_NAME"] = values["author_name"]
    env["GIT_AUTHOR_EMAIL"] = env["GIT_COMMITTER_EMAIL"] = values["author_email"]
    env["GIT_CONFIG_COUNT"] = "1"
    env["GIT_CONFIG_KEY_0"] = "commit.gpgsign"
    env["GIT_CONFIG_VALUE_0"] = gpgsign

    cmd = [cwltool]
    for var in ("USER", "GIT_AUTHOR_NAME", "GIT_AUTHOR_EMAIL",
                "GIT_COMMITTER_NAME", "GIT_COMMITTER_EMAIL",
                "GIT_CONFIG_COUNT", "GIT_CONFIG_KEY_0", "GIT_CONFIG_VALUE_0"):
        cmd += ["--preserve-environment", var]
    cmd += ["--provenance", os.path.join(rundir, "prov-%s" % stamp),
            "--outdir", os.path.join(rundir, "out"),
            resolved] + job

    with open(log, "w", encoding="utf-8") as logfh:
        proc = subprocess.Popen(cmd, stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT, text=True, env=env)
        assert proc.stdout is not None
        for line in proc.stdout:
            sys.stdout.write(line)
            sys.stdout.flush()
            logfh.write(line)
        rc = proc.wait()

    with open(log, encoding="utf-8") as fh:
        log_text = fh.read()

    print()
    for line in halted_of(log_text):
        print(line)
    print("run: %s" % log)
    print("steps and the commit each left:")
    for row in steps_and_commits(log_text, head):
        print(row)

    # The push is the run's rather than a step's: this file is where plan.conf
    # is read, and a step that pushed would publish a plan's middle. It waits
    # for a clean run for the same reason - a halted run is work nobody has
    # finished. No force and no refspec: the remote refusing a diverged branch
    # is the answer, and it becomes this run's exit status because work that
    # never left the machine is not a run that succeeded.
    if push and rc == 0:
        print("pushing %s to %s" % (branch, push))
        pushed = subprocess.run(["git", "-C", root, "push", push, branch])
        if pushed.returncode != 0:
            rc = pushed.returncode
    return rc


if __name__ == "__main__":
    sys.exit(planlib.run_exit(ME, main, sys.argv[1:]))
