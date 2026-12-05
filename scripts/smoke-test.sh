#!/usr/bin/env bash
# Poll <url>/health until it reports the expected version.
# Usage: smoke-test.sh <base-url> <expected-version> [timeout-seconds]
set -euo pipefail

URL="${1:?usage: smoke-test.sh <base-url> <expected-version> [timeout]}"
EXPECTED="${2:?expected version required}"
TIMEOUT="${3:-300}"
deadline=$(( $(date +%s) + TIMEOUT ))

echo "Waiting up to ${TIMEOUT}s for ${URL}/health to report version ${EXPECTED}"
while (( $(date +%s) < deadline )); do
  body=$(curl -fsS --max-time 5 "${URL%/}/health" 2>/dev/null || true)
  compact=${body//[[:space:]]/}
  if [[ "$compact" == *'"status":"ok"'* && "$compact" == *"\"version\":\"${EXPECTED}\""* ]]; then
    echo "Smoke test passed: $body"
    exit 0
  fi
  echo "  not ready yet (response: ${body:-<none>})"
  sleep 5
done

echo "::error::Smoke test failed: ${URL}/health did not report version ${EXPECTED} within ${TIMEOUT}s"
exit 1
