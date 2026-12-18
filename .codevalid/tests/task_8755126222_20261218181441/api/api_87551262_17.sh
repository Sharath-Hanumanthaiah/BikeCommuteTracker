#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

# Security (BOLA): user B cannot edit, delete, replace or remove the receipt of user A's expense.
BASE_URL="${BASE_URL:-http://app:6713}"
CASE_ID="api_87551262_17"
SUFFIX="$(date +%s%N)"
TMP="$(mktemp -d)"
A_EXPENSE_ID=""

signup() {
  cv_http POST /api/users/signup "{\"name\":\"$1\",\"pin\":\"4821\"}"
  [ "$CV_HTTP_STATUS" = "201" ] || cv_fail "expected signup 201 got $CV_HTTP_STATUS" $LINENO
  USER_ID="$(printf '%s' "$CV_HTTP_BODY" | jq -r '.userId')"
  [[ "$USER_ID" =~ ^[0-9]+$ ]] || cv_fail "expected numeric userId got $USER_ID" $LINENO
}

# Given
cv_step Given "user A with an expense and receipt, and a second user B" $LINENO
signup "exp17a_${SUFFIX}"; USER_A="$USER_ID"
signup "exp17b_${SUFFIX}"; USER_B="$USER_ID"
{ printf 'PNG-RECEIPT\n'; head -c 4096 /dev/urandom | base64 -w0; } > "$TMP/a.png"
{ printf '%%PDF-1.4\n'; head -c 2048 /dev/urandom | base64 -w0; } > "$TMP/b.pdf"
A_SHA="$(sha256sum "$TMP/a.png" | cut -d' ' -f1)"
cv_http POST /api/expenses -H "X-User-Id: $USER_A" -F "expenseDate=2026-02-20" -F "amount=55.00" -F "notes=A original" \
  -F "receipt=@$TMP/a.png;type=image/png;filename=a.png"
[ "$CV_HTTP_STATUS" = "201" ] || cv_fail "expected 201 creating A's expense got $CV_HTTP_STATUS: $CV_HTTP_BODY" $LINENO
printf '%s' "$CV_HTTP_BODY" | jq -e '.receiptAttached == true' >/dev/null || cv_fail "expected A's receipt attached got $CV_HTTP_BODY" $LINENO
A_EXPENSE_ID="$(printf '%s' "$CV_HTTP_BODY" | jq -r '.expenseId')"
cv_http GET /api/expenses 200 -H "X-User-Id: $USER_A"
BEFORE="$(printf '%s' "$CV_HTTP_BODY" | jq -c --argjson id "$A_EXPENSE_ID" '.expenses[] | select(.expenseId == $id) | {expenseDate, amount, notes, hasReceipt, version}')"
VERSION="$(printf '%s' "$BEFORE" | jq -r '.version')"

# When
cv_step When "user B tries to edit, replace the receipt of, remove the receipt from, and delete A's expense" $LINENO
cv_http PUT "/api/expenses/$A_EXPENSE_ID" "{\"expenseDate\":\"2026-02-21T00:00:00\",\"amount\":1.00,\"notes\":\"hacked by B\",\"expectedVersion\":${VERSION}}" -H "X-User-Id: $USER_B"
EDIT_STATUS="$CV_HTTP_STATUS"
cv_http PUT "/api/expenses/$A_EXPENSE_ID/receipt" -H "X-User-Id: $USER_B" -F "receipt=@$TMP/b.pdf;type=application/pdf;filename=b.pdf"
REPLACE_STATUS="$CV_HTTP_STATUS"
cv_http DELETE "/api/expenses/$A_EXPENSE_ID/receipt" -H "X-User-Id: $USER_B"
REMOVE_STATUS="$CV_HTTP_STATUS"
cv_http DELETE "/api/expenses/$A_EXPENSE_ID" -H "X-User-Id: $USER_B"
DELETE_STATUS="$CV_HTTP_STATUS"
echo "B attempts: edit=$EDIT_STATUS replace=$REPLACE_STATUS remove=$REMOVE_STATUS delete=$DELETE_STATUS"

# Then
cv_step Then "A's expense and its original receipt are unchanged when A reads them back" $LINENO
cv_http GET /api/expenses 200 -H "X-User-Id: $USER_A"
AFTER="$(printf '%s' "$CV_HTTP_BODY" | jq -c --argjson id "$A_EXPENSE_ID" '.expenses[] | select(.expenseId == $id) | {expenseDate, amount, notes, hasReceipt, version}')"
[ -n "$AFTER" ] || cv_fail "expected A's expense $A_EXPENSE_ID still in A's history (B deleted it, status $DELETE_STATUS)" $LINENO
[ "$AFTER" = "$BEFORE" ] || cv_fail "expected A's expense unchanged $BEFORE got $AFTER" $LINENO
cv_http GET "/api/expenses/$A_EXPENSE_ID/receipt" -H "X-User-Id: $USER_A"
[ "$CV_HTTP_STATUS" = "200" ] || cv_fail "expected A's receipt still served (200) got $CV_HTTP_STATUS (B remove=$REMOVE_STATUS replace=$REPLACE_STATUS)" $LINENO
GOT_SHA="$(sha256sum "$CV_HTTP_BODY_FILE" | cut -d' ' -f1)"
[ "$GOT_SHA" = "$A_SHA" ] || cv_fail "expected A's original receipt sha $A_SHA got $GOT_SHA" $LINENO

# Cleanup
cv_step Cleanup "delete A's expense and temp files" $LINENO
if [ -n "$A_EXPENSE_ID" ]; then cv_http DELETE "/api/expenses/$A_EXPENSE_ID" -H "X-User-Id: $USER_A"; fi
rm -rf "$TMP"

echo "CODEVALID_TEST_ASSERTION_OK:api_87551262_17"
