#!/usr/bin/env bash
# Test suite for claim-capture.sh
# Run with: bash claim-capture.test.sh

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="${SCRIPT_DIR}/claim-capture.sh"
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
filter=""
write=""
args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do
	case "${args[$i]}" in
		--jq) filter="${args[$((i + 1))]}" ;;
		-f) write="comment" ;;
		-X) write="unlabel" ;;
	esac
done
if [[ -n "$write" ]]; then
	[[ "${STUB_WRITE_FAILS:-}" == "true" ]] && exit 1
	echo "$write" >> "$STUB_LOG"
elif [[ "$2" == */comments ]]; then
	jq -r "$filter" <<< "$STUB_COMMENTS"
else
	jq -r "$filter" <<< "$STUB_LABELS"
fi
STUB
chmod +x "$WORK/bin/gh"

CAPTURED='[{"id":1,"user":{"login":"github-actions[bot]"},"body":"<!-- visual-proof-ci -->"}]'
RECAPTURE='[{"name":"recapture-visual-proof"}]'

run() {
	: > "$WORK/log"
	set +e
	env PATH="$WORK/bin:$PATH" STUB_LOG="$WORK/log" GITHUB_REPOSITORY=elementor/elementor PR_NUMBER=1 \
		STUB_COMMENTS="$1" STUB_LABELS="$2" STUB_WRITE_FAILS="${3:-}" bash "$SCRIPT" > /dev/null 2>&1
	local code=$?
	set -e
	echo "exit=${code} $(paste -sd, "$WORK/log")"
}

echo "claiming a capture"

assert_equals "exit=0 comment" "$(run '[]' '[]')" "posts a comment on the first capture"
assert_equals "exit=0 unlabel" "$(run "$CAPTURED" "$RECAPTURE")" "keeps the earlier capture and uses up the label"
assert_equals "exit=0 comment,unlabel" "$(run '[]' "$RECAPTURE")" "uses up the label on a first capture"
assert_equals "exit=1 " "$(run '[]' '[]' true)" "fails when the attempt cannot be recorded"

echo ""
echo "Tests run: ${TESTS_RUN}, failures: ${FAILURES}"

if [ "$FAILURES" -gt 0 ]; then
	exit 1
fi
