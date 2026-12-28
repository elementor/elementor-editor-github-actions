#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FILTER="$SCRIPT_DIR/filter-public-findings.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() {
  echo "FAIL: $1" >&2
  exit 1
}

# Arrange
cat >"$TMP/mixed.json" <<'JSON'
{"summary": "SENSITIVE summary", "findings": [
  {"category": "correctness", "title": "public bug"},
  {"category": "security", "title": "SENSITIVE"},
  {"category": "data_access", "title": "SENSITIVE"},
  {"category": "data_loss", "title": "SENSITIVE"},
  {"category": "Security", "title": "SENSITIVE"},
  {"category": "made_up", "title": "SENSITIVE"},
  {"category": ["correctness"], "title": "SENSITIVE"},
  {"title": "SENSITIVE"},
  "SENSITIVE",
  {"category": "reuse", "title": "public reuse"}
]}
JSON
echo '{"summary": "No issues found.", "findings": []}' >"$TMP/empty.json"
echo '{"summary": "SENSITIVE", "findings": "SENSITIVE"}' >"$TMP/invalid.json"

# Act
bash "$FILTER" "$TMP/mixed.json"
bash "$FILTER" "$TMP/empty.json"
INVALID_STATUS=0
INVALID_OUTPUT="$(bash "$FILTER" "$TMP/invalid.json" 2>&1)" || INVALID_STATUS=$?

# Assert
[ "$(jq -c '[.findings[].title]' "$TMP/mixed.json")" = '["public bug","public reuse"]' ] || fail "wrong findings kept"
! grep -q SENSITIVE "$TMP/mixed.json" || fail "sensitive text was kept"
[ "$(jq '.findings | length' "$TMP/empty.json")" = "0" ] || fail "empty findings should pass"
[ "$INVALID_STATUS" -ne 0 ] || fail "invalid findings should fail"
[ ! -e "$TMP/invalid.json" ] || fail "an unfiltered file must not remain"
[[ "$INVALID_OUTPUT" != *SENSITIVE* ]] || fail "sensitive text was printed"

echo "OK"
