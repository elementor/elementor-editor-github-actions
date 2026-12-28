#!/usr/bin/env bash
# Test suite for check-capture.sh
# Run with: bash check-capture.test.sh

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="${SCRIPT_DIR}/check-capture.sh"
FAILURES=0
TESTS_RUN=0

assert_equals() {
	TESTS_RUN=$((TESTS_RUN + 1))
	if [ "$1" = "$2" ]; then
		echo "  ✓ $3"
	else
		echo "  ✗ $3"
		echo "    Expected: $1"
		echo "    Got: $2"
		FAILURES=$((FAILURES + 1))
	fi
}

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

mkdir -p "$WORK/bin"
cat > "$WORK/bin/gh" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
[[ "${STUB_API_FAILS:-}" == "true" && "$1" == "api" ]] && exit 1
filter=""
args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do
	if [[ "${args[$i]}" == "--jq" ]]; then
		filter="${args[$((i + 1))]}"
	fi
done
if [[ "$1" == "api" ]]; then
	jq -r "$filter" <<< "$STUB_COMMENTS"
else
	jq -r "$filter" <<< "$STUB_PR"
fi
STUB
chmod +x "$WORK/bin/gh"

BOT_COMMENT='[{"id":1,"user":{"login":"github-actions[bot]"},"body":"<!-- visual-proof-ci -->\n## Visual proof"}]'
USER_COMMENT='[{"id":2,"user":{"login":"someone"},"body":"<!-- visual-proof-ci -->"}]'
OTHER_BOT_COMMENT='[{"id":3,"user":{"login":"github-actions[bot]"},"body":"## Review Summary"}]'
PR_BODY='## Visual proof\n**Where:** Editor\n**Steps:** click'
PR_PLAIN="{\"body\":\"${PR_BODY}\",\"labels\":[{\"name\":\"heal\"}]}"
PR_RECAPTURE="{\"body\":\"${PR_BODY}\",\"labels\":[{\"name\":\"recapture-visual-proof\"}]}"
PR_SKIP_RECAPTURE='{"body":"## Visual proof\n#skip_proof\nDocs only.","labels":[{"name":"recapture-visual-proof"}]}'

run() {
	: > "$WORK/output"
	set +e
	env PATH="$WORK/bin:$PATH" GITHUB_OUTPUT="$WORK/output" GITHUB_REPOSITORY=elementor/elementor PR_NUMBER=1 \
		STUB_COMMENTS="$1" STUB_PR="$2" STUB_API_FAILS="${3:-}" bash "$SCRIPT" --github-output > /dev/null 2>&1
	local code=$?
	set -e
	echo "exit=${code} $(cat "$WORK/output")"
}

echo "capture decision"

assert_equals "exit=0 should_capture=true" "$(run '[]' "$PR_PLAIN")" "captures when there is no earlier capture"
assert_equals "exit=0 should_capture=false" "$(run "$BOT_COMMENT" "$PR_PLAIN")" "skips when a capture was already posted"
assert_equals "exit=0 should_capture=true" "$(run "$BOT_COMMENT" "$PR_RECAPTURE")" "captures again when the label is set"
assert_equals "exit=0 should_capture=true" "$(run "$USER_COMMENT" "$PR_PLAIN")" "ignores the marker in a user comment"
assert_equals "exit=0 should_capture=true" "$(run "$OTHER_BOT_COMMENT" "$PR_PLAIN")" "ignores other bot comments"
assert_equals "exit=0 should_capture=false" "$(run "$BOT_COMMENT" "$PR_SKIP_RECAPTURE")" "keeps #skip_proof when the label is set"
assert_equals "exit=1 " "$(run '[]' "$PR_PLAIN" true)" "does not capture when comments cannot be read"

echo ""
echo "Tests run: ${TESTS_RUN}, failures: ${FAILURES}"

if [ "$FAILURES" -gt 0 ]; then
	exit 1
fi
