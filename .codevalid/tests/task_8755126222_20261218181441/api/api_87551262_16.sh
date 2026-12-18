#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

# Security (BOLA): user B cannot see user A's expenses, receipts or dashboard totals.
BASE_URL="${BASE_URL:-http://app:6713}"
CASE_ID="api_87551262_16"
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
cv_step Given "user A with an expense and receipt, and user B with no expenses" $LINENO
signup "exp16a_${SUFFIX}"; USER_A="$USER_ID"
signup "exp16b_${SUFFIX}"; USER_B="$USER_ID"
A_NOTE="secret-A-${SUFFIX}"
{ printf '%%PDF-1.4\n'; printf 'A-private-receipt-%s\n' "$SUFFIX"; head -c 2048 /dev/urandom | base64 -w0; } > "$TMP/a.pdf"
cv_http POST /api/expenses -H "X-User-Id: $USER_A" -F "expenseDate=2026-01-15" -F "amount=99.99" -F "notes=${A_NOTE}" \
  -F "receipt=@$TMP/a.pdf;type=application/pdf;filename=a.pdf"
[ "$CV_HTTP_STATUS" = "201" ] || cv_fail "expected 201 creating A's expense got $CV_HTTP_STATUS: $CV_HTTP_BODY" $LINENO
printf '%s' "$CV_HTTP_BODY" | jq -e '.receiptAttached == true' >/dev/null || cv_fail "expected A's receipt attached got $CV_HTTP_BODY" $LINENO
A_EXPENSE_ID="$(printf '%s' "$CV_HTTP_BODY" | jq -r '.expenseId')"

# When
cv_step When "user B requests the expense history, A's receipt, and the dashboard" $LINENO
cv_http GET "/api/expenses?startDate=2026-01-01&endDate=2026-12-31" -H "X-User-Id: $USER_B"
B_HIST_STATUS="$CV_HTTP_STATUS"; B_HIST="$CV_HTTP_BODY"
cv_http GET /api/expenses -H "X-User-Id: $USER_B"
B_ALL="$CV_HTTP_BODY"
cv_http GET "/api/expenses/$A_EXPENSE_ID/receipt" -H "X-User-Id: $USER_B"
B_RECEIPT_STATUS="$CV_HTTP_STATUS"; B_RECEIPT_BODY="$CV_HTTP_BODY"
cv_http GET /api/dashboard -H "X-User-Id: $USER_B"
B_DASH_STATUS="$CV_HTTP_STATUS"; B_DASH="$CV_HTTP_BODY"

# Then
cv_step Then "none of A's expenses, receipt content or totals reach user B" $LINENO
[ "$B_HIST_STATUS" = "200" ] || cv_fail "expected B's own history to load (200) got $B_HIST_STATUS" $LINENO
for body in "$B_HIST" "$B_ALL"; do
  printf '%s' "$body" | jq -e --argjson id "$A_EXPENSE_ID" 'any(.expenses[]; .expenseId == $id) | not' >/dev/null \
    || cv_fail "expected A's expense $A_EXPENSE_ID not in B's history got $body" $LINENO
  if printf '%s' "$body" | grep -q "$A_NOTE"; then cv_fail "expected A's note hidden from B but found it in $body" $LINENO; fi
  printf '%s' "$body" | jq -e '.totalAmount == 0 and .expenseCount == 0' >/dev/null || cv_fail "expected B's history totals 0 got $body" $LINENO
done
[ "$B_RECEIPT_STATUS" != "200" ] || cv_fail "expected B refused A's receipt but got 200 with content" $LINENO
if printf '%s' "$B_RECEIPT_BODY" | grep -q "A-private-receipt-${SUFFIX}"; then cv_fail "expected A's receipt bytes hidden from B but got them" $LINENO; fi
[ "$B_DASH_STATUS" = "200" ] || cv_fail "expected B's dashboard 200 got $B_DASH_STATUS" $LINENO
printf '%s' "$B_DASH" | jq -e '.totals.expenseSummary.totalManualExpenses == 0' >/dev/null \
  || cv_fail "expected B's dashboard manual total 0 got $(printf '%s' "$B_DASH" | jq -c '.totals.expenseSummary')" $LINENO
cv_prereq "A still sees own expense (sanity)" $LINENO
cv_http GET /api/expenses 200 -H "X-User-Id: $USER_A"
printf '%s' "$CV_HTTP_BODY" | jq -e --argjson id "$A_EXPENSE_ID" 'any(.expenses[]; .expenseId == $id)' >/dev/null \
  || cv_fail "expected A's expense visible to A got $CV_HTTP_BODY" $LINENO

# Cleanup
cv_step Cleanup "delete A's expense and temp files" $LINENO
if [ -n "$A_EXPENSE_ID" ]; then cv_http DELETE "/api/expenses/$A_EXPENSE_ID" -H "X-User-Id: $USER_A"; fi
rm -rf "$TMP"

echo "CODEVALID_TEST_ASSERTION_OK:api_87551262_16"
