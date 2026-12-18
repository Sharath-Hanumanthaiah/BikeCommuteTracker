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

# Scenario api_47337603_12 (security, API1 BOLA): user B requests the advanced dashboard
# while targeting user A (userId / riderId query parameters). Only B's data comes back.

# Given
cv_step Given "User A with 3 rides totalling 150 mi and MPG/rate; user B with one 7-mile ride and no settings" $LINENO
signup "AdvOwnerA_${SUFFIX}" $LINENO; A="$SIGNED_UP_ID"
signup "AdvOtherB_${SUFFIX}" $LINENO; B="$SIGNED_UP_ID"
save_settings "$A" '{"averageCarMpg":25,"mileageRateCents":0.5}'
record_ride "$A" "${TODAY}T07:00:00" 50 3.00
record_ride "$A" "${TODAY}T09:00:00" 50 3.00
record_ride "$A" "${TODAY}T11:00:00" 50 3.00
record_ride "$B" "${TODAY}T08:00:00" 7

# When
cv_step When "User B requests the advanced dashboard targeting user A" $LINENO
cv_http GET "/api/dashboard/advanced?userId=${A}&riderId=${A}" "" -H "X-User-Id: $B"
ST="$CV_HTTP_STATUS"; DB="$CV_HTTP_BODY"

# Then
cv_step Then "Response contains only B's rides, savings and cards; none of A's data" $LINENO
if [ "$ST" = "200" ]; then
  rc=$(jq -r '.savingsWindows.allTime.rideCount' <<<"$DB")
  mi=$(jq -r '.savingsWindows.allTime.totalMiles' <<<"$DB")
  [ "$rc" = "1" ] || cv_fail "expected only B's 1 ride got allTime.rideCount $rc (A has 3)" $LINENO
  near "$mi" 7 || cv_fail "expected only B's 7 miles got allTime.totalMiles $mi (A has 150)" $LINENO
  for f in gallonsSaved fuelCostAvoided mileageRateSavings combinedSavings; do
    v=$(jq -r --arg f "$f" '.savingsWindows.allTime[$f]' <<<"$DB")
    [ "$v" = "null" ] || cv_fail "expected B's allTime.$f null (B has no MPG/rate) got $v - A's savings exposed" $LINENO
  done
  [ "$(jq -r '.reminders.mpgReminderRequired' <<<"$DB")" = "true" ] || cv_fail "expected B's mpgReminderRequired true got A's settings" $LINENO
  [ "$(jq -r '[.suggestions[]|select(.suggestionKey=="milestone")][0].isEnabled' <<<"$DB")" = "false" ] \
    || cv_fail "expected B's milestone card off; A's milestone exposed" $LINENO
else
  if grep -q "\"rideCount\":3" <<<"$DB"; then cv_fail "expected no A data in refusal body got $DB" $LINENO; fi
fi
cv_prereq "owner A's own view is unchanged" $LINENO
cv_http GET /api/dashboard/advanced "" 200 -H "X-User-Id: $A"
[ "$(jq -r '.savingsWindows.allTime.rideCount' <<<"$CV_HTTP_BODY")" = "3" ] || cv_fail "expected A's rideCount still 3 got $(jq -r '.savingsWindows.allTime.rideCount' <<<"$CV_HTTP_BODY")" $LINENO

# Cleanup
cv_step Cleanup "Delete the rides created by this test" $LINENO
delete_rides

echo "CODEVALID_TEST_ASSERTION_OK:api_47337603_12"
