#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

# Expense is kept when receipt storage fails, and the user is told the receipt was not attached.
# The storage failure is induced at the filesystem: the stored file name keeps the upload's
# extension, so an extension longer than the filesystem's 255-byte name limit makes the
# write fail with an I/O error (ENAMETOOLONG) while the receipt itself is a valid small PNG.
BASE_URL="${BASE_URL:-http://app:6713}"
CASE_ID="api_87551262_7"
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
cv_step Given "a rider and a valid PNG receipt whose storage location cannot be written" $LINENO
signup "exp7_${SUFFIX}"
RIDER="$USER_ID"
{ printf 'PNG-RECEIPT\n'; head -c 2048 /dev/urandom | base64 -w0; } > "$TMP/r.png"
LONG_EXT="$(head -c 300 /dev/zero | tr '\0' 'p')"
UNWRITABLE_NAME="receipt.${LONG_EXT}"

# When
cv_step When "the rider records an expense with the receipt while storage fails" $LINENO
cv_http POST /api/expenses -H "X-User-Id: $RIDER" -F "expenseDate=2026-08-01" -F "amount=27.30" -F "notes=storefail-$SUFFIX" \
  -F "receipt=@$TMP/r.png;type=image/png;filename=${UNWRITABLE_NAME}"
CREATE_STATUS="$CV_HTTP_STATUS"; CREATE_BODY="$CV_HTTP_BODY"

# Then
cv_step Then "the expense is saved without a receipt and the response says the receipt was not attached" $LINENO
[ "$CREATE_STATUS" = "201" ] || cv_fail "expected expense saved (201) despite receipt storage failure got $CREATE_STATUS: $CREATE_BODY" $LINENO
EXPENSE_ID="$(printf '%s' "$CREATE_BODY" | jq -r '.expenseId')"
printf '%s' "$CREATE_BODY" | jq -e '.receiptAttached == false' >/dev/null || cv_fail "expected receiptAttached false got $CREATE_BODY" $LINENO
printf '%s' "$CREATE_BODY" | jq -e '(.receiptError // "") | length > 0' >/dev/null || cv_fail "expected a receiptError message telling the user got $CREATE_BODY" $LINENO
cv_http GET /api/expenses 200 -H "X-User-Id: $RIDER"
ROW="$(printf '%s' "$CV_HTTP_BODY" | jq -c --argjson id "$EXPENSE_ID" '.expenses[] | select(.expenseId == $id)')"
[ -n "$ROW" ] || cv_fail "expected expense $EXPENSE_ID in history got $CV_HTTP_BODY" $LINENO
printf '%s' "$ROW" | jq -e '.amount == 27.3 and .hasReceipt == false' >/dev/null || cv_fail "expected amount 27.3 and no receipt got $ROW" $LINENO

# Cleanup
cv_step Cleanup "delete the created expense and temp files" $LINENO
if [ -n "$EXPENSE_ID" ] && [ "$EXPENSE_ID" != "null" ]; then cv_http DELETE "/api/expenses/$EXPENSE_ID" -H "X-User-Id: $RIDER"; fi
rm -rf "$TMP"

echo "CODEVALID_TEST_ASSERTION_OK:api_87551262_7"
