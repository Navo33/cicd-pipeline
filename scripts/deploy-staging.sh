#!/usr/bin/env bash
# Deploy an image to staging. Usage: deploy-staging.sh <image:tag>
# Target is chosen by STAGING_SSH_HOST:
#   unset -> run the container on this machine (GitHub runner)
#   set   -> ssh to that VM and docker pull/run there
set -euo pipefail

IMAGE="${1:?usage: deploy-staging.sh <image:tag>}"
CONTAINER="${STAGING_CONTAINER:-staging-app}"
PORT="${STAGING_PORT:-3000}"

remote_script="
set -e
docker pull '$IMAGE'
docker rm -f '$CONTAINER' >/dev/null 2>&1 || true
docker run -d --name '$CONTAINER' --restart unless-stopped -p $PORT:3000 '$IMAGE'
"

if [[ -n "${STAGING_SSH_HOST:-}" ]]; then
  echo "Deploying $IMAGE to $STAGING_SSH_HOST via SSH"
  ssh -o StrictHostKeyChecking=accept-new "${STAGING_SSH_USER:-deploy}@${STAGING_SSH_HOST}" "$remote_script"
else
  echo "Deploying $IMAGE as local container '$CONTAINER' on port $PORT"
  bash -c "$remote_script"
fi
