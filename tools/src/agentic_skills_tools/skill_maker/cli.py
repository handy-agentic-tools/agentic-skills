"""skill-maker: the commands the skill-maker skill runs."""
import argparse
import importlib
import sys

from agentic_skills_tools.common.doctor import Tool, run_doctor

# subcommand -> (module, help)
COMMANDS = {
    "audit": ("audit_skill", "mechanical findings on a skill directory"),
    "critic-evidence": ("critic_evidence", "the extracts and rules the review critics read"),
    "generate-graph": ("generate_graph", "the README review graph, from the workflows"),
    "package": ("package_skill", "audit, then zip a skill into a .skill file"),
    "run-tokens": ("run_tokens", "per-agent token figures of a finished run"),
}

TOOLS = [
    Tool("git", "any", "https://git-scm.com/downloads", binary="git"),
    Tool("node", "any", "https://nodejs.org/en/download", binary="node"),
]


def _run(command, args):
    module = COMMANDS[command][0]
    mod = importlib.import_module(f"agentic_skills_tools.skill_maker.{module}")
    prog = f"skill-maker {command}"
    if module in ("audit_skill", "generate_graph"):
        return mod.main([prog] + args)
    if module == "package_skill":
        try:
            mod.main([prog] + args)
        except SystemExit as exc:
            return exc.code if isinstance(exc.code, int) else 1
        return 0
    if module == "critic_evidence":
        sys.argv[0] = prog
    return mod.main(args)


def main(argv=None):
    argv = sys.argv[1:] if argv is None else list(argv)
    if argv and argv[0] in COMMANDS:
        return _run(argv[0], argv[1:])
    ap = argparse.ArgumentParser(prog="skill-maker", description=__doc__)
    sub = ap.add_subparsers(dest="command", metavar="COMMAND")
    for name, (_, help_) in COMMANDS.items():
        sub.add_parser(name, help=help_ + " (pass --help after it for its usage)")
    sub.add_parser("doctor", help="list the external tools this group needs and whether they are present")
    a = ap.parse_args(argv)
    if a.command == "doctor":
        return run_doctor("skill-maker", TOOLS)
    ap.print_help()
    return 2


if __name__ == "__main__":
    sys.exit(main())
