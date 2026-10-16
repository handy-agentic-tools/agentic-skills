# common

Code every command group shares. Keep this API small.

- `plan-lib.sh`, `assert-lib.sh` - the one copy of the shell libraries. Scripts
  source them as `. "$MARSHAL_LIB_DIR/plan-lib.sh"`. `plan-lib.sh` also needs
  `MARSHAL_SCRIPTS` (the group's scripts directory, holding `cwltool.pin`).
- `shell.run_script(script, args=(), env=None) -> int` - runs a packaged shell
  script with bash. Exports `MARSHAL_LIB_DIR`, `MARSHAL_PY` (the running
  interpreter) and the extra `env` mapping.
- `doctor.Tool(name, expected, install, binary="", package="")` and
  `doctor.run_doctor(group, tools) -> int` - prints missing tools with the
  expected version and the install command; returns 1 if any is missing.
