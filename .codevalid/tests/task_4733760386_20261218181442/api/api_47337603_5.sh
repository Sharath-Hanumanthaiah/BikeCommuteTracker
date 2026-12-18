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

# Scenario api_47337603_5: when every ride has a gas price recorded at ride time, fuel cost
# avoided comes from the recorded prices and no fuel-cost value is marked estimated.
MPG=20
PREV_YEAR_DATE="$(( $(date +%Y) - 1 ))-03-10"

# Given
cv_step Given "Rider with MPG 20 whose rides all have a recorded gas price (today 20 mi @ 3.00, last year 40 mi @ 4.00)" $LINENO
signup "AdvRecorded_${SUFFIX}" $LINENO; U="$SIGNED_UP_ID"
save_settings "$U" '{"averageCarMpg":20}'
record_ride "$U" "${TODAY}T08:00:00" 20 3.00
record_ride "$U" "${PREV_YEAR_DATE}T08:00:00" 40 4.00

# When
cv_step When "Open the advanced dashboard" $LINENO
cv_http GET /api/dashboard/advanced "" 200 -H "X-User-Id: $U"
DASH="$CV_HTTP_BODY"

# Then
cv_step Then "Fuel cost avoided uses the recorded prices and no window is marked estimated" $LINENO
for w in weekly monthly yearly allTime; do
  est=$(jq -r --arg w "$w" '.savingsWindows[$w].fuelCostEstimated' <<<"$DASH")
  [ "$est" = "false" ] || cv_fail "expected $w.fuelCostEstimated false (all rides have recorded prices) got $est" $LINENO
done
for w in weekly monthly yearly; do
  f=$(jq -r --arg w "$w" '.savingsWindows[$w].fuelCostAvoided' <<<"$DASH")
  near "$f" 3.00 || cv_fail "expected $w.fuelCostAvoided 3.00 (20 mi / 20 mpg x 3.00) got $f" $LINENO
done
f=$(jq -r '.savingsWindows.allTime.fuelCostAvoided' <<<"$DASH")
near "$f" 11.00 || cv_fail "expected allTime.fuelCostAvoided 11.00 (3.00 + 40/20 x 4.00) got $f" $LINENO

# Cleanup
cv_step Cleanup "Delete the rides created by this test" $LINENO
delete_rides

echo "CODEVALID_TEST_ASSERTION_OK:api_47337603_5"
