#!/usr/bin/env bash
# Stop the 1104 native-engine stack (container glm53-spark, both ranks) + the engine memguard watcher.
set -uo pipefail
bash "$HOME/project/glm53-native-1104/stop.sh" >/dev/null 2>&1 || true
pkill -f "memguar[d]" 2>/dev/null || true
docker rm -f glm53-spark >/dev/null 2>&1 || true
ssh -o BatchMode=yes -o ConnectTimeout=8 admin@192.168.192.198 "docker rm -f glm53-spark" >/dev/null 2>&1 || true
exit 0
