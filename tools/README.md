# agentic-skills-tools

The commands the agentic skills run, one command group per plugin, in one Python package.

## Install

```sh
git clone https://github.com/handy-agentic-tools/agentic-skills.git
cd agentic-skills
pip install "./tools[all]"
```

`all` pulls in every extra: `marshal` (cwltool, ruamel.yaml) and `guild` (playwright).
Pick one with `./tools[marshal]` or `./tools[guild]`; the other groups need only the
standard library. Playwright browsers are downloaded separately (`playwright install chromium`).

## Groups

| Command | What it holds |
|---|---|
| `marshal` | plan building, checking, graphs and runs over CWL |
| `skill-maker` | skill audit, critic evidence, graph generation |
| `docs-keeper` | anchor and paragraph checks for docs |
| `guild` | PR helper scripts, browser audit, find-build |
| `design-maker` | design-token lint |
| `wiki-keeper` | page extraction into the wiki |
| `memory-archiver` | memory archiving |
| `cli-watcher` | Claude Code changelog entries newer than a version |

Every group answers `<group> --help`, and `<group> doctor` lists the external tools it
needs (git, node, gh, jq, defuddle ...) with an install hint for each missing one.

## Tests

```sh
bash tools/tests/run-all.sh [SKILL_MAKER_DIR]
```

It installs the package with `[all]` into a fresh venv and runs every group's
`test-*.sh` and `test_*.py` against the installed commands, then prints a
pass/fail/skip summary and exits non-zero on any failure.

- `SKILL_MAKER_DIR` (argument or env var): the skill-maker skill directory, read by the
  skill-maker content tests. This repository does not hold the skills yet, and they
  cannot be installed from it before release 0.18.0. Without the directory, those tests
  report as skipped.
- `NO_INSTALL=1` uses the commands already on PATH; `VENV=<dir>` keeps the venv;
  `EXTRAS=<list>` changes the installed extras; `STRICT=1` fails on skips.

## Release gate

```sh
bash publication/release-ready.sh [SKILL_MAKER_DIR]
```

Run it before a release. It needs `SKILL_MAKER_DIR`, because `STRICT=1` fails on skips.
Only the maintainers run it. It installs `./tools[all]` into a fresh venv, runs
`<group> --help` and `<group> doctor` for all eight groups, then `run-all.sh` with
`STRICT=1`, and exits non-zero on any failure.

## Worked example

`marshal example` lists the packaged examples; `marshal example small-project` runs
one with the `MARSHAL_*` variables already set, so no `eval "$(marshal paths)"`.
