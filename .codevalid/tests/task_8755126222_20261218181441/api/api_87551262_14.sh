#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

# Dashboard shows manual expense total, automatic oil-change savings and net position.
# Oil-change savings come from ridden miles (one interval per 3000 miles) x the rider's oil-change price.
BASE_URL="${BASE_URL:-http://app:6713}"
CASE_ID="api_87551262_14"
SUFFIX="$(date +%s%N)"
EXP_IDS=()
RIDE_IDS=()

signup() {
  cv_http POST /api/users/signup "{\"name\":\"$1\",\"pin\":\"4821\"}"
  [ "$CV_HTTP_STATUS" = "201" ] || cv_fail "expected signup 201 got $CV_HTTP_STATUS" $LINENO
  USER_ID="$(printf '%s' "$CV_HTTP_BODY" | jq -r '.userId')"
  [[ "$USER_ID" =~ ^[0-9]+$ ]] || cv_fail "expected numeric userId got $USER_ID" $LINENO
}

# Given
cv_step Given "a rider with an oil-change price, 3200 ridden miles and three manual expenses" $LINENO
signup "exp14_${SUFFIX}"
RIDER="$USER_ID"
cv_http PUT /api/users/me/settings '{"oilChangePrice":45.00}' -H "X-User-Id: $RIDER"
[ "$CV_HTTP_STATUS" = "200" ] || cv_fail "expected 200 saving oil-change price got $CV_HTTP_STATUS: $CV_HTTP_BODY" $LINENO
cv_prereq "record 16 rides of 200 miles (3200 miles = 1 oil-change interval)" $LINENO
for i in $(seq 1 16); do
  day=$(printf '%02d' "$i")
  cv_http POST /api/rides/ "{\"rideDateTimeLocal\":\"2026-01-${day}T08:00:00\",\"miles\":200,\"weatherUserOverridden\":true}" -H "X-User-Id: $RIDER"
  [ "$CV_HTTP_STATUS" = "201" ] || cv_fail "expected 201 recording ride $i got $CV_HTTP_STATUS: $CV_HTTP_BODY" $LINENO
  RIDE_IDS+=("$(printf '%s' "$CV_HTTP_BODY" | jq -r '.rideId')")
done
for amt in 12.50 30.25 7.25; do
  cv_http POST /api/expenses -H "X-User-Id: $RIDER" -F "expenseDate=2026-02-01" -F "amount=$amt"
  [ "$CV_HTTP_STATUS" = "201" ] || cv_fail "expected 201 creating expense $amt got $CV_HTTP_STATUS: $CV_HTTP_BODY" $LINENO
  EXP_IDS+=("$(printf '%s' "$CV_HTTP_BODY" | jq -r '.expenseId')")
done

# When
cv_step When "the rider opens the dashboard" $LINENO
cv_http GET /api/dashboard -H "X-User-Id: $RIDER"
[ "$CV_HTTP_STATUS" = "200" ] || cv_fail "expected 200 from dashboard got $CV_HTTP_STATUS: $CV_HTTP_BODY" $LINENO
SUMMARY="$(printf '%s' "$CV_HTTP_BODY" | jq -c '.totals.expenseSummary')"

# Then
cv_step Then "manual total is 50.00, oil-change savings 45.00 and net position 5.00" $LINENO
[ "$SUMMARY" != "null" ] || cv_fail "expected totals.expenseSummary in dashboard got $CV_HTTP_BODY" $LINENO
printf '%s' "$SUMMARY" | jq -e '.totalManualExpenses == 50' >/dev/null || cv_fail "expected totalManualExpenses 50 got $SUMMARY" $LINENO
printf '%s' "$SUMMARY" | jq -e '.oilChangeSavings == 45' >/dev/null || cv_fail "expected oilChangeSavings 45 got $SUMMARY" $LINENO
printf '%s' "$SUMMARY" | jq -e '.netExpenses == (.totalManualExpenses - .oilChangeSavings) and .netExpenses == 5' >/dev/null \
  || cv_fail "expected net position 5 (= 50 - 45) got $SUMMARY" $LINENO

# Cleanup
cv_step Cleanup "delete created expenses and rides" $LINENO
for id in "${EXP_IDS[@]}"; do cv_http DELETE "/api/expenses/$id" -H "X-User-Id: $RIDER"; done
for id in "${RIDE_IDS[@]}"; do cv_http DELETE "/api/rides/$id" -H "X-User-Id: $RIDER"; done

echo "CODEVALID_TEST_ASSERTION_OK:api_87551262_14"
