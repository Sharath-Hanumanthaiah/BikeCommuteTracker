#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

# Deleting an expense removes it from history but the record is kept (soft delete).
# SQLite lives inside the app container, so retention is observed through the API: a deleted
# record answers 409 EXPENSE_ALREADY_DELETED, while an id that never existed answers 404.
BASE_URL="${BASE_URL:-http://app:6713}"
CASE_ID="api_87551262_11"
SUFFIX="$(date +%s%N)"
KEEP_ID=""

signup() {
  cv_http POST /api/users/signup "{\"name\":\"$1\",\"pin\":\"4821\"}"
  [ "$CV_HTTP_STATUS" = "201" ] || cv_fail "expected signup 201 got $CV_HTTP_STATUS" $LINENO
  USER_ID="$(printf '%s' "$CV_HTTP_BODY" | jq -r '.userId')"
  [[ "$USER_ID" =~ ^[0-9]+$ ]] || cv_fail "expected numeric userId got $USER_ID" $LINENO
}

# Given
cv_step Given "a rider with two expenses" $LINENO
signup "exp11_${SUFFIX}"
RIDER="$USER_ID"
cv_http POST /api/expenses -H "X-User-Id: $RIDER" -F "expenseDate=2026-04-20" -F "amount=18.00" -F "notes=to delete"
[ "$CV_HTTP_STATUS" = "201" ] || cv_fail "expected 201 creating expense got $CV_HTTP_STATUS" $LINENO
DEL_ID="$(printf '%s' "$CV_HTTP_BODY" | jq -r '.expenseId')"
cv_http POST /api/expenses -H "X-User-Id: $RIDER" -F "expenseDate=2026-04-21" -F "amount=22.00" -F "notes=to keep"
[ "$CV_HTTP_STATUS" = "201" ] || cv_fail "expected 201 creating expense got $CV_HTTP_STATUS" $LINENO
KEEP_ID="$(printf '%s' "$CV_HTTP_BODY" | jq -r '.expenseId')"

# When
cv_step When "the rider deletes one expense from history" $LINENO
cv_http DELETE "/api/expenses/$DEL_ID" -H "X-User-Id: $RIDER"
[[ "$CV_HTTP_STATUS" =~ ^20[04]$ ]] || cv_fail "expected 200/204 from delete got $CV_HTTP_STATUS: $CV_HTTP_BODY" $LINENO

# Then
cv_step Then "history no longer lists it, but the record is retained as soft-deleted" $LINENO
cv_http GET /api/expenses 200 -H "X-User-Id: $RIDER"
printf '%s' "$CV_HTTP_BODY" | jq -e --argjson id "$DEL_ID" 'any(.expenses[]; .expenseId == $id) | not' >/dev/null \
  || cv_fail "expected deleted expense $DEL_ID absent from history got $CV_HTTP_BODY" $LINENO
printf '%s' "$CV_HTTP_BODY" | jq -e --argjson id "$KEEP_ID" 'any(.expenses[]; .expenseId == $id)' >/dev/null \
  || cv_fail "expected other expense $KEEP_ID still in history got $CV_HTTP_BODY" $LINENO
cv_http DELETE "/api/expenses/$DEL_ID" -H "X-User-Id: $RIDER"
[ "$CV_HTTP_STATUS" = "409" ] || cv_fail "expected 409 (record retained, already deleted) on second delete got $CV_HTTP_STATUS: $CV_HTTP_BODY" $LINENO
[ "$(printf '%s' "$CV_HTTP_BODY" | jq -r '.code')" = "EXPENSE_ALREADY_DELETED" ] || cv_fail "expected code EXPENSE_ALREADY_DELETED got $CV_HTTP_BODY" $LINENO
cv_http DELETE "/api/expenses/999999999" -H "X-User-Id: $RIDER"
[ "$CV_HTTP_STATUS" = "404" ] || cv_fail "expected 404 for a never-existing id (contrast) got $CV_HTTP_STATUS" $LINENO

# Cleanup
cv_step Cleanup "delete the remaining expense" $LINENO
if [ -n "$KEEP_ID" ]; then cv_http DELETE "/api/expenses/$KEEP_ID" -H "X-User-Id: $RIDER"; fi

echo "CODEVALID_TEST_ASSERTION_OK:api_87551262_11"
