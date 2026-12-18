#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

# Replace an expense's receipt; disallowed-format or >5 MB replacements are refused and the existing receipt stays.
BASE_URL="${BASE_URL:-http://app:6713}"
CASE_ID="api_87551262_12"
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
cv_step Given "a rider with an expense that has a PNG receipt, plus replacement files" $LINENO
signup "exp12_${SUFFIX}"
RIDER="$USER_ID"
{ printf 'PNG-RECEIPT\n'; head -c 4096 /dev/urandom | base64 -w0; } > "$TMP/old.png"
{ printf '%%PDF-1.4\n'; head -c 6000 /dev/urandom | base64 -w0; printf '\n%%%%EOF\n'; } > "$TMP/new.pdf"
{ printf 'GIF89a'; head -c 4096 /dev/urandom | base64 -w0; } > "$TMP/bad.gif"
{ printf 'JPEG-RECEIPT\n'; head -c $((5 * 1024 * 1024)) /dev/zero; } > "$TMP/huge.jpg"
NEW_SHA="$(sha256sum "$TMP/new.pdf" | cut -d' ' -f1)"
cv_http POST /api/expenses -H "X-User-Id: $RIDER" -F "expenseDate=2026-05-05" -F "amount=40.00" \
  -F "receipt=@$TMP/old.png;type=image/png;filename=old.png"
[ "$CV_HTTP_STATUS" = "201" ] || cv_fail "expected 201 creating expense with receipt got $CV_HTTP_STATUS: $CV_HTTP_BODY" $LINENO
printf '%s' "$CV_HTTP_BODY" | jq -e '.receiptAttached == true' >/dev/null || cv_fail "expected initial receipt attached got $CV_HTTP_BODY" $LINENO
EXPENSE_ID="$(printf '%s' "$CV_HTTP_BODY" | jq -r '.expenseId')"

# When
cv_step When "the rider replaces the receipt with a PDF, then tries a GIF and a >5 MB JPEG" $LINENO
cv_http PUT "/api/expenses/$EXPENSE_ID/receipt" -H "X-User-Id: $RIDER" -F "receipt=@$TMP/new.pdf;type=application/pdf;filename=new.pdf"
REPLACE_STATUS="$CV_HTTP_STATUS"
cv_http PUT "/api/expenses/$EXPENSE_ID/receipt" -H "X-User-Id: $RIDER" -F "receipt=@$TMP/bad.gif;type=image/gif;filename=bad.gif"
GIF_STATUS="$CV_HTTP_STATUS"
cv_http PUT "/api/expenses/$EXPENSE_ID/receipt" -H "X-User-Id: $RIDER" -F "receipt=@$TMP/huge.jpg;type=image/jpeg;filename=huge.jpg"
HUGE_STATUS="$CV_HTTP_STATUS"

# Then
cv_step Then "the expense serves the new PDF receipt; invalid replacements were refused and left it in place" $LINENO
[[ "$REPLACE_STATUS" =~ ^20[04]$ ]] || cv_fail "expected 200/204 replacing receipt got $REPLACE_STATUS" $LINENO
[[ "$GIF_STATUS" =~ ^4[0-9][0-9]$ ]] || cv_fail "expected 4xx for GIF replacement got $GIF_STATUS" $LINENO
[[ "$HUGE_STATUS" =~ ^4[0-9][0-9]$ ]] || cv_fail "expected 4xx for >5 MB replacement got $HUGE_STATUS" $LINENO
cv_http GET "/api/expenses/$EXPENSE_ID/receipt" 200 -H "X-User-Id: $RIDER"
GOT_SHA="$(sha256sum "$CV_HTTP_BODY_FILE" | cut -d' ' -f1)"
[ "$GOT_SHA" = "$NEW_SHA" ] || cv_fail "expected receipt to be the new PDF (sha $NEW_SHA) got sha $GOT_SHA" $LINENO
grep -qi '^content-type: application/pdf' "$CV_HTTP_HEADERS_FILE" || cv_fail "expected content-type application/pdf got $(grep -i content-type "$CV_HTTP_HEADERS_FILE")" $LINENO
cv_http GET /api/expenses 200 -H "X-User-Id: $RIDER"
printf '%s' "$CV_HTTP_BODY" | jq -e --argjson id "$EXPENSE_ID" 'any(.expenses[]; .expenseId == $id and .hasReceipt == true)' >/dev/null \
  || cv_fail "expected expense $EXPENSE_ID still has a receipt got $CV_HTTP_BODY" $LINENO

# Cleanup
cv_step Cleanup "delete the expense and temp files" $LINENO
if [ -n "$EXPENSE_ID" ]; then cv_http DELETE "/api/expenses/$EXPENSE_ID" -H "X-User-Id: $RIDER"; fi
rm -rf "$TMP"

echo "CODEVALID_TEST_ASSERTION_OK:api_87551262_12"
