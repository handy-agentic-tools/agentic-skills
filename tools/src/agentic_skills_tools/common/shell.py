"""Run a packaged shell script."""
import os
import subprocess
import sys
from pathlib import Path

COMMON_DIR = Path(__file__).resolve().parent


def run_script(script, args=(), env=None):
    """Run the packaged shell script `script` with bash and return its exit code.

    The script sees MARSHAL_LIB_DIR (the common/ directory, holding plan-lib.sh
    and assert-lib.sh), MARSHAL_PY (this interpreter) and everything in `env`.
    """
    full = dict(os.environ)
    full["MARSHAL_LIB_DIR"] = str(COMMON_DIR)
    full["MARSHAL_PY"] = sys.executable
    full.update(env or {})
    return subprocess.call(["bash", str(script), *args], env=full)
