#!/usr/bin/env bash
# Deploy an image to staging. Usage: deploy-staging.sh <image:tag>
# Target (first match wins):
#   STAGING_SSH_HOST set   -> ssh to that VM and docker pull/run there
#   RENDER_DEPLOY_HOOK set -> trigger a Render deploy of exactly this image (imgURL)
#   neither                -> run the container on this machine
# Optional: STAGING_CONTAINER, STAGING_PORT, REGISTRY_USER + REGISTRY_TOKEN (SSH target)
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
  target="${STAGING_SSH_USER:-deploy}@${STAGING_SSH_HOST}"
  if [[ -n "${REGISTRY_TOKEN:-}" ]]; then
    trap 'ssh "$target" "docker logout ghcr.io" >/dev/null 2>&1 || true' EXIT
    printf '%s' "$REGISTRY_TOKEN" | ssh "$target" "docker login ghcr.io -u '${REGISTRY_USER}' --password-stdin"
  fi
  ssh "$target" "$remote_script"
elif [[ -n "${RENDER_DEPLOY_HOOK:-}" ]]; then
  echo "Deploying $IMAGE to Render via deploy hook"
  encoded=$(jq -rn --arg v "$IMAGE" '$v|@uri')
  sep='?'; [[ "$RENDER_DEPLOY_HOOK" == *\?* ]] && sep='&'
  response=$(curl -fsS -X POST "${RENDER_DEPLOY_HOOK}${sep}imgURL=${encoded}")
  echo "Render accepted deploy: $response"
else
  echo "Deploying $IMAGE as local container '$CONTAINER' on port $PORT"
  bash -c "$remote_script"
fi
