#!/usr/bin/env bash
set -uo pipefail
R=~/project/dsv41-1214-tf; P=~/project/LLM/profiles/20261215-tf-ds41-1214
OLD=9138fe74f19f; NEW=132e8c093f4e; PATCH=0081-dsv41-0081-image-prompt-cache.patch
LOG=~/build-0081-$(date +%Y%m%d-%H%M).log; ST=~/upgrade-0081.status
FILES="active-profile.sh compose-up.sh compose/compose.head.yml compose/compose.head.derisked.yml compose/compose.worker.yml compose/compose.worker.derisked.yml"
PX=http://192.168.88.75:10808; NOPX=ports.ubuntu.com,archive.ubuntu.com,security.ubuntu.com,127.0.0.1,localhost,192.168.88.0/24,192.168.192.0/24,10.0.0.0/8
log(){ echo "$(date '+%F %T') $*" | tee -a $LOG; }
st(){ echo "$* $(date '+%F %T') log=$LOG" > $ST; }
# 1. stop the rollback in progress (bracket trick avoids self-match)
pkill -f "[u]pgrade-0081.sh"; pkill -f "[a]ctive-profile.sh"; pkill -f "[s]cripts/prepare.sh"; sleep 3
bash $P/compose-down.sh >> $LOG 2>&1 || true
# 2. patch + tags back in
cp /tmp/$PATCH $R/zig/patches-upstream/$PATCH
for f in $FILES; do cp -p $P/$f.bak-pre-0081 $P/$f; sed -i "s/$OLD/$NEW/g" $P/$f; done
python3 ~/fix-ap.py $P/active-profile.sh; bash -n $P/active-profile.sh || { log "syntax"; exit 1; }
cd $R; source scripts/config.sh >/dev/null 2>&1
h=$(image_hash); [[ "$h" == "$NEW" ]] || { log "hash $h != $NEW"; st "failed-hash"; exit 1; }
# 3. build exactly as prepare.sh does, plus proxy build args
st "building-proxy"; log "docker build $IMAGE via proxy"
ctx=$(mktemp -d "$STATE_DIR/build.XXXXXX"); cp zig/Dockerfile $ctx/Dockerfile; mkdir -p $ctx/patches-upstream; cp -r zig/patches-upstream/. $ctx/patches-upstream/
t0=$SECONDS
docker build -t "$IMAGE" -f $ctx/Dockerfile \
  --build-arg BASE_IMAGE="$BASE_IMAGE" --build-arg TF_REPO="$TF_REPO" --build-arg TF_REF="$TF_REF" \
  --build-arg ZIG_VERSION="$ZIG_VERSION" --build-arg ZIG_SHA256="$ZIG_SHA256" --build-arg ZIG_MIRRORS="$ZIG_MIRRORS" \
  --build-arg IMAGE_HASH="$h" \
  --build-arg http_proxy=$PX --build-arg https_proxy=$PX --build-arg HTTP_PROXY=$PX --build-arg HTTPS_PROXY=$PX \
  --build-arg no_proxy=$NOPX --build-arg NO_PROXY=$NOPX \
  $ctx >> $LOG 2>&1; rc=$?
rm -rf -- $ctx
log "docker build rc=$rc after $((SECONDS-t0))s"
(( rc == 0 )) || { st "build-failed rc=$rc"; exit 1; }
[[ "$(docker image inspect -f '{{index .Config.Labels "tf.hash"}}' "$IMAGE")" == "$NEW" ]] || { st "label-mismatch"; exit 1; }
# 4. prepare (skips build; ships image to worker) + compose-up
st "activating"
env https_proxy=$PX http_proxy=$PX no_proxy=$NOPX VARIANT=derisked bash $P/active-profile.sh >> $LOG 2>&1; rc=$?
log "active-profile rc=$rc"; st "done rc=$rc"
