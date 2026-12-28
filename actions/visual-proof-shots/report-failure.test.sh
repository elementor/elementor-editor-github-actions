#!/usr/bin/env bash
# Test suite for report-failure.sh
# Run with: bash report-failure.test.sh

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="${SCRIPT_DIR}/report-failure.sh"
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
if [[ "$*" == *"-X PATCH"* ]]; then
	jq -r .body > "$STUB_SAVED"
elif [[ "$2" == */issues/comments/* ]]; then
	jq -r '.[0].body' <<< "$STUB_COMMENTS"
else
	filter=""
	while [[ $# -gt 0 ]]; do
		[[ "$1" == "--jq" ]] && filter="$2"
		shift
	done
	jq -r "$filter" <<< "$STUB_COMMENTS"
fi
STUB
chmod +x "$WORK/bin/gh"

comments() {
	jq -n --arg body "$1" '[{id: 1, user: {login: "github-actions[bot]"}, body: $body}]'
}

run() {
	: > "$WORK/saved"
	set +e
	env PATH="$WORK/bin:$PATH" STUB_SAVED="$WORK/saved" STUB_COMMENTS="$1" GITHUB_REPOSITORY=elementor/elementor \
		PR_NUMBER=1 GITHUB_RUN_ID=9 VISUAL_PROOF_FAILURE_FILE="$WORK/reason" bash "$SCRIPT" > /dev/null 2>&1
	local code=$?
	set -e
	echo "exit=${code}"
}

count() {
	grep -cF -- "$1" "$WORK/saved" || true
}

echo "The usage limit was reached." > "$WORK/reason"
MARKER='<!-- visual-proof-ci -->'

echo "reporting a failed capture"

assert_equals "exit=0" "$(run "$(comments "${MARKER}"$'\n## Visual proof\n\nCapture started. Wait.')")" "updates the claimed comment"
assert_equals "0" "$(count 'Capture started.')" "removes the started message"
assert_equals "1" "$(count 'The usage limit was reached.')" "shows the reason"
assert_equals "1" "$(count "$MARKER")" "keeps the marker that counts the attempt"

run "$(comments "${MARKER}"$'\n![shot](https://example.com/1.png)')" > /dev/null
assert_equals "1" "$(count '![shot]')" "keeps screenshots from an earlier capture"
run "$(comments "$(cat "$WORK/saved")")" > /dev/null
assert_equals "1" "$(count 'Capture blocked')" "replaces an earlier failure"

rm "$WORK/reason"
run "$(comments "$MARKER")" > /dev/null
assert_equals "1" "$(count 'The browser agent failed.')" "uses a default reason"
assert_equals "exit=1" "$(run '[]')" "fails when there is no claimed comment"

echo ""
echo "Tests run: ${TESTS_RUN}, failures: ${FAILURES}"

if [ "$FAILURES" -gt 0 ]; then
	exit 1
fi
