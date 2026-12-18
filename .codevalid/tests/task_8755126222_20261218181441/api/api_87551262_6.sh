#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

# Receipt of exactly 5 MB accepted; receipt just over 5 MB refused and not stored/attached.
BASE_URL="${BASE_URL:-http://app:6713}"
CASE_ID="api_87551262_6"
SUFFIX="$(date +%s%N)"
TMP="$(mktemp -d)"
LIMIT=$((5 * 1024 * 1024))

signup() {
  cv_http POST /api/users/signup "{\"name\":\"$1\",\"pin\":\"4821\"}"
  [ "$CV_HTTP_STATUS" = "201" ] || cv_fail "expected signup 201 got $CV_HTTP_STATUS" $LINENO
  USER_ID="$(printf '%s' "$CV_HTTP_BODY" | jq -r '.userId')"
  [[ "$USER_ID" =~ ^[0-9]+$ ]] || cv_fail "expected numeric userId got $USER_ID" $LINENO
}

# Given
cv_step Given "a rider, an expense without receipt, and PDF files of exactly 5 MB and 5 MB + 1 byte" $LINENO
signup "exp6_${SUFFIX}"
RIDER="$USER_ID"
{ printf '%%PDF-1.4\n'; head -c $((LIMIT - 9)) /dev/zero; } > "$TMP/exact.pdf"
{ printf '%%PDF-1.4\n'; head -c $((LIMIT - 8)) /dev/zero; } > "$TMP/over.pdf"
[ "$(stat -c %s "$TMP/exact.pdf")" = "$LIMIT" ] || cv_fail "expected exact file of $LIMIT bytes got $(stat -c %s "$TMP/exact.pdf")" $LINENO
[ "$(stat -c %s "$TMP/over.pdf")" = "$((LIMIT + 1))" ] || cv_fail "expected oversized file of $((LIMIT + 1)) bytes" $LINENO
cv_http POST /api/expenses -H "X-User-Id: $RIDER" -F "expenseDate=2026-07-01" -F "amount=9.00"
[ "$CV_HTTP_STATUS" = "201" ] || cv_fail "expected 201 creating base expense got $CV_HTTP_STATUS" $LINENO
BASE_ID="$(printf '%s' "$CV_HTTP_BODY" | jq -r '.expenseId')"

# When
cv_step When "the rider uploads the 5 MB receipt, then tries the oversized one on a new and an existing expense" $LINENO
cv_http POST /api/expenses -H "X-User-Id: $RIDER" -F "expenseDate=2026-07-02" -F "amount=11.00" -F "notes=exact-$SUFFIX" \
  -F "receipt=@$TMP/exact.pdf;type=application/pdf;filename=exact.pdf"
EXACT_STATUS="$CV_HTTP_STATUS"; EXACT_BODY="$CV_HTTP_BODY"
cv_http POST /api/expenses -H "X-User-Id: $RIDER" -F "expenseDate=2026-07-03" -F "amount=13.00" -F "notes=over-$SUFFIX" \
  -F "receipt=@$TMP/over.pdf;type=application/pdf;filename=over.pdf"
OVER_POST_STATUS="$CV_HTTP_STATUS"
cv_http PUT "/api/expenses/$BASE_ID/receipt" -H "X-User-Id: $RIDER" -F "receipt=@$TMP/over.pdf;type=application/pdf;filename=over.pdf"
OVER_PUT_STATUS="$CV_HTTP_STATUS"

# Then
cv_step Then "the 5 MB receipt is attached and the oversized one is refused and attached nowhere" $LINENO
[ "$EXACT_STATUS" = "201" ] || cv_fail "expected 201 for exactly 5 MB receipt got $EXACT_STATUS: $EXACT_BODY" $LINENO
printf '%s' "$EXACT_BODY" | jq -e '.receiptAttached == true' >/dev/null || cv_fail "expected 5 MB receipt attached got $EXACT_BODY" $LINENO
[[ "$OVER_POST_STATUS" =~ ^4[0-9][0-9]$ ]] || cv_fail "expected 4xx for oversized receipt on new expense got $OVER_POST_STATUS" $LINENO
[[ "$OVER_PUT_STATUS" =~ ^4[0-9][0-9]$ ]] || cv_fail "expected 4xx for oversized receipt on existing expense got $OVER_PUT_STATUS" $LINENO
cv_http GET /api/expenses 200 -H "X-User-Id: $RIDER"
HIST="$CV_HTTP_BODY"
printf '%s' "$HIST" | jq -e --arg n "over-$SUFFIX" 'all(.expenses[]; (.notes != $n) or (.hasReceipt == false))' >/dev/null \
  || cv_fail "expected oversized receipt not attached to any expense got $HIST" $LINENO
printf '%s' "$HIST" | jq -e --argjson id "$BASE_ID" 'any(.expenses[]; .expenseId == $id and .hasReceipt == false)' >/dev/null \
  || cv_fail "expected existing expense $BASE_ID to stay without receipt got $HIST" $LINENO
cv_http GET "/api/expenses/$BASE_ID/receipt" -H "X-User-Id: $RIDER"
[ "$CV_HTTP_STATUS" != "200" ] || cv_fail "expected no stored receipt for $BASE_ID got 200 with $(stat -c %s "$CV_HTTP_BODY_FILE") bytes" $LINENO

# Cleanup
cv_step Cleanup "delete created expenses and temp files" $LINENO
for id in $(printf '%s' "$HIST" | jq -r '.expenses[].expenseId'); do cv_http DELETE "/api/expenses/$id" -H "X-User-Id: $RIDER"; done
rm -rf "$TMP"

echo "CODEVALID_TEST_ASSERTION_OK:api_87551262_6"
