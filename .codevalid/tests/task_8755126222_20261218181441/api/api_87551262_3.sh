#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

# Optional note is saved with the expense; an expense without a note is accepted too.
BASE_URL="${BASE_URL:-http://app:6713}"
CASE_ID="api_87551262_3"
SUFFIX="$(date +%s%N)"
IDS=()

signup() {
  cv_http POST /api/users/signup "{\"name\":\"$1\",\"pin\":\"4821\"}"
  [ "$CV_HTTP_STATUS" = "201" ] || cv_fail "expected signup 201 got $CV_HTTP_STATUS" $LINENO
  USER_ID="$(printf '%s' "$CV_HTTP_BODY" | jq -r '.userId')"
  [[ "$USER_ID" =~ ^[0-9]+$ ]] || cv_fail "expected numeric userId got $USER_ID" $LINENO
}

# Given
cv_step Given "a signed-up rider" $LINENO
signup "exp3_${SUFFIX}"
RIDER="$USER_ID"
NOTE="New chain and lube ${SUFFIX}"

# When
cv_step When "the rider records one expense with a note and one without" $LINENO
cv_http POST /api/expenses -H "X-User-Id: $RIDER" -F "expenseDate=2026-04-01" -F "amount=35.50" -F "notes=${NOTE}"
[ "$CV_HTTP_STATUS" = "201" ] || cv_fail "expected 201 for expense with note got $CV_HTTP_STATUS: $CV_HTTP_BODY" $LINENO
WITH_NOTE_ID="$(printf '%s' "$CV_HTTP_BODY" | jq -r '.expenseId')"; IDS+=("$WITH_NOTE_ID")
cv_http POST /api/expenses -H "X-User-Id: $RIDER" -F "expenseDate=2026-04-02" -F "amount=12.00"
[ "$CV_HTTP_STATUS" = "201" ] || cv_fail "expected 201 for expense without note got $CV_HTTP_STATUS: $CV_HTTP_BODY" $LINENO
NO_NOTE_ID="$(printf '%s' "$CV_HTTP_BODY" | jq -r '.expenseId')"; IDS+=("$NO_NOTE_ID")

# Then
cv_step Then "history returns the note on the first expense and none on the second" $LINENO
cv_http GET /api/expenses 200 -H "X-User-Id: $RIDER"
GOT_NOTE="$(printf '%s' "$CV_HTTP_BODY" | jq -r --argjson id "$WITH_NOTE_ID" '.expenses[] | select(.expenseId == $id) | .notes')"
[ "$GOT_NOTE" = "$NOTE" ] || cv_fail "expected note '$NOTE' got '$GOT_NOTE'" $LINENO
ROW2="$(printf '%s' "$CV_HTTP_BODY" | jq -c --argjson id "$NO_NOTE_ID" '.expenses[] | select(.expenseId == $id)')"
[ -n "$ROW2" ] || cv_fail "expected expense without note $NO_NOTE_ID in history got $CV_HTTP_BODY" $LINENO
printf '%s' "$ROW2" | jq -e '(.notes // "") == ""' >/dev/null || cv_fail "expected empty note got $ROW2" $LINENO

# Cleanup
cv_step Cleanup "delete created expenses" $LINENO
for id in "${IDS[@]}"; do cv_http DELETE "/api/expenses/$id" -H "X-User-Id: $RIDER"; done

echo "CODEVALID_TEST_ASSERTION_OK:api_87551262_3"
