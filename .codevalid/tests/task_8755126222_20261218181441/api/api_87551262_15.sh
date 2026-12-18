#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

# Dashboard manual total and net position follow an inline edit of an expense amount.
BASE_URL="${BASE_URL:-http://app:6713}"
CASE_ID="api_87551262_15"
SUFFIX="$(date +%s%N)"
EXP_IDS=()

signup() {
  cv_http POST /api/users/signup "{\"name\":\"$1\",\"pin\":\"4821\"}"
  [ "$CV_HTTP_STATUS" = "201" ] || cv_fail "expected signup 201 got $CV_HTTP_STATUS" $LINENO
  USER_ID="$(printf '%s' "$CV_HTTP_BODY" | jq -r '.userId')"
  [[ "$USER_ID" =~ ^[0-9]+$ ]] || cv_fail "expected numeric userId got $USER_ID" $LINENO
}

# Given
cv_step Given "a rider with an oil-change price and two expenses, and the dashboard before the edit" $LINENO
signup "exp15_${SUFFIX}"
RIDER="$USER_ID"
cv_http PUT /api/users/me/settings '{"oilChangePrice":40.00}' -H "X-User-Id: $RIDER"
[ "$CV_HTTP_STATUS" = "200" ] || cv_fail "expected 200 saving oil-change price got $CV_HTTP_STATUS: $CV_HTTP_BODY" $LINENO
cv_http POST /api/expenses -H "X-User-Id: $RIDER" -F "expenseDate=2026-03-01" -F "amount=20.00"
[ "$CV_HTTP_STATUS" = "201" ] || cv_fail "expected 201 creating expense got $CV_HTTP_STATUS" $LINENO
EDIT_ID="$(printf '%s' "$CV_HTTP_BODY" | jq -r '.expenseId')"; EXP_IDS+=("$EDIT_ID")
cv_http POST /api/expenses -H "X-User-Id: $RIDER" -F "expenseDate=2026-03-02" -F "amount=10.00"
[ "$CV_HTTP_STATUS" = "201" ] || cv_fail "expected 201 creating expense got $CV_HTTP_STATUS" $LINENO
EXP_IDS+=("$(printf '%s' "$CV_HTTP_BODY" | jq -r '.expenseId')")
cv_http GET /api/dashboard 200 -H "X-User-Id: $RIDER"
BEFORE="$(printf '%s' "$CV_HTTP_BODY" | jq -c '.totals.expenseSummary')"
printf '%s' "$BEFORE" | jq -e '.totalManualExpenses == 30' >/dev/null || cv_fail "expected starting manual total 30 got $BEFORE" $LINENO
cv_http GET /api/expenses 200 -H "X-User-Id: $RIDER"
VERSION="$(printf '%s' "$CV_HTTP_BODY" | jq -r --argjson id "$EDIT_ID" '.expenses[] | select(.expenseId == $id) | .version')"

# When
cv_step When "the rider edits the 20.00 expense to 75.50" $LINENO
cv_http PUT "/api/expenses/$EDIT_ID" "{\"expenseDate\":\"2026-03-01T00:00:00\",\"amount\":75.50,\"notes\":null,\"expectedVersion\":${VERSION}}" -H "X-User-Id: $RIDER"
[ "$CV_HTTP_STATUS" = "200" ] || cv_fail "expected 200 from edit got $CV_HTTP_STATUS: $CV_HTTP_BODY" $LINENO

# Then
cv_step Then "dashboard manual total becomes 85.50 and net position moves by the same 55.50" $LINENO
cv_http GET /api/dashboard 200 -H "X-User-Id: $RIDER"
AFTER="$(printf '%s' "$CV_HTTP_BODY" | jq -c '.totals.expenseSummary')"
printf '%s' "$AFTER" | jq -e '.totalManualExpenses == 85.5' >/dev/null || cv_fail "expected manual total 85.5 after edit got $AFTER" $LINENO
printf '%s' "$AFTER" | jq -e '.netExpenses != null and .netExpenses == (.totalManualExpenses - .oilChangeSavings)' >/dev/null \
  || cv_fail "expected net position = total - oil savings got $AFTER" $LINENO
jq -en --argjson b "$BEFORE" --argjson a "$AFTER" '($a.netExpenses - $b.netExpenses) == 55.5' >/dev/null \
  || cv_fail "expected net position to change by 55.5 (before $BEFORE, after $AFTER)" $LINENO

# Cleanup
cv_step Cleanup "delete created expenses" $LINENO
for id in "${EXP_IDS[@]}"; do cv_http DELETE "/api/expenses/$id" -H "X-User-Id: $RIDER"; done

echo "CODEVALID_TEST_ASSERTION_OK:api_87551262_15"
