#!/usr/bin/env bash
set -euo pipefail
source "${CODEVALID_ROOT:-.}/.codevalid/lib/cv.sh"

# JPEG, WEBP and PDF receipts are accepted; GIF and plain-text receipts are refused and not attached.
BASE_URL="${BASE_URL:-http://app:6713}"
CASE_ID="api_87551262_5"
SUFFIX="$(date +%s%N)"
TMP="$(mktemp -d)"
IDS=()

signup() {
  cv_http POST /api/users/signup "{\"name\":\"$1\",\"pin\":\"4821\"}"
  [ "$CV_HTTP_STATUS" = "201" ] || cv_fail "expected signup 201 got $CV_HTTP_STATUS" $LINENO
  USER_ID="$(printf '%s' "$CV_HTTP_BODY" | jq -r '.userId')"
  [[ "$USER_ID" =~ ^[0-9]+$ ]] || cv_fail "expected numeric userId got $USER_ID" $LINENO
}

# Given
cv_step Given "a rider, an existing expense without receipt, and receipt files in several formats" $LINENO
signup "exp5_${SUFFIX}"
RIDER="$USER_ID"
{ printf 'JPEG-RECEIPT\n'; head -c 4096 /dev/urandom | base64 -w0; printf '\nEND\n'; } > "$TMP/r.jpg"
{ printf 'WEBP-RECEIPT\n'; head -c 4096 /dev/urandom | base64 -w0; } > "$TMP/r.webp"
{ printf '%%PDF-1.4\n'; head -c 4096 /dev/urandom | base64 -w0; printf '\n%%%%EOF\n'; } > "$TMP/r.pdf"
{ printf 'GIF89a'; head -c 4096 /dev/urandom | base64 -w0; } > "$TMP/r.gif"
printf 'plain text receipt %s\n' "$SUFFIX" > "$TMP/r.txt"
cv_http POST /api/expenses -H "X-User-Id: $RIDER" -F "expenseDate=2026-06-01" -F "amount=5.00"
[ "$CV_HTTP_STATUS" = "201" ] || cv_fail "expected 201 creating base expense got $CV_HTTP_STATUS: $CV_HTTP_BODY" $LINENO
BASE_ID="$(printf '%s' "$CV_HTTP_BODY" | jq -r '.expenseId')"; IDS+=("$BASE_ID")

# When
cv_step When "the rider records expenses with JPEG, WEBP, PDF, GIF and TXT receipts and attaches a TXT to the existing expense" $LINENO
declare -A STATUS ATTACHED EID
for spec in "jpg:image/jpeg" "webp:image/webp" "pdf:application/pdf" "gif:image/gif" "txt:text/plain"; do
  ext="${spec%%:*}"; mime="${spec#*:}"
  cv_http POST /api/expenses -H "X-User-Id: $RIDER" -F "expenseDate=2026-06-02" -F "amount=7.00" -F "notes=fmt-$ext-$SUFFIX" \
    -F "receipt=@$TMP/r.$ext;type=$mime;filename=receipt.$ext"
  STATUS[$ext]="$CV_HTTP_STATUS"
  ATTACHED[$ext]="$(printf '%s' "$CV_HTTP_BODY" | jq -r '.receiptAttached // empty' 2>/dev/null || true)"
  EID[$ext]="$(printf '%s' "$CV_HTTP_BODY" | jq -r '.expenseId // empty' 2>/dev/null || true)"
  if [ -n "${EID[$ext]}" ]; then IDS+=("${EID[$ext]}"); fi
done
cv_http PUT "/api/expenses/$BASE_ID/receipt" -H "X-User-Id: $RIDER" -F "receipt=@$TMP/r.txt;type=text/plain;filename=receipt.txt"
PUT_TXT_STATUS="$CV_HTTP_STATUS"

# Then
cv_step Then "allowed formats are attached; GIF and TXT are refused and never attached" $LINENO
for ext in jpg webp pdf; do
  [ "${STATUS[$ext]}" = "201" ] || cv_fail "expected 201 for $ext receipt got ${STATUS[$ext]}" $LINENO
  [ "${ATTACHED[$ext]}" = "true" ] || cv_fail "expected receiptAttached true for $ext got '${ATTACHED[$ext]}'" $LINENO
  cv_http GET "/api/expenses/${EID[$ext]}/receipt" -H "X-User-Id: $RIDER"
  [ "$CV_HTTP_STATUS" = "200" ] || cv_fail "expected stored $ext receipt readable (200) got $CV_HTTP_STATUS" $LINENO
done
for ext in gif txt; do
  [[ "${STATUS[$ext]}" =~ ^4[0-9][0-9]$ ]] || cv_fail "expected 4xx refusal for $ext receipt got ${STATUS[$ext]}" $LINENO
done
[[ "$PUT_TXT_STATUS" =~ ^4[0-9][0-9]$ ]] || cv_fail "expected 4xx refusal attaching txt to existing expense got $PUT_TXT_STATUS" $LINENO
cv_http GET /api/expenses 200 -H "X-User-Id: $RIDER"
HIST="$CV_HTTP_BODY"
for ext in gif txt; do
  printf '%s' "$HIST" | jq -e --arg n "fmt-$ext-$SUFFIX" 'all(.expenses[]; (.notes != $n) or (.hasReceipt == false))' >/dev/null \
    || cv_fail "expected no $ext receipt attached to any expense got $HIST" $LINENO
done
printf '%s' "$HIST" | jq -e --argjson id "$BASE_ID" 'any(.expenses[]; .expenseId == $id and .hasReceipt == false)' >/dev/null \
  || cv_fail "expected existing expense $BASE_ID to remain without receipt got $HIST" $LINENO

# Cleanup
cv_step Cleanup "delete created expenses and temp files" $LINENO
for id in $(printf '%s' "$HIST" | jq -r '.expenses[].expenseId'); do cv_http DELETE "/api/expenses/$id" -H "X-User-Id: $RIDER"; done
rm -rf "$TMP"

echo "CODEVALID_TEST_ASSERTION_OK:api_87551262_5"
