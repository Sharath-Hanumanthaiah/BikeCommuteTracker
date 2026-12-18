#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

# Valid PNG receipt (< 5 MB) is attached to a new expense and the user is told so.
BASE_URL="${BASE_URL:-http://app:6713}"
CASE_ID="api_87551262_4"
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
cv_step Given "a signed-up rider and a small PNG receipt file" $LINENO
signup "exp4_${SUFFIX}"
RIDER="$USER_ID"
{ printf 'PNG-RECEIPT\n'; head -c 20480 /dev/urandom | base64 -w0; } > "$TMP/receipt.png"
WANT_SHA="$(sha256sum "$TMP/receipt.png" | cut -d' ' -f1)"

# When
cv_step When "the rider records an expense with the PNG receipt" $LINENO
cv_http POST /api/expenses -H "X-User-Id: $RIDER" -F "expenseDate=2026-05-10" -F "amount=64.00" \
  -F "receipt=@$TMP/receipt.png;type=image/png;filename=receipt.png"
[ "$CV_HTTP_STATUS" = "201" ] || cv_fail "expected 201 recording expense with PNG got $CV_HTTP_STATUS: $CV_HTTP_BODY" $LINENO
EXPENSE_ID="$(printf '%s' "$CV_HTTP_BODY" | jq -r '.expenseId')"
CREATE_BODY="$CV_HTTP_BODY"

# Then
cv_step Then "the response says the receipt was attached and the receipt can be read back" $LINENO
printf '%s' "$CREATE_BODY" | jq -e '.receiptAttached == true' >/dev/null || cv_fail "expected receiptAttached true got $CREATE_BODY" $LINENO
printf '%s' "$CREATE_BODY" | jq -e '.receiptError == null' >/dev/null || cv_fail "expected no receiptError got $CREATE_BODY" $LINENO
cv_http GET /api/expenses 200 -H "X-User-Id: $RIDER"
printf '%s' "$CV_HTTP_BODY" | jq -e --argjson id "$EXPENSE_ID" 'any(.expenses[]; .expenseId == $id and .hasReceipt == true)' >/dev/null \
  || cv_fail "expected expense $EXPENSE_ID with hasReceipt true in history got $CV_HTTP_BODY" $LINENO
cv_http GET "/api/expenses/$EXPENSE_ID/receipt" 200 -H "X-User-Id: $RIDER"
GOT_SHA="$(sha256sum "$CV_HTTP_BODY_FILE" | cut -d' ' -f1)"
[ "$GOT_SHA" = "$WANT_SHA" ] || cv_fail "expected stored receipt sha $WANT_SHA got $GOT_SHA" $LINENO
grep -qi '^content-type: image/png' "$CV_HTTP_HEADERS_FILE" || cv_fail "expected receipt content-type image/png got $(grep -i content-type "$CV_HTTP_HEADERS_FILE")" $LINENO

# Cleanup
cv_step Cleanup "delete the created expense and temp files" $LINENO
if [ -n "$EXPENSE_ID" ]; then cv_http DELETE "/api/expenses/$EXPENSE_ID" -H "X-User-Id: $RIDER"; fi
rm -rf "$TMP"

echo "CODEVALID_TEST_ASSERTION_OK:api_87551262_4"
