#!/usr/bin/env bash
# Point a repository's "staging" environment at an SSH server.
# Usage: setup-staging-repo.sh <owner/repo> <host> <private-key-file> <known-hosts-file> [port]
set -euo pipefail

REPO="${1:?owner/repo}"
HOST="${2:?server host}"
KEY_FILE="${3:?private key file}"
KNOWN_HOSTS="${4:?known_hosts file}"
PORT="${5:-3000}"
NAME="${REPO##*/}"

gh api -X PUT "repos/$REPO/environments/staging" --silent
gh secret set STAGING_SSH_KEY --env staging --repo "$REPO" < "$KEY_FILE"
gh variable set STAGING_SSH_KNOWN_HOSTS --env staging --repo "$REPO" < "$KNOWN_HOSTS"
gh variable set STAGING_SSH_HOST --env staging --repo "$REPO" --body "$HOST"
gh variable set STAGING_PORT --env staging --repo "$REPO" --body "$PORT"
gh variable set STAGING_CONTAINER --env staging --repo "$REPO" --body "${NAME,,}-staging"
gh variable set STAGING_URL --env staging --repo "$REPO" --body "http://$HOST:$PORT"
echo "Staging for $REPO -> http://$HOST:$PORT"
