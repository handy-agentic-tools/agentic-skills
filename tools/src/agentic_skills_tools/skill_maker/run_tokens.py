"""Print what a review run actually cost, per agent and in total.

The figures come from the agent transcripts a finished run left on disk, which
is the only place an honest per-agent cost exists: `agent()` returns no usage,
and `budget.spent()` counts output tokens alone. A workflow script has no
filesystem access, so this runs after the workflow, not inside it.

Layout it reads, as the files actually are:

    <session-uuid>/subagents/agent-<id>.jsonl        the agent's transcript
    <session-uuid>/subagents/agent-<id>.meta.json    its type and description

Usage lives under `message.usage` on every `assistant` row, under the names
`input_tokens`, `cache_creation_input_tokens`, `cache_read_input_tokens` and
`output_tokens`. One API request writes several such rows, one per content
block, all carrying the same input and cache figures and a growing output
figure, so summing the rows multiplies the input side by the block count. The
last row of a request carries the largest value of every field, so this counts
one row per `requestId` and takes the last.

The author checked that claim by hand against 581 requests. That count is an
unsourced working assumption. No shipped artifact reproduces it. The code does
not depend on the count.
"""

import json
import sys
from pathlib import Path

USAGE = """Print the per-agent and total token figures of a finished run.

    skill-maker run-tokens <transcript-dir>

<transcript-dir> is a session directory under ~/.claude/projects/<project>/ or
its `subagents/` child; either is accepted. The figures are read from the
transcripts, so they are the real cost, not the output-only progress figure a
running workflow reports."""

FIELDS = (
    ("input", "input_tokens"),
    ("cache_creation", "cache_creation_input_tokens"),
    ("cache_read", "cache_read_input_tokens"),
    ("output", "output_tokens"),
)


def zero():
    return {name: 0 for name, _ in FIELDS}


def read_agent(path):
    """Sum one transcript, counting each `requestId` once from its last row."""
    last = {}
    order = []
    for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        line = line.strip()
        if not line:
            continue
        try:
            row = json.loads(line)
        except ValueError:
            continue
        if row.get("type") != "assistant":
            continue
        usage = (row.get("message") or {}).get("usage")
        if not isinstance(usage, dict):
            continue
        key = row.get("requestId") or row.get("uuid") or len(order)
        if key not in last:
            order.append(key)
        last[key] = usage
    totals = zero()
    for key in order:
        usage = last[key]
        for name, field in FIELDS:
            totals[name] += int(usage.get(field) or 0)
    totals["requests"] = len(order)
    totals["total"] = sum(totals[name] for name, _ in FIELDS)
    return totals


def agent_dir(directory):
    inner = directory / "subagents"
    return inner if inner.is_dir() else directory


def read_run(directory):
    directory = agent_dir(Path(directory))
    agents = []
    for path in sorted(directory.glob("agent-*.jsonl")):
        row = read_agent(path)
        row["id"] = path.stem[len("agent-"):]
        meta_path = path.with_suffix(".meta.json")
        meta = {}
        if meta_path.is_file():
            try:
                meta = json.loads(meta_path.read_text(encoding="utf-8"))
            except ValueError:
                meta = {}
        row["agent_type"] = meta.get("agentType", "")
        row["description"] = meta.get("description", "")
        agents.append(row)
    total = zero()
    total["requests"] = 0
    for row in agents:
        for key in list(total):
            total[key] += row[key]
    total["total"] = sum(total[name] for name, _ in FIELDS)
    return {"directory": str(directory), "agents": agents, "total": total}


def label(row):
    name = row["agent_type"] or row["id"]
    return f"{name} {row['description']}".strip()[:38]


def render(run):
    head = f"{'agent':38} {'input':>8} {'cache cr':>10} {'cache rd':>10} {'output':>8} {'total':>10}"
    lines = [run["directory"], "", head, "-" * len(head)]
    for row in sorted(run["agents"], key=lambda r: -r["total"]):
        lines.append(f"{label(row):38} {row['input']:>8} {row['cache_creation']:>10} "
                     f"{row['cache_read']:>10} {row['output']:>8} {row['total']:>10}")
    total = run["total"]
    lines.append("-" * len(head))
    lines.append(f"{'TOTAL':38} {total['input']:>8} {total['cache_creation']:>10} "
                 f"{total['cache_read']:>10} {total['output']:>8} {total['total']:>10}")
    lines.append("")
    lines.append(f"{len(run['agents'])} agent(s), {total['requests']} API request(s). "
                 "These are the real figures; a running workflow's `outputTokens` "
                 "is the output column alone.")
    return "\n".join(lines)


def main(argv):
    args = [a for a in argv if a not in ("--help", "-h")]
    if len(argv) != len(args) or not args:
        print(USAGE)
        return 0
    if len(args) > 1:
        print(f"run-tokens takes one transcript directory, got {len(args)}.", file=sys.stderr)
        return 2
    directory = Path(args[0])
    if not directory.is_dir():
        print(f"{directory} is not a directory.", file=sys.stderr)
        return 2
    run = read_run(directory)
    if not run["agents"]:
        print(f"{directory} holds no agent-*.jsonl transcripts.", file=sys.stderr)
        return 1
    print(render(run))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
