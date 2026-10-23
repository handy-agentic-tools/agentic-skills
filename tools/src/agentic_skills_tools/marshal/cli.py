"""The `marshal` command: plan checking, ranking and running."""
import runpy
import sys
from pathlib import Path

from agentic_skills_tools.common import doctor
from agentic_skills_tools.common.shell import COMMON_DIR, run_script

HERE = Path(__file__).resolve().parent
SCRIPTS = HERE / "scripts"
EXAMPLES = HERE / "examples"

SHELL = {
    "validate-plan": "validate a plan with the standard and this skill's rules",
    "run-plan": "run a plan with cwltool",
    "plan-graph": "draw a plan as svg",
    "install-runner": "install the pinned cwltool into a virtualenv of its own",
    "validate-examples": "validate the plans that ship with the package",
    "rank-plans": "rank plans by importance over scope (issue JSON on stdin)",
    "check-collisions": "find paths claimed by two in-flight plans",
    "scan-plans": "print an issue-shaped index of plans on disk",
}
PYTHON = {
    "check-plan": ("check_plan", "check a plan against the rules"),
    "plan-index": ("plan_index", "print one index row per plan"),
    "plan-mermaid": ("plan_mermaid", "write a mermaid index beside the plans"),
}


def env():
    return {"MARSHAL_SCRIPTS": str(SCRIPTS), "MARSHAL_PY": sys.executable,
            "MARSHAL_LIB_DIR": str(COMMON_DIR)}


def pin():
    return (SCRIPTS / "cwltool.pin").read_text().strip()


def tools():
    p = pin()
    return [
        doctor.Tool("cwltool", p, f"pip install 'agentic-skills-tools[marshal]'  (or: marshal install-runner)", package="cwltool"),
        doctor.Tool("ruamel.yaml", "any", "pip install 'agentic-skills-tools[marshal]'", package="ruamel.yaml"),
        doctor.Tool("Graphviz dot", "any", "https://graphviz.org/download/  (apt install graphviz, brew install graphviz)", binary="dot", version_arg="-V"),
        doctor.Tool("git", "any", "https://git-scm.com/downloads", binary="git"),
        doctor.Tool("node", "any", "https://nodejs.org/en/download", binary="node"),
        doctor.Tool("jq", "any", "https://jqlang.org/download/  (apt install jq, brew install jq)", binary="jq"),
    ]


def examples():
    return sorted(d.name for d in EXAMPLES.iterdir() if (d / "run.sh").is_file())


def example(rest):
    names = examples()
    if not rest:
        print("examples (run one with: marshal example NAME):")
        for n in names:
            print(f"  {n}")
        return 0
    if rest[0] not in names:
        print(f"marshal: no example {rest[0]!r}; have: {', '.join(names)}", file=sys.stderr)
        return 2
    return run_script(EXAMPLES / rest[0] / "run.sh", rest[1:], env())


def usage():
    lines = ["usage: marshal <command> [args]", "", "commands:"]
    for n, d in SHELL.items():
        lines.append(f"  {n:18}{d}")
    for n, (_, d) in PYTHON.items():
        lines.append(f"  {n:18}{d}")
    lines += [f"  {'example':18}run a packaged worked example (no NAME: list them)",
              f"  {'doctor':18}list missing external tools and how to install them",
              f"  {'paths':18}print MARSHAL_* variables for tests (--env)"]
    return "\n".join(lines)


def main(argv=None):
    argv = list(sys.argv[1:] if argv is None else argv)
    if not argv or argv[0] in ("-h", "--help", "help"):
        print(usage())
        return 0
    cmd, rest = argv[0], argv[1:]
    if cmd == "doctor":
        return doctor.run_doctor("marshal", tools())
    if cmd == "example":
        return example(rest)
    if cmd == "paths":
        for k, v in env().items():
            print(f"export {k}='{v}'")
        return 0
    if cmd in SHELL:
        return run_script(SCRIPTS / f"{cmd}.sh", rest, env())
    if cmd in PYTHON:
        mod = PYTHON[cmd][0]
        sys.argv = [cmd] + rest
        try:
            runpy.run_module(f"agentic_skills_tools.marshal.{mod}", run_name="__main__")
        except SystemExit as e:
            return e.code if isinstance(e.code, int) or e.code is None else (print(e.code, file=sys.stderr) or 1)
        return 0
    print(f"marshal: unknown command {cmd}\n{usage()}", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main())
