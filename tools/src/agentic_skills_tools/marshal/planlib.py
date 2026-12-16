"""What the plan commands share: finding cwltool, refusing with the right exit
code, and resolving a plan's `run:` values into absolute paths.

Exit codes, everywhere: 0 ok, 1 refusal, 2 usage.

Every switch exists in two forms, the command line and the environment. The
command line wins over the environment, and the environment wins over the
built-in default.
"""
import os
import shutil
import subprocess
import sys
from pathlib import Path

# ruamel.yaml comes with the [marshal] extra. This is the one place that says
# what a missing one means, so no command carries a second wording of it.
try:
    from ruamel.yaml import YAML
except ImportError:
    sys.exit("marshal: ruamel.yaml is missing - pip install 'agentic-skills-tools[marshal]'")

HERE = Path(__file__).resolve().parent

# The three tool files ship inside the package. A plan names them bare, and
# nothing else holds a copy of them.
DEFAULT_TOOLS_DIR = HERE / "tools"
TOOLS = ("plan-shell.cwl", "plan-verdict.cwl", "plan-build.cwl")

# Round-trip mode, so the comments and quoting of an authored plan survive
# the rewrite of its `run:` values and the resolved copy still reads like
# the plan it was resolved from.
_yaml = YAML()
_yaml.preserve_quotes = True
_yaml.width = 4096
_yaml.indent(mapping=2, sequence=4, offset=2)

# Safe mode, for every read that never writes a plan back.
safe_yaml = YAML(typ="safe")


class Refusal(Exception):
    """The command refuses to do what it was asked; the message is the output."""


class Usage(Exception):
    """The command itself is wrong; exit 2."""


def pin():
    """The cwltool version the package pins, in one place."""
    return (HERE / "scripts" / "cwltool.pin").read_text(encoding="utf-8").strip()


def find_cwltool(explicit, me):
    """The reference runner, the way the environment provides it.

    The command line names one, or the environment does (CWLTOOL), or one is
    on PATH as cwltool or cwl-runner. Nothing is installed here: the install
    belongs to the project, which holds `agentic-skills-tools[marshal]`.
    """
    if explicit:
        if not (os.path.isfile(explicit) and os.access(explicit, os.X_OK)):
            raise Usage("%s: --cwltool names %s, and that is no executable file" % (me, explicit))
        found = explicit
    else:
        found = shutil.which("cwltool") or shutil.which("cwl-runner")
    if not found:
        raise Usage(
            "%s: no cwltool, and these commands run nothing without it.\n"
            "\n"
            "  The install is the project's: put agentic-skills-tools[marshal] into\n"
            "  the environment that runs them - a pin in the repository's own\n"
            "  requirements.txt, or a global install:\n"
            "\n"
            "    pip install 'agentic-skills-tools[marshal]'\n"
            "\n"
            "  Or name a cwltool already installed:\n"
            "\n"
            "    --cwltool <path>        (env: CWLTOOL)" % me)
    out = subprocess.run([found, "--version"], capture_output=True, text=True)
    words = (out.stdout + out.stderr).split()
    version = words[-1] if words else ""
    if version != pin():
        print("%s: %s is %s, and the pin is %s - results may differ"
              % (me, found, version, pin()), file=sys.stderr)
    return found


def repo_root(me):
    """Every path a command prints is relative to the repository root, so the
    root is fixed once here rather than each caller guessing at it."""
    proc = subprocess.run(["git", "rev-parse", "--show-toplevel"],
                          capture_output=True, text=True)
    if proc.returncode != 0:
        raise Usage("%s: not inside a git repository" % me)
    return os.path.realpath(proc.stdout.strip())


def resolve_plan(plan, tools_dir, dest_dir, me):
    """Rewrites every bare `run:` in the plan into an absolute path, writing
    the resolved copy (and one per sub-plan it names) into dest_dir, and
    returns the resolved plan's path - the one to hand cwltool.

    The three tool names resolve from tools_dir, which is the package's own
    tools/ directory unless a project names another. Anything else a `run:`
    names is a sub-plan, and a sub-plan is a file beside the plan that names
    it. An absolute `run:` passes through as written. No symlink is staged and
    no tool is copied anywhere: a tool has one source.
    """
    tools_dir = str(tools_dir or DEFAULT_TOOLS_DIR)
    os.makedirs(dest_dir, exist_ok=True)
    written = {}

    def resolve(path):
        key = os.path.realpath(path)
        if key in written:
            return written[key]
        with open(path, encoding="utf-8") as fh:
            doc = _yaml.load(fh)
        steps = doc.get("steps") if isinstance(doc, dict) else None
        if isinstance(steps, dict):
            for step in steps.values():
                if not isinstance(step, dict):
                    continue
                run = step.get("run")
                if not isinstance(run, str) or not run:
                    continue
                if os.path.isabs(run):
                    continue
                if "/" not in run and run in TOOLS:
                    tool = os.path.join(tools_dir, run)
                    if not os.path.isfile(tool):
                        raise Refusal(
                            "%s: --tools-dir %s holds no %s, which this plan names.\n"
                            "  Point --tools-dir (env: PLAN_TOOLS_DIR) at a directory holding\n"
                            "  %s, or leave it out for the package's own tools."
                            % (me, tools_dir, run, " ".join(TOOLS)))
                    step["run"] = os.path.realpath(tool)
                else:
                    beside = os.path.dirname(os.path.realpath(path))
                    target = os.path.normpath(os.path.join(beside, run))
                    if not os.path.isfile(target):
                        raise Refusal(
                            "%s: %s names %s, which is not a file beside it"
                            % (me, os.path.basename(path), run))
                    step["run"] = resolve(target)
        out = os.path.join(dest_dir, os.path.basename(path))
        with open(out, "w", encoding="utf-8") as fh:
            _yaml.dump(doc, fh)
        written[key] = os.path.realpath(out)
        return written[key]

    return resolve(plan)


# Every switch exists in both forms: the command line and the environment, the
# command line winning. These helpers keep the two forms of each switch from
# drifting apart between commands.

def add_tools_dir(parser):
    parser.add_argument("--tools-dir", metavar="DIR",
                        default=os.environ.get("PLAN_TOOLS_DIR") or None,
                        help="directory holding %s (env: PLAN_TOOLS_DIR;"
                             " default: the package's own tools/)" % ", ".join(TOOLS))


def add_cwltool(parser):
    parser.add_argument("--cwltool", metavar="PATH",
                        default=os.environ.get("CWLTOOL") or None,
                        help="the cwltool executable (env: CWLTOOL;"
                             " default: cwltool or cwl-runner on PATH)")


def run_exit(me, main, argv=None):
    """The main-block every plan command shares: refusals exit 1, usage 2."""
    try:
        return main(argv)
    except Refusal as refusal:
        print(refusal, file=sys.stderr)
        return 1
    except Usage as usage:
        print(usage, file=sys.stderr)
        return 2
