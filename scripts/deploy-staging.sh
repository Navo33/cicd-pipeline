#!/usr/bin/env bash
# Deploy an image to staging. Usage: deploy-staging.sh <image:tag>
# Target (first match wins):
#   RENDER_DEPLOY_HOOK set -> trigger a Render deploy of exactly this image (imgURL)
#   STAGING_SSH_HOST set   -> ssh to that VM and docker pull/run there
#   neither                -> run the container on this machine (GitHub runner)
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

if [[ -n "${RENDER_DEPLOY_HOOK:-}" ]]; then
  echo "Deploying $IMAGE to Render via deploy hook"
  encoded=$(jq -rn --arg v "$IMAGE" '$v|@uri')
  sep='?'; [[ "$RENDER_DEPLOY_HOOK" == *\?* ]] && sep='&'
  response=$(curl -fsS -X POST "${RENDER_DEPLOY_HOOK}${sep}imgURL=${encoded}")
  echo "Render accepted deploy: $response"
elif [[ -n "${STAGING_SSH_HOST:-}" ]]; then
  echo "Deploying $IMAGE to $STAGING_SSH_HOST via SSH"
  ssh -o StrictHostKeyChecking=accept-new "${STAGING_SSH_USER:-deploy}@${STAGING_SSH_HOST}" "$remote_script"
else
  echo "Deploying $IMAGE as local container '$CONTAINER' on port $PORT"
  bash -c "$remote_script"
fi
