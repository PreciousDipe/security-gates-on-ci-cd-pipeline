#!/usr/bin/env bash
# Canary release of product-service and order-service with Helm and Gateway API traffic weights.
#
#   canary-deploy.sh start    <namespace> <image-tag>   start canary pods (0% traffic) and test them directly
#   canary-deploy.sh weight   <namespace> <percent>     send <percent>% of /api traffic to the canary
#   canary-deploy.sh promote  <namespace>               stable pods take the new version, canary removed
#   canary-deploy.sh rollback <namespace>               canary running: drop it; already promoted: stable back to previous
#   canary-deploy.sh status   <namespace>
#
# Env: VALUES_FILE  extra Helm values written by the pipeline (image registry + passwords)
set -euo pipefail

ACTION=${1:?usage: canary-deploy.sh start|weight|promote|rollback|status <namespace> [tag|percent]}
NS=${2:?namespace is required}
ARG=${3:-}
RELEASE=microservice-shop
CHART="$(cd "$(dirname "$0")/../k8s" && pwd)"

log() { printf '\n==> %s\n' "$*"; }
fail() { echo "::error::$*" >&2; exit 1; }
output() { [ -z "${GITHUB_OUTPUT:-}" ] || echo "$1=$2" >> "$GITHUB_OUTPUT"; }

read_state() {
  local values
  values=$(helm get values "$RELEASE" -n "$NS" --all -o json 2>/dev/null || echo '{}')
  STABLE=$(jq -r '.version // ""' <<<"$values")
  CANARY=$(jq -r '.canary.canaryTag // ""' <<<"$values")
  WEIGHT=$(jq -r '.canary.weight // 0' <<<"$values")
  PREVIOUS=$(jq -r '.canary.previousTag // ""' <<<"$values")
}

# helm_release <stable> <canary> <previous>: full upgrade with fresh values files, canary at 0%
helm_release() {
  helm upgrade --install "$RELEASE" "$CHART" -n "$NS" \
    -f "$CHART/values-$NS.yaml" ${VALUES_FILE:+-f "$VALUES_FILE"} \
    --set-string version="$1" \
    --set-string canary.canaryTag="$2" \
    --set-string canary.previousTag="$3" \
    --set canary.weight=0 \
    --wait --timeout 10m --history-max 20
}

# helm_change <--set ...>: change only the release values, keep everything else from the last release
helm_change() {
  helm upgrade "$RELEASE" "$CHART" -n "$NS" --reuse-values "$@" --wait --timeout 10m --history-max 20
}

# Port-forward to a canary Service and check it answers with the new version
test_canary() {
  local svc=$1 port=$2 version="" pf
  kubectl -n "$NS" port-forward "svc/$svc-canary" "$port:3000" >/dev/null 2>&1 &
  pf=$!
  for _ in $(seq 1 30); do
    version=$(curl -fsS --max-time 5 -D - -o /dev/null "http://127.0.0.1:$port/healthz" 2>/dev/null \
      | tr -d '\r' | awk -F': ' 'tolower($1) == "x-app-version" {print $2}') && [ -n "$version" ] && break
    sleep 2
  done
  kill "$pf" 2>/dev/null || true
  echo "    $svc-canary: /healthz answered with version '${version:-none}'"
  [ "$version" = "$TAG" ]
}

start() {
  TAG=${ARG:?image tag is required}
  read_state

  if [ -z "$STABLE" ]; then
    log "First release in $NS: deploying $TAG as the stable version (no canary needed)"
    helm_release "$TAG" "" "" || fail "first release did not become ready"
    output canary false
    return
  fi

  if [ "$STABLE" = "$TAG" ] && [ -z "$CANARY" ]; then
    log "$TAG is already the stable version in $NS, nothing to do"
    output canary false
    return
  fi

  log "Start canary $TAG next to stable $STABLE (0% of traffic)"
  if ! helm_release "$STABLE" "$TAG" "$PREVIOUS"; then
    kubectl -n "$NS" get pods -l track=canary || true
    helm_change --set-string canary.canaryTag= --set canary.weight=0 || true
    fail "canary $TAG did not become ready; users never saw it"
  fi

  log "Test the canary pods directly before they get any traffic"
  if ! { test_canary product-service 18081 && test_canary order-service 18082; }; then
    helm_change --set-string canary.canaryTag= --set canary.weight=0 || true
    fail "canary $TAG failed its direct test; users never saw it"
  fi
  output canary true
  output stable_tag "$STABLE"
}

weight() {
  local pct=${ARG:?percent is required}
  read_state
  [ -n "$CANARY" ] || fail "no canary is running in $NS"
  log "Send $pct% of /api traffic to canary $CANARY (stable $STABLE gets $((100 - pct))%)"
  helm_change --set canary.weight="$pct"
}

promote() {
  read_state
  [ -n "$CANARY" ] || fail "no canary is running in $NS"
  log "Promote: stable pods roll from $STABLE to $CANARY (canary keeps its share until they are ready)"
  helm_change --set-string version="$CANARY" --set-string canary.previousTag="$STABLE"
  log "Remove the canary pods: 100% of traffic on stable $CANARY"
  helm_change --set-string canary.canaryTag= --set canary.weight=0
}

rollback() {
  read_state
  if [ -n "$CANARY" ] && [ "$CANARY" != "$STABLE" ]; then
    log "Rollback: canary $CANARY removed, 100% of traffic back on stable $STABLE"
    helm_change --set-string canary.canaryTag= --set canary.weight=0
  elif [ -n "$PREVIOUS" ]; then
    log "Rollback: stable pods roll back from $STABLE to $PREVIOUS"
    helm_change --set-string version="$PREVIOUS" --set-string canary.previousTag= \
      --set-string canary.canaryTag= --set canary.weight=0
  else
    fail "nothing to roll back to in $NS"
  fi
}

status() {
  read_state
  echo "namespace: $NS"
  echo "stable:    ${STABLE:-none} ($((100 - ${WEIGHT:-0}))% of traffic)"
  echo "canary:    ${CANARY:-none}${CANARY:+ (${WEIGHT}% of traffic)}"
  echo "previous:  ${PREVIOUS:-none}"
  kubectl -n "$NS" get deploy -l tier=backend -L track,app.kubernetes.io/version
}

case "$ACTION" in
  start) start ;;
  weight) weight ;;
  promote) promote ;;
  rollback) rollback ;;
  status) status ;;
  *) fail "unknown action $ACTION" ;;
esac
