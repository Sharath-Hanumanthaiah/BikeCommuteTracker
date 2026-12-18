#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

# Remove an expense's receipt: expense stays in history with no receipt.
BASE_URL="${BASE_URL:-http://app:6713}"
CASE_ID="api_87551262_13"
SUFFIX="$(date +%s%N)"
TMP="$(mktemp -d)"
EXPENSE_ID=""

signup() {
  cv_http POST /api/users/signup "{\"name\":\"$1\",\"pin\":\"4821\"}"
  [ "$CV_HTTP_STATUS" = "201" ] || cv_fail "expected signup 201 got $CV_HTTP_STATUS" $LINENO
  USER_ID="$(printf '%s' "$CV_HTTP_BODY" | jq -r '.userId')"
  [[ "$USER_ID" =~ ^[0-9]+$ ]] || cv_fail "expected numeric userId got $USER_ID" $LINENO
}

# Given
cv_step Given "a rider with an expense that has a receipt" $LINENO
signup "exp13_${SUFFIX}"
RIDER="$USER_ID"
{ printf 'JPEG-RECEIPT\n'; head -c 4096 /dev/urandom | base64 -w0; printf '\nEND\n'; } > "$TMP/r.jpg"
cv_http POST /api/expenses -H "X-User-Id: $RIDER" -F "expenseDate=2026-06-15" -F "amount=31.00" -F "notes=has receipt" \
  -F "receipt=@$TMP/r.jpg;type=image/jpeg;filename=r.jpg"
[ "$CV_HTTP_STATUS" = "201" ] || cv_fail "expected 201 creating expense got $CV_HTTP_STATUS: $CV_HTTP_BODY" $LINENO
printf '%s' "$CV_HTTP_BODY" | jq -e '.receiptAttached == true' >/dev/null || cv_fail "expected receipt attached got $CV_HTTP_BODY" $LINENO
EXPENSE_ID="$(printf '%s' "$CV_HTTP_BODY" | jq -r '.expenseId')"
cv_http GET "/api/expenses/$EXPENSE_ID/receipt" 200 -H "X-User-Id: $RIDER"

# When
cv_step When "the rider removes the receipt" $LINENO
cv_http DELETE "/api/expenses/$EXPENSE_ID/receipt" -H "X-User-Id: $RIDER"
[[ "$CV_HTTP_STATUS" =~ ^20[04]$ ]] || cv_fail "expected 200/204 removing receipt got $CV_HTTP_STATUS: $CV_HTTP_BODY" $LINENO

# Then
cv_step Then "the expense remains in history without a receipt" $LINENO
cv_http GET /api/expenses 200 -H "X-User-Id: $RIDER"
ROW="$(printf '%s' "$CV_HTTP_BODY" | jq -c --argjson id "$EXPENSE_ID" '.expenses[] | select(.expenseId == $id)')"
[ -n "$ROW" ] || cv_fail "expected expense $EXPENSE_ID still in history got $CV_HTTP_BODY" $LINENO
printf '%s' "$ROW" | jq -e '.hasReceipt == false and .amount == 31 and .notes == "has receipt"' >/dev/null \
  || cv_fail "expected expense kept with hasReceipt false got $ROW" $LINENO
cv_http GET "/api/expenses/$EXPENSE_ID/receipt" -H "X-User-Id: $RIDER"
[ "$CV_HTTP_STATUS" = "404" ] || cv_fail "expected receipt no longer served (404) got $CV_HTTP_STATUS" $LINENO

# Cleanup
cv_step Cleanup "delete the expense and temp files" $LINENO
if [ -n "$EXPENSE_ID" ]; then cv_http DELETE "/api/expenses/$EXPENSE_ID" -H "X-User-Id: $RIDER"; fi
rm -rf "$TMP"

echo "CODEVALID_TEST_ASSERTION_OK:api_87551262_13"
