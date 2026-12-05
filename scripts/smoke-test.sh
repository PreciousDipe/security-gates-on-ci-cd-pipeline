#!/usr/bin/env bash
# Smoke test through the public URL, right after traffic is switched.
#
#   smoke-test.sh <base-url> <expected-version> [--read-only]
#
# --read-only skips the checks that create an order (used for production).
set -uo pipefail

BASE=${1:?usage: smoke-test.sh <base-url> <expected-version> [--read-only]}
VERSION=${2:?expected version is required}
READ_ONLY=${3:-}
PASSED=0
FAILED=0

check() {
  local name=$1 ok=$2
  if [ "$ok" = true ]; then
    echo "  PASS  $name"
    PASSED=$((PASSED + 1))
  else
    echo "  FAIL  $name"
    FAILED=$((FAILED + 1))
  fi
}

# request <method> <path> [json-body]: sets STATUS, BODY and APP_VERSION
request() {
  local headers
  headers=$(mktemp)
  BODY=$(curl -sS --max-time 10 -X "$1" -D "$headers" -H 'Content-Type: application/json' \
    ${3:+--data "$3"} "$BASE$2" 2>/dev/null)
  STATUS=$(awk 'NR == 1 {print $2}' "$headers")
  APP_VERSION=$(tr -d '\r' < "$headers" | awk -F': ' 'tolower($1) == "x-app-version" {print $2}')
  rm -f "$headers"
}

is() { [ "$1" = "$2" ] && echo true || echo false; }

echo "Smoke testing $BASE (expecting version $VERSION)"

request GET /
check "frontend page loads (200)" "$(is "$STATUS" 200)"

request GET /api/products
check "GET /api/products returns 200" "$(is "$STATUS" 200)"
check "product-service runs version $VERSION" "$(is "$APP_VERSION" "$VERSION")"
check "product list is not empty" "$(jq -e '.products | length > 0' <<<"$BODY" >/dev/null 2>&1 && echo true || echo false)"

request GET /api/products/1
check "GET /api/products/1 returns 200" "$(is "$STATUS" 200)"

request GET /api/products/not-a-number
check "invalid product id is rejected (400)" "$(is "$STATUS" 400)"

request GET /api/orders
check "GET /api/orders returns 200" "$(is "$STATUS" 200)"
check "order-service runs version $VERSION" "$(is "$APP_VERSION" "$VERSION")"

if [ "$READ_ONLY" != "--read-only" ]; then
  request POST /api/orders '{"productId": 1, "quantity": 1}'
  check "POST /api/orders creates an order (201)" "$(is "$STATUS" 201)"
  ORDER_ID=$(jq -r '.id // empty' <<<"$BODY" 2>/dev/null)
  request GET "/api/orders/${ORDER_ID:-0}"
  check "the new order can be read back (200)" "$(is "$STATUS" 200)"
fi

HTTP_URL="http://${BASE#https://}"
REDIRECT=$(curl -sS --max-time 10 -o /dev/null -w '%{http_code}' "$HTTP_URL/" 2>/dev/null)
check "plain http redirects to https (301/302/308)" "$(case "$REDIRECT" in 301|302|308) echo true;; *) echo false;; esac)"

echo
echo "Smoke test: $PASSED passed, $FAILED failed"
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  echo "**Smoke test** ($BASE): $PASSED passed, $FAILED failed" >> "$GITHUB_STEP_SUMMARY"
fi
[ "$FAILED" -eq 0 ]
