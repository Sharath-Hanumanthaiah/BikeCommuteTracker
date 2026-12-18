#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

BASE_URL="${BASE_URL:-http://app:6713}"
SUFFIX="$(date +%s%N)-$$"
TODAY="$(date +%Y-%m-%d)"
declare -A RIDES_OF   # userId -> space-separated ride ids

signup() { # name -> sets SIGNED_UP_ID
  cv_http POST /api/users/signup "$(jq -nc --arg n "$1" '{name:$n, pin:"1234"}')" 201
  SIGNED_UP_ID=$(jq -r '.userId // empty' <<<"$CV_HTTP_BODY")
  [ -n "$SIGNED_UP_ID" ] || cv_fail "expected userId from signup got: $CV_HTTP_BODY" "$2"
}

save_settings() { # userId json
  cv_http PUT /api/users/me/settings "$2" 200 -H "X-User-Id: $1"
}

record_ride() { # userId datetime miles [gasPrice]
  local body id
  if [ -n "${4:-}" ]; then
    body=$(jq -nc --arg dt "$2" --argjson mi "$3" --argjson gp "$4" '{rideDateTimeLocal:$dt, miles:$mi, rideMinutes:30, gasPricePerGallon:$gp, weatherUserOverridden:true}')
  else
    body=$(jq -nc --arg dt "$2" --argjson mi "$3" '{rideDateTimeLocal:$dt, miles:$mi, rideMinutes:30, weatherUserOverridden:true}')
  fi
  cv_http POST /api/rides "$body" 201 -H "X-User-Id: $1"
  id=$(jq -r '.rideId // empty' <<<"$CV_HTTP_BODY")
  [ -n "$id" ] || cv_fail "expected rideId from ride creation got: $CV_HTTP_BODY" $LINENO
  RIDES_OF[$1]="${RIDES_OF[$1]:-} $id"
}

delete_rides() {
  local u id
  for u in "${!RIDES_OF[@]}"; do
    for id in ${RIDES_OF[$u]}; do cv_http DELETE "/api/rides/${id}" -H "X-User-Id: $u"; done
  done
}

near() { awk -v a="$1" -v b="$2" 'BEGIN{d=a-b; if(d<0)d=-d; exit !(d<=0.011)}'; }
WIREMOCK_ADMIN_URL="${WIREMOCK_ADMIN_URL:-http://wiremock:8080}"
STUB_ID=""
PREV_YEAR_DATE="$(( $(date +%Y) - 1 ))-03-10"

# Scenario api_47337603_6: a ride with no gas price recorded at ride time is costed with the
# fallback gas-price lookup, and every period's fuel-cost value that includes it is marked Est.

# Given
cv_step Given "Fallback gas price exists for today (EIA mocked in WireMock); rider has an unpriced ride today and a priced ride last year" $LINENO
cv_prereq "stub EIA weekly gas price in WireMock" $LINENO
STUB=$(jq -nc --arg p "$(date +%Y-%m-%d)" '{priority:1, request:{method:"GET", urlPathPattern:"/v2/petroleum/pri/gnd/data"}, response:{status:200, headers:{"Content-Type":"application/json"}, jsonBody:{response:{data:[{period:$p, value:"3.250"}]}}}}')
STUB_RESP=$(curl -sS -X POST "$WIREMOCK_ADMIN_URL/__admin/mappings" -H 'Content-Type: application/json' --data "$STUB") \
  || cv_fail "expected WireMock stub to be created got curl error" $LINENO
STUB_ID=$(jq -r '.id // empty' <<<"$STUB_RESP")
[ -n "$STUB_ID" ] || cv_fail "expected WireMock stub id got: $STUB_RESP" $LINENO

signup "AdvFallback_${SUFFIX}" $LINENO; U="$SIGNED_UP_ID"
save_settings "$U" '{"averageCarMpg":20}'

cv_prereq "populate the fallback gas-price lookup for today" $LINENO
cv_http GET "/api/rides/gas-price?date=${TODAY}&grade=Regular" "" 200 -H "X-User-Id: $U"
[ "$(jq -r '.isAvailable' <<<"$CV_HTTP_BODY")" = "true" ] || cv_fail "expected fallback gas price available got: $CV_HTTP_BODY" $LINENO
FP=$(jq -r '.pricePerGallon' <<<"$CV_HTTP_BODY")

cv_prereq "record unpriced ride today (40 mi) and priced ride last year (20 mi @ 3.00)" $LINENO
record_ride "$U" "${TODAY}T08:00:00" 40
record_ride "$U" "${PREV_YEAR_DATE}T08:00:00" 20 3.00

# When
cv_step When "Open the advanced dashboard" $LINENO
cv_http GET /api/dashboard/advanced "" 200 -H "X-User-Id: $U"
DASH="$CV_HTTP_BODY"

# Then
cv_step Then "Every window that includes the unpriced ride uses the fallback price and is marked estimated" $LINENO
EXP_RECENT=$(awk -v p="$FP" 'BEGIN{printf "%.4f", 40/20*p}')
EXP_ALL=$(awk -v p="$FP" 'BEGIN{printf "%.4f", 40/20*p + 3.00}')
for w in weekly monthly yearly allTime; do
  est=$(jq -r --arg w "$w" '.savingsWindows[$w].fuelCostEstimated' <<<"$DASH")
  [ "$est" = "true" ] || cv_fail "expected $w.fuelCostEstimated true (window includes ride without recorded gas price) got $est" $LINENO
  f=$(jq -r --arg w "$w" '.savingsWindows[$w].fuelCostAvoided' <<<"$DASH")
  exp=$EXP_RECENT; [ "$w" = "allTime" ] && exp=$EXP_ALL
  near "$f" "$exp" || cv_fail "expected $w.fuelCostAvoided $exp (fallback price $FP) got $f" $LINENO
done

# Cleanup
cv_step Cleanup "Delete the rides and the WireMock stub" $LINENO
delete_rides
[ -z "$STUB_ID" ] || curl -sS -o /dev/null -X DELETE "$WIREMOCK_ADMIN_URL/__admin/mappings/$STUB_ID" || true

echo "CODEVALID_TEST_ASSERTION_OK:api_47337603_6"
