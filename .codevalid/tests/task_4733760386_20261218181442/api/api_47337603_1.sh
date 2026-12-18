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

# Scenario api_47337603_1: a signed-in user opens the Advanced Statistics Dashboard
# directly (GET /api/dashboard/advanced) and gets that user's savings statistics.

# Given
cv_step Given "Signed-in rider with MPG 25, mileage rate 0.5 and one 10-mile ride today at 3.00/gal" $LINENO
signup "AdvDirect_${SUFFIX}" $LINENO; U="$SIGNED_UP_ID"
save_settings "$U" '{"averageCarMpg":25,"mileageRateCents":0.5}'
record_ride "$U" "${TODAY}T08:00:00" 10 3.00

# When
cv_step When "Open the advanced dashboard directly" $LINENO
cv_http GET /api/dashboard/advanced "" 200 -H "X-User-Id: $U"
DASH="$CV_HTTP_BODY"

# Then
cv_step Then "Dashboard loads with this rider's savings statistics" $LINENO
jq -e '.savingsWindows and .suggestions and .reminders' <<<"$DASH" >/dev/null \
  || cv_fail "expected savingsWindows, suggestions and reminders in response got: $DASH" $LINENO
rc=$(jq -r '.savingsWindows.allTime.rideCount' <<<"$DASH")
[ "$rc" = "1" ] || cv_fail "expected allTime.rideCount 1 got $rc" $LINENO
mi=$(jq -r '.savingsWindows.allTime.totalMiles' <<<"$DASH")
near "$mi" 10 || cv_fail "expected allTime.totalMiles 10 got $mi" $LINENO
g=$(jq -r '.savingsWindows.allTime.gallonsSaved' <<<"$DASH")
near "$g" 0.4 || cv_fail "expected allTime.gallonsSaved 0.4 got $g" $LINENO
f=$(jq -r '.savingsWindows.allTime.fuelCostAvoided' <<<"$DASH")
near "$f" 1.2 || cv_fail "expected allTime.fuelCostAvoided 1.20 got $f" $LINENO
m=$(jq -r '.savingsWindows.allTime.mileageRateSavings' <<<"$DASH")
near "$m" 5 || cv_fail "expected allTime.mileageRateSavings 5.00 got $m" $LINENO

# Cleanup
cv_step Cleanup "Delete the ride created by this test" $LINENO
delete_rides

echo "CODEVALID_TEST_ASSERTION_OK:api_47337603_1"
