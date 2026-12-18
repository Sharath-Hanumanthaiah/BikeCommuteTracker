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

suggestion_enabled() { # dashboard-json key
  jq -r --arg k "$2" '[.suggestions[] | select(.suggestionKey==$k)][0].isEnabled | if . == null then "missing" else tostring end' <<<"$1"
}

# Scenario api_47337603_9: Comeback card appears when the last ride was 8 days ago and not
# when it was exactly 7 days ago.
D8="$(date -d "$TODAY -8 days" +%Y-%m-%d)"
D7="$(date -d "$TODAY -7 days" +%Y-%m-%d)"

# Given
cv_step Given "Rider A's last ride was 8 days ago; rider B's last ride was exactly 7 days ago" $LINENO
signup "AdvBackA_${SUFFIX}" $LINENO; A="$SIGNED_UP_ID"
signup "AdvBackB_${SUFFIX}" $LINENO; B="$SIGNED_UP_ID"
record_ride "$A" "${D8}T12:00:00" 5 3.00
record_ride "$B" "${D7}T12:00:00" 5 3.00

# When
cv_step When "Both riders open the advanced dashboard" $LINENO
cv_http GET /api/dashboard/advanced "" 200 -H "X-User-Id: $A"; DA="$CV_HTTP_BODY"
cv_http GET /api/dashboard/advanced "" 200 -H "X-User-Id: $B"; DB="$CV_HTTP_BODY"

# Then
cv_step Then "Comeback card shown for 8 days inactive, not for exactly 7 days" $LINENO
a=$(suggestion_enabled "$DA" comeback); b=$(suggestion_enabled "$DB" comeback)
[ "$a" = "true" ] || cv_fail "expected comeback card shown after 8 days inactive got $a" $LINENO
[ "$b" = "false" ] || cv_fail "expected comeback card not shown at exactly 7 days inactive got $b" $LINENO

# Cleanup
cv_step Cleanup "Delete the rides created by this test" $LINENO
delete_rides

echo "CODEVALID_TEST_ASSERTION_OK:api_47337603_9"
