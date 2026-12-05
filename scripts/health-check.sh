#!/usr/bin/env bash
# Watches the live environment for a fixed time. Exits 1 (which triggers the rollback)
# as soon as 3 checks in a row fail.
#
#   health-check.sh <base-url> <allowed-versions> <seconds>
#
# allowed-versions: "v2" after promotion, or "v2,v1" while a canary (v2) runs next to stable (v1).
# Env: INTERVAL (default 10s), ROLLBACK_DRILL=true adds a path that always fails, to demo the rollback.
set -uo pipefail

BASE=${1:?usage: health-check.sh <base-url> <allowed-versions> <seconds>}
ALLOWED=${2:?allowed versions are required}
DURATION=${3:-300}
INTERVAL=${INTERVAL:-10}
NEW_VERSION=${ALLOWED%%,*}
PATHS="/api/products /api/orders"
DRILL_PATH=/rollback-drill-missing-page
[ "${ROLLBACK_DRILL:-false}" = true ] && PATHS="$PATHS $DRILL_PATH"
NEW_HITS=0
TOTAL_HITS=0

probe() {
  local headers status version
  headers=$(curl -sS --max-time 5 -o /dev/null -D - "$BASE$1" 2>/dev/null | tr -d '\r')
  status=$(awk 'NR == 1 {print $2}' <<<"$headers")
  version=$(awk -F': ' 'tolower($1) == "x-app-version" {print $2}' <<<"$headers")
  if [ "$status" != 200 ]; then echo "$1 returned ${status:-no response}"; return 1; fi
  [ "$1" = "$DRILL_PATH" ] && return 0
  if [[ ",$ALLOWED," != *",$version,"* ]]; then
    echo "$1 is served by version '${version:-none}', expected one of $ALLOWED"
    return 1
  fi
  echo "version=$version"
}

echo "Watching $BASE for ${DURATION}s (every ${INTERVAL}s, 3 failures in a row = rollback)"
echo "Allowed versions: $ALLOWED"
[ "${ROLLBACK_DRILL:-false}" = true ] && echo "ROLLBACK DRILL: this check will fail on purpose"

END=$((SECONDS + DURATION))
FAILS=0
ROUND=0
while [ "$SECONDS" -lt "$END" ]; do
  ROUND=$((ROUND + 1))
  ERRORS=""
  for path in $PATHS; do
    if msg=$(probe "$path"); then
      if [ "${msg#version=}" != "$msg" ]; then
        TOTAL_HITS=$((TOTAL_HITS + 1))
        [ "${msg#version=}" = "$NEW_VERSION" ] && NEW_HITS=$((NEW_HITS + 1))
      fi
    else
      ERRORS="$ERRORS $msg;"
    fi
  done

  if [ -z "$ERRORS" ]; then
    FAILS=0
    echo "  [$(date -u +%H:%M:%S)] round $ROUND ok"
  else
    FAILS=$((FAILS + 1))
    echo "  [$(date -u +%H:%M:%S)] round $ROUND FAILED ($FAILS in a row):$ERRORS"
    if [ "$FAILS" -ge 3 ]; then
      echo "::error::Health check failed 3 times in a row"
      exit 1
    fi
  fi
  sleep "$INTERVAL"
done

echo "Health check passed: $ROUND rounds over ${DURATION}s, $NEW_HITS of $TOTAL_HITS API responses came from $NEW_VERSION"
[ -z "${GITHUB_STEP_SUMMARY:-}" ] || echo "**Health check** ($ALLOWED, ${DURATION}s): passed, $NEW_HITS/$TOTAL_HITS responses from the new version" >> "$GITHUB_STEP_SUMMARY"
