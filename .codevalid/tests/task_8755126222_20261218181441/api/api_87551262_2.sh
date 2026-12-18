#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

# Expense without date or amount is rejected; nothing is added to history.
BASE_URL="${BASE_URL:-http://app:6713}"
CASE_ID="api_87551262_2"
SUFFIX="$(date +%s%N)"

signup() {
  cv_http POST /api/users/signup "{\"name\":\"$1\",\"pin\":\"4821\"}"
  [ "$CV_HTTP_STATUS" = "201" ] || cv_fail "expected signup 201 got $CV_HTTP_STATUS" $LINENO
  USER_ID="$(printf '%s' "$CV_HTTP_BODY" | jq -r '.userId')"
  [[ "$USER_ID" =~ ^[0-9]+$ ]] || cv_fail "expected numeric userId got $USER_ID" $LINENO
}

# Given
cv_step Given "a signed-up rider with an empty expense history" $LINENO
signup "exp2_${SUFFIX}"
RIDER="$USER_ID"
cv_http GET /api/expenses 200 -H "X-User-Id: $RIDER"
[ "$(printf '%s' "$CV_HTTP_BODY" | jq '.expenses | length')" = "0" ] || cv_fail "expected empty history got $CV_HTTP_BODY" $LINENO

# When
cv_step When "the rider submits an expense without a date, then one without an amount" $LINENO
cv_http POST /api/expenses -H "X-User-Id: $RIDER" -F "amount=19.99" -F "notes=no date ${SUFFIX}"
NO_DATE_STATUS="$CV_HTTP_STATUS"
cv_http POST /api/expenses -H "X-User-Id: $RIDER" -F "expenseDate=2026-02-02" -F "notes=no amount ${SUFFIX}"
NO_AMOUNT_STATUS="$CV_HTTP_STATUS"

# Then
cv_step Then "both attempts are refused and history is still empty" $LINENO
[[ "$NO_DATE_STATUS" =~ ^4[0-9][0-9]$ ]] || cv_fail "expected 4xx for missing date got $NO_DATE_STATUS" $LINENO
[[ "$NO_AMOUNT_STATUS" =~ ^4[0-9][0-9]$ ]] || cv_fail "expected 4xx for missing amount got $NO_AMOUNT_STATUS" $LINENO
cv_http GET /api/expenses 200 -H "X-User-Id: $RIDER"
COUNT="$(printf '%s' "$CV_HTTP_BODY" | jq '.expenses | length')"
[ "$COUNT" = "0" ] || cv_fail "expected 0 expenses after rejected attempts got $COUNT: $CV_HTTP_BODY" $LINENO

# Cleanup
cv_step Cleanup "remove any expense that was wrongly created" $LINENO
for id in $(printf '%s' "$CV_HTTP_BODY" | jq -r '.expenses[].expenseId'); do
  cv_http DELETE "/api/expenses/$id" -H "X-User-Id: $RIDER"
done

echo "CODEVALID_TEST_ASSERTION_OK:api_87551262_2"
