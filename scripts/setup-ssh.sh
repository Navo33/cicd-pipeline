#!/usr/bin/env bash
# Install the deploy key and pinned host key on a CI runner.
set -euo pipefail

: "${STAGING_SSH_HOST:?}" "${STAGING_SSH_KEY:?STAGING_SSH_KEY secret is not set}"
: "${STAGING_SSH_KNOWN_HOSTS:?STAGING_SSH_KNOWN_HOSTS variable is not set}"

install -m 700 -d ~/.ssh
(umask 077; printf '%s\n' "$STAGING_SSH_KEY" > ~/.ssh/staging_key)
printf '%s\n' "$STAGING_SSH_KNOWN_HOSTS" > ~/.ssh/known_hosts
cat >> ~/.ssh/config <<CONFIG
Host $STAGING_SSH_HOST
  IdentityFile ~/.ssh/staging_key
  IdentitiesOnly yes
  StrictHostKeyChecking yes
  ConnectTimeout 15
CONFIG
