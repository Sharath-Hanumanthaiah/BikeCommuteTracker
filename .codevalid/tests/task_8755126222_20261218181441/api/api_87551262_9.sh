#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

# Inline edit of date, amount and note is saved to the expense record.
BASE_URL="${BASE_URL:-http://app:6713}"
CASE_ID="api_87551262_9"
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
signup "exp9_${SUFFIX}"
RIDER="$USER_ID"
cv_http POST /api/expenses -H "X-User-Id: $RIDER" -F "expenseDate=2026-02-10" -F "amount=20.00" -F "notes=original note"
[ "$CV_HTTP_STATUS" = "201" ] || cv_fail "expected 201 creating expense got $CV_HTTP_STATUS: $CV_HTTP_BODY" $LINENO
EXPENSE_ID="$(printf '%s' "$CV_HTTP_BODY" | jq -r '.expenseId')"
cv_http GET /api/expenses 200 -H "X-User-Id: $RIDER"
VERSION="$(printf '%s' "$CV_HTTP_BODY" | jq -r --argjson id "$EXPENSE_ID" '.expenses[] | select(.expenseId == $id) | .version')"
[[ "$VERSION" =~ ^[0-9]+$ ]] || cv_fail "expected numeric version got $VERSION" $LINENO
NEW_NOTE="edited note ${SUFFIX}"

# When
cv_step When "the rider edits date, amount and note inline" $LINENO
cv_http PUT "/api/expenses/$EXPENSE_ID" "{\"expenseDate\":\"2026-02-14T00:00:00\",\"amount\":33.40,\"notes\":\"${NEW_NOTE}\",\"expectedVersion\":${VERSION}}" -H "X-User-Id: $RIDER"
[ "$CV_HTTP_STATUS" = "200" ] || cv_fail "expected 200 from edit got $CV_HTTP_STATUS: $CV_HTTP_BODY" $LINENO

# Then
cv_step Then "reloaded history returns the edited date, amount and note" $LINENO
cv_http GET /api/expenses 200 -H "X-User-Id: $RIDER"
ROW="$(printf '%s' "$CV_HTTP_BODY" | jq -c --argjson id "$EXPENSE_ID" '.expenses[] | select(.expenseId == $id)')"
[ -n "$ROW" ] || cv_fail "expected expense $EXPENSE_ID in history got $CV_HTTP_BODY" $LINENO
[[ "$(printf '%s' "$ROW" | jq -r '.expenseDate')" == 2026-02-14* ]] || cv_fail "expected date 2026-02-14 got $(printf '%s' "$ROW" | jq -r '.expenseDate')" $LINENO
printf '%s' "$ROW" | jq -e '.amount == 33.4' >/dev/null || cv_fail "expected amount 33.4 got $(printf '%s' "$ROW" | jq -r '.amount')" $LINENO
[ "$(printf '%s' "$ROW" | jq -r '.notes')" = "$NEW_NOTE" ] || cv_fail "expected note '$NEW_NOTE' got $(printf '%s' "$ROW" | jq -r '.notes')" $LINENO
[ "$(printf '%s' "$CV_HTTP_BODY" | jq '.expenseCount')" = "1" ] || cv_fail "expected edit in place (1 expense) got $(printf '%s' "$CV_HTTP_BODY" | jq '.expenseCount')" $LINENO

# Cleanup
cv_step Cleanup "delete the created expense" $LINENO
if [ -n "$EXPENSE_ID" ]; then cv_http DELETE "/api/expenses/$EXPENSE_ID" -H "X-User-Id: $RIDER"; fi

echo "CODEVALID_TEST_ASSERTION_OK:api_87551262_9"
