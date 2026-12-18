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

# Scenario api_47337603_11: a reminder to set the mileage rate in Settings is shown when the
# rate is missing and not when it is set.

# Given
cv_step Given "Rider A has no mileage rate set; rider B has mileage rate 0.67 set" $LINENO
signup "AdvRateA_${SUFFIX}" $LINENO; A="$SIGNED_UP_ID"
signup "AdvRateB_${SUFFIX}" $LINENO; B="$SIGNED_UP_ID"
save_settings "$A" '{"averageCarMpg":25}'
save_settings "$B" '{"averageCarMpg":25,"mileageRateCents":0.67}'

# When
cv_step When "Both riders open the advanced dashboard" $LINENO
cv_http GET /api/dashboard/advanced "" 200 -H "X-User-Id: $A"; DA="$CV_HTTP_BODY"
cv_http GET /api/dashboard/advanced "" 200 -H "X-User-Id: $B"; DB="$CV_HTTP_BODY"

# Then
cv_step Then "Mileage-rate reminder is required for A only" $LINENO
a=$(jq -r '.reminders.mileageRateReminderRequired' <<<"$DA"); b=$(jq -r '.reminders.mileageRateReminderRequired' <<<"$DB")
[ "$a" = "true" ] || cv_fail "expected mileageRateReminderRequired true when rate missing got $a" $LINENO
[ "$b" = "false" ] || cv_fail "expected mileageRateReminderRequired false when rate set got $b" $LINENO

# Cleanup
cv_step Cleanup "Nothing beyond the two test riders was created" $LINENO

echo "CODEVALID_TEST_ASSERTION_OK:api_47337603_11"
