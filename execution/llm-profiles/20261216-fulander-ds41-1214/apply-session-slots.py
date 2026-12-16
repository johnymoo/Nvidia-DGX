#!/usr/bin/env python3
"""Enable TF_DSV41_SESSION_SLOTS=1 in MiaAI-Lab DeepSeek-V4.1-Flash-1214 recipe.

Upstream recipe (f0e2a37) sets TF_DSV41_SESSIONS=1 but never forwards
TF_DSV41_SESSION_SLOTS, so the engine disables prompt-state sessions whenever
--parallel > 1 ("sessions: off with 4 live slots"). This idempotent patch:
  1. forwards SESSION_SLOTS in scripts/config.sh::dsv41_engine_env();
  2. sets SESSION_SLOTS=1 in scripts/local.sh (keeping PARALLEL=4).
"""
from pathlib import Path
import sys

kit = Path(sys.argv[1]) if len(sys.argv) > 1 else Path.home() / "project/dsv41-1214-tf"

cfg = kit / "scripts/config.sh"
s = cfg.read_text()
anchor = '  [[ -z "${SERVE_DIP_GIB:-${TF_DSV41_SERVE_DIP_GIB:-}}" ]] || _out+=("TF_DSV41_SERVE_DIP_GIB=${SERVE_DIP_GIB:-$TF_DSV41_SERVE_DIP_GIB}")'
line = '  [[ -z "${SESSION_SLOTS:-}" ]] || _out+=("TF_DSV41_SESSION_SLOTS=$SESSION_SLOTS")'
if line in s:
    print("config.sh: SESSION_SLOTS forward already present")
else:
    assert s.count(anchor) == 1, "config.sh SERVE_DIP_GIB anchor not unique"
    cfg.write_text(s.replace(anchor, line + "\n" + anchor))
    print("config.sh: added SESSION_SLOTS forward")

loc = kit / "scripts/local.sh"
ls = loc.read_text()
if "SESSION_SLOTS=" in ls:
    print("local.sh: SESSION_SLOTS already set")
else:
    old = "PARALLEL=4\n"
    new = (
        "PARALLEL=4\n"
        "# Enable session/prompt-state store across all PARALLEL=4 slots (upstream disables sessions when slots > 1).\n"
        "SESSION_SLOTS=1\n"
    )
    assert ls.count(old) == 1, "local.sh PARALLEL=4 anchor not unique"
    loc.write_text(ls.replace(old, new))
    print("local.sh: set SESSION_SLOTS=1")
