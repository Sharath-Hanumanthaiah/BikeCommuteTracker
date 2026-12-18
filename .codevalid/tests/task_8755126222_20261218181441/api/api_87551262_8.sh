#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

# Filter history by date range (boundaries inclusive).
BASE_URL="${BASE_URL:-http://app:6713}"
CASE_ID="api_87551262_8"
SUFFIX="$(date +%s%N)"
IDS=()

signup() {
  cv_http POST /api/users/signup "{\"name\":\"$1\",\"pin\":\"4821\"}"
  [ "$CV_HTTP_STATUS" = "201" ] || cv_fail "expected signup 201 got $CV_HTTP_STATUS" $LINENO
  USER_ID="$(printf '%s' "$CV_HTTP_BODY" | jq -r '.userId')"
  [[ "$USER_ID" =~ ^[0-9]+$ ]] || cv_fail "expected numeric userId got $USER_ID" $LINENO
}

create_expense() {
  cv_http POST /api/expenses -H "X-User-Id: $1" -F "expenseDate=$2" -F "amount=$3"
  [ "$CV_HTTP_STATUS" = "201" ] || cv_fail "expected 201 creating expense on $2 got $CV_HTTP_STATUS: $CV_HTTP_BODY" $LINENO
  EXPENSE_ID="$(printf '%s' "$CV_HTTP_BODY" | jq -r '.expenseId')"
  IDS+=("$EXPENSE_ID")
}

# Given
cv_step Given "a rider with expenses dated before, on, inside and after the filter range" $LINENO
signup "exp8_${SUFFIX}"
RIDER="$USER_ID"
create_expense "$RIDER" 2026-01-10 10; ID_BEFORE="$EXPENSE_ID"
create_expense "$RIDER" 2026-01-15 15; ID_START="$EXPENSE_ID"
create_expense "$RIDER" 2026-01-17 17; ID_INSIDE="$EXPENSE_ID"
create_expense "$RIDER" 2026-01-20 20; ID_END="$EXPENSE_ID"
create_expense "$RIDER" 2026-01-25 25; ID_AFTER="$EXPENSE_ID"

# When
cv_step When "the rider requests history filtered to 2026-01-15..2026-01-20" $LINENO
cv_http GET "/api/expenses?startDate=2026-01-15&endDate=2026-01-20" -H "X-User-Id: $RIDER"
[ "$CV_HTTP_STATUS" = "200" ] || cv_fail "expected 200 from filtered history got $CV_HTTP_STATUS" $LINENO
FILTERED="$CV_HTTP_BODY"

# Then
cv_step Then "only expenses within the range (boundaries included) are returned" $LINENO
GOT="$(printf '%s' "$FILTERED" | jq -c '[.expenses[].expenseId] | sort')"
WANT="$(jq -cn --argjson a "$ID_START" --argjson b "$ID_INSIDE" --argjson c "$ID_END" '[$a,$b,$c] | sort')"
[ "$GOT" = "$WANT" ] || cv_fail "expected ids $WANT in filtered history got $GOT" $LINENO
for out in "$ID_BEFORE" "$ID_AFTER"; do
  printf '%s' "$FILTERED" | jq -e --argjson id "$out" 'any(.expenses[]; .expenseId == $id) | not' >/dev/null \
    || cv_fail "expected expense $out outside range to be excluded got $GOT" $LINENO
done
printf '%s' "$FILTERED" | jq -e 'all(.expenses[]; .expenseDate >= "2026-01-15" and .expenseDate < "2026-01-21")' >/dev/null \
  || cv_fail "expected all expense dates within range got $(printf '%s' "$FILTERED" | jq -c '[.expenses[].expenseDate]')" $LINENO

# Cleanup
cv_step Cleanup "delete created expenses" $LINENO
for id in "${IDS[@]}"; do cv_http DELETE "/api/expenses/$id" -H "X-User-Id: $RIDER"; done

echo "CODEVALID_TEST_ASSERTION_OK:api_87551262_8"
