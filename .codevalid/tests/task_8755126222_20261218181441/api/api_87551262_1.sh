#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

# Record a manual expense with date and amount (no note, no receipt).
BASE_URL="${BASE_URL:-http://app:6713}"
CASE_ID="api_87551262_1"
SUFFIX="$(date +%s%N)"
EXPENSE_ID=""

signup() {
  cv_http POST /api/users/signup "{\"name\":\"$1\",\"pin\":\"4821\"}"
  [ "$CV_HTTP_STATUS" = "201" ] || cv_fail "expected signup 201 got $CV_HTTP_STATUS" $LINENO
  USER_ID="$(printf '%s' "$CV_HTTP_BODY" | jq -r '.userId')"
  [[ "$USER_ID" =~ ^[0-9]+$ ]] || cv_fail "expected numeric userId got $USER_ID" $LINENO
}

# Given
cv_step Given "a signed-up rider with no expenses" $LINENO
signup "exp1_${SUFFIX}"
RIDER="$USER_ID"
cv_prereq "rider starts with an empty expense history" $LINENO
cv_http GET /api/expenses 200 -H "X-User-Id: $RIDER"
[ "$(printf '%s' "$CV_HTTP_BODY" | jq '.expenses | length')" = "0" ] || cv_fail "expected empty history got $CV_HTTP_BODY" $LINENO

# When
cv_step When "the rider records an expense with only a date and an amount" $LINENO
cv_http POST /api/expenses -H "X-User-Id: $RIDER" -F "expenseDate=2026-03-05" -F "amount=42.75"
[ "$CV_HTTP_STATUS" = "201" ] || cv_fail "expected 201 when recording expense got $CV_HTTP_STATUS: $CV_HTTP_BODY" $LINENO
EXPENSE_ID="$(printf '%s' "$CV_HTTP_BODY" | jq -r '.expenseId')"
[[ "$EXPENSE_ID" =~ ^[0-9]+$ ]] || cv_fail "expected numeric expenseId got $EXPENSE_ID" $LINENO

# Then
cv_step Then "the expense appears in history with the entered date and amount" $LINENO
cv_http GET /api/expenses 200 -H "X-User-Id: $RIDER"
ROW="$(printf '%s' "$CV_HTTP_BODY" | jq -c --argjson id "$EXPENSE_ID" '.expenses[] | select(.expenseId == $id)')"
[ -n "$ROW" ] || cv_fail "expected expense $EXPENSE_ID in history got $CV_HTTP_BODY" $LINENO
DATE="$(printf '%s' "$ROW" | jq -r '.expenseDate')"
[[ "$DATE" == 2026-03-05* ]] || cv_fail "expected expenseDate 2026-03-05 got $DATE" $LINENO
printf '%s' "$ROW" | jq -e '.amount == 42.75' >/dev/null || cv_fail "expected amount 42.75 got $(printf '%s' "$ROW" | jq -r '.amount')" $LINENO
printf '%s' "$ROW" | jq -e '.hasReceipt == false' >/dev/null || cv_fail "expected hasReceipt false got $ROW" $LINENO
[ "$(printf '%s' "$CV_HTTP_BODY" | jq '.expenseCount')" = "1" ] || cv_fail "expected expenseCount 1 got $(printf '%s' "$CV_HTTP_BODY" | jq '.expenseCount')" $LINENO

# Cleanup
cv_step Cleanup "delete the created expense" $LINENO
if [ -n "$EXPENSE_ID" ]; then cv_http DELETE "/api/expenses/$EXPENSE_ID" -H "X-User-Id: $RIDER"; fi

echo "CODEVALID_TEST_ASSERTION_OK:api_87551262_1"
