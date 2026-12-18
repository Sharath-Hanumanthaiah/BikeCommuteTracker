#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

# Inline edit that removes the date or the amount is refused; the expense keeps its values.
BASE_URL="${BASE_URL:-http://app:6713}"
CASE_ID="api_87551262_10"
SUFFIX="$(date +%s%N)"
EXPENSE_ID=""

signup() {
  cv_http POST /api/users/signup "{\"name\":\"$1\",\"pin\":\"4821\"}"
  [ "$CV_HTTP_STATUS" = "201" ] || cv_fail "expected signup 201 got $CV_HTTP_STATUS" $LINENO
  USER_ID="$(printf '%s' "$CV_HTTP_BODY" | jq -r '.userId')"
  [[ "$USER_ID" =~ ^[0-9]+$ ]] || cv_fail "expected numeric userId got $USER_ID" $LINENO
}

# Given
cv_step Given "a rider with one recorded expense" $LINENO
signup "exp10_${SUFFIX}"
RIDER="$USER_ID"
cv_http POST /api/expenses -H "X-User-Id: $RIDER" -F "expenseDate=2026-03-12" -F "amount=48.25" -F "notes=keep me"
[ "$CV_HTTP_STATUS" = "201" ] || cv_fail "expected 201 creating expense got $CV_HTTP_STATUS: $CV_HTTP_BODY" $LINENO
EXPENSE_ID="$(printf '%s' "$CV_HTTP_BODY" | jq -r '.expenseId')"
cv_http GET /api/expenses 200 -H "X-User-Id: $RIDER"
BEFORE="$(printf '%s' "$CV_HTTP_BODY" | jq -c --argjson id "$EXPENSE_ID" '.expenses[] | select(.expenseId == $id) | {expenseDate, amount, notes, version}')"
VERSION="$(printf '%s' "$BEFORE" | jq -r '.version')"

# When
cv_step When "the rider submits inline edits with the date removed and with the amount removed" $LINENO
cv_http PUT "/api/expenses/$EXPENSE_ID" "{\"amount\":50.00,\"notes\":\"no date\",\"expectedVersion\":${VERSION}}" -H "X-User-Id: $RIDER"
NO_DATE_STATUS="$CV_HTTP_STATUS"
cv_http PUT "/api/expenses/$EXPENSE_ID" "{\"expenseDate\":\"2026-03-13T00:00:00\",\"notes\":\"no amount\",\"expectedVersion\":${VERSION}}" -H "X-User-Id: $RIDER"
NO_AMOUNT_STATUS="$CV_HTTP_STATUS"

# Then
cv_step Then "both edits are refused and the expense keeps its previous values" $LINENO
cv_http GET /api/expenses 200 -H "X-User-Id: $RIDER"
AFTER="$(printf '%s' "$CV_HTTP_BODY" | jq -c --argjson id "$EXPENSE_ID" '.expenses[] | select(.expenseId == $id) | {expenseDate, amount, notes, version}')"
[[ "$NO_DATE_STATUS" =~ ^4[0-9][0-9]$ ]] || cv_fail "expected 4xx when date removed got $NO_DATE_STATUS (record now $AFTER)" $LINENO
[[ "$NO_AMOUNT_STATUS" =~ ^4[0-9][0-9]$ ]] || cv_fail "expected 4xx when amount removed got $NO_AMOUNT_STATUS (record now $AFTER)" $LINENO
[ "$AFTER" = "$BEFORE" ] || cv_fail "expected expense unchanged $BEFORE got $AFTER" $LINENO

# Cleanup
cv_step Cleanup "delete the created expense" $LINENO
if [ -n "$EXPENSE_ID" ]; then cv_http DELETE "/api/expenses/$EXPENSE_ID" -H "X-User-Id: $RIDER"; fi

echo "CODEVALID_TEST_ASSERTION_OK:api_87551262_10"
