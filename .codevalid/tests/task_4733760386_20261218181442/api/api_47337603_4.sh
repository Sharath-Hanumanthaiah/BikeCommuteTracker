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

# Scenario api_47337603_4: gallons saved, fuel cost avoided and mileage-rate savings are
# each returned for week, month, year and all time, each from only its period's rides.
MPG=25; RATE=0.5
DOW="$(date +%u)"
WEEK_START="$(date -d "$TODAY -$((DOW - 1)) days" +%Y-%m-%d)"
MONTH_START="$(date +%Y-%m-01)"
YEAR_START="$(date +%Y-01-01)"
PREV_YEAR_DATE="$(( $(date +%Y) - 1 ))-06-15"
declare -A EG EF EM EC
for w in weekly monthly yearly allTime; do EG[$w]=0; EF[$w]=0; EM[$w]=0; EC[$w]=0; done
add_exp() { # window miles gas
  EG[$1]=$(awk -v a="${EG[$1]}" -v m="$2" -v p="$MPG" 'BEGIN{printf "%.6f", a+m/p}')
  EF[$1]=$(awk -v a="${EF[$1]}" -v m="$2" -v p="$MPG" -v g="$3" 'BEGIN{printf "%.6f", a+m/p*g}')
  EM[$1]=$(awk -v a="${EM[$1]}" -v m="$2" -v r="$RATE" 'BEGIN{printf "%.6f", a+m*r}')
  EC[$1]=$(( ${EC[$1]} + 1 ))
}
ride_and_expect() { # date miles gas
  record_ride "$U" "${1}T08:00:00" "$2" "$3"
  add_exp allTime "$2" "$3"
  [[ "$1" < "$YEAR_START" ]] || add_exp yearly "$2" "$3"
  [[ "$1" < "$MONTH_START" ]] || add_exp monthly "$2" "$3"
  [[ "$1" < "$WEEK_START" ]] || add_exp weekly "$2" "$3"
}

# Given
cv_step Given "Rider with MPG and mileage rate has rides this week, earlier this month, earlier this year and last year" $LINENO
signup "AdvPeriods_${SUFFIX}" $LINENO; U="$SIGNED_UP_ID"
save_settings "$U" "$(jq -nc --argjson mpg $MPG --argjson r $RATE '{averageCarMpg:$mpg, mileageRateCents:$r}')"
[[ "$MONTH_START" < "$WEEK_START" ]] || cv_fail "expected a day earlier this month outside this week got none (week $WEEK_START, month $MONTH_START)" $LINENO
[[ "$YEAR_START" < "$MONTH_START" ]] || cv_fail "expected a day earlier this year outside this month got none" $LINENO
cv_prereq "ride this week" $LINENO;            ride_and_expect "$TODAY" 10 3.00
cv_prereq "ride earlier this month" $LINENO;   ride_and_expect "$MONTH_START" 5 4.00
cv_prereq "ride earlier this year" $LINENO;    ride_and_expect "$YEAR_START" 20 2.50
cv_prereq "ride in a prior year" $LINENO;      ride_and_expect "$PREV_YEAR_DATE" 50 3.50

# When
cv_step When "Open the advanced dashboard" $LINENO
cv_http GET /api/dashboard/advanced "" 200 -H "X-User-Id: $U"
DASH="$CV_HTTP_BODY"

# Then
cv_step Then "Each of the three metrics is present for week, month, year and all time, from only that period's rides" $LINENO
for w in weekly monthly yearly allTime; do
  WIN=$(jq -c --arg w "$w" '.savingsWindows[$w] // empty' <<<"$DASH")
  [ -n "$WIN" ] || cv_fail "expected savingsWindows.$w got none" $LINENO
  rc=$(jq -r '.rideCount' <<<"$WIN")
  [ "$rc" = "${EC[$w]}" ] || cv_fail "expected $w.rideCount ${EC[$w]} got $rc" $LINENO
  for f in gallonsSaved fuelCostAvoided mileageRateSavings; do
    jq -e --arg f "$f" '.[$f] | type=="number"' <<<"$WIN" >/dev/null || cv_fail "expected $w.$f to be a number got $(jq -c --arg f "$f" '.[$f]' <<<"$WIN")" $LINENO
  done
  g=$(jq -r '.gallonsSaved' <<<"$WIN"); f=$(jq -r '.fuelCostAvoided' <<<"$WIN"); m=$(jq -r '.mileageRateSavings' <<<"$WIN")
  near "$g" "${EG[$w]}" || cv_fail "expected $w.gallonsSaved ${EG[$w]} got $g" $LINENO
  near "$f" "${EF[$w]}" || cv_fail "expected $w.fuelCostAvoided ${EF[$w]} got $f" $LINENO
  near "$m" "${EM[$w]}" || cv_fail "expected $w.mileageRateSavings ${EM[$w]} got $m" $LINENO
done

# Cleanup
cv_step Cleanup "Delete the rides created by this test" $LINENO
delete_rides

echo "CODEVALID_TEST_ASSERTION_OK:api_47337603_4"
