#!/usr/bin/env bash
# Regenerate compose/tf-engine.env from upstream start.sh's DRY_RUN output (no container is touched).
# Run after editing ~/project/dsv41-1214-tf/scripts/local.sh or moving the recipe to a newer commit; then check the
# image tag / mounts in compose/*.yml against /tmp/ds41-1214-dryrun.txt.
set -euo pipefail
P="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
( cd "$HOME/project/dsv41-1214-tf" && DRY_RUN=1 PREPARE=0 bash ./start.sh 2>&1 | sed "s/\x1b\[[0-9;]*m//g" ) > /tmp/ds41-1214-dryrun.txt
python3 - /tmp/ds41-1214-dryrun.txt "$P/compose/tf-engine.env" <<'PY'
import shlex, sys
txt = open(sys.argv[1]).read().splitlines()
r0 = next(l for i, l in enumerate(txt) if i and txt[i-1].startswith("[dry-run] rank 0 here"))
r1 = next(l for i, l in enumerate(txt) if i and txt[i-1].startswith("[dry-run] rank 1 on"))
envs = lambda line: (lambda t: [t[i+1] for i, x in enumerate(t) if x == "-e"])(shlex.split(line.replace("$HOME", "HOME_")))
c0 = [e for e in envs(r0) if not e.startswith("TF_TP_RANK=")]; c1 = [e for e in envs(r1) if not e.startswith("TF_TP_RANK=")]
assert c0 == c1, set(c0) ^ set(c1)
with open(sys.argv[2], "w") as f:
    f.write("# Engine env shared by both ranks -- generated from `DRY_RUN=1 PREPARE=0 ./start.sh`\n")
    f.write("# (MiaAI-Lab/DeepSeek-V4.1-Flash-1214-2x-DGX-Sparks + ~/project/dsv41-1214-tf/scripts/local.sh).\n")
    f.write("# Rank-specific TF_TP_RANK is set in each compose file. Regenerate: bash ../gen-engine-env.sh\n")
    f.writelines(e + "\n" for e in c0)
print(len(c0), "vars written")
PY
grep -oE "tensorfold-dsv41:[a-z0-9.-]+" /tmp/ds41-1214-dryrun.txt | sort -u | sed 's/^/image in dry run: /'
grep -ohE "tensorfold-dsv41:[a-z0-9.-]+" "$P"/compose/*.yml "$P"/*.sh | sort -u | sed 's/^/image in profile: /'
