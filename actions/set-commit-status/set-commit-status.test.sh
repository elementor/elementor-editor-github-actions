#!/usr/bin/env bash
# Test suite for set-commit-status.sh
# Run with: bash set-commit-status.test.sh

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="${SCRIPT_DIR}/set-commit-status.sh"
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

assert_contains() {
	TESTS_RUN=$((TESTS_RUN + 1))
	if grep -qF -- "$2" <<< "$1"; then
		echo "  ✓ $3"
	else
		echo "  ✗ $3"
		echo "    Missing: $2"
		FAILURES=$((FAILURES + 1))
	fi
}

assert_not_contains() {
	TESTS_RUN=$((TESTS_RUN + 1))
	if grep -qF -- "$2" <<< "$1"; then
		echo "  ✗ $3"
		echo "    Unexpected: $2"
		FAILURES=$((FAILURES + 1))
	else
		echo "  ✓ $3"
	fi
}

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

mkdir -p "$WORK/bin"
cat > "$WORK/bin/gh" <<'STUB'
#!/usr/bin/env bash
echo "$*" > "$STUB_LOG"
STUB
chmod +x "$WORK/bin/gh"
export STUB_LOG="$WORK/log"

SHA="0123456789abcdef0123456789abcdef01234567"

# Runs the script with the gh stub. Prints "exit=<code>".
run() {
	: > "$STUB_LOG"
	set +e
	env PATH="$WORK/bin:$PATH" REPOSITORY=elementor/elementor SHA="$SHA" STATE=pending CONTEXT=ci/code-checks "$@" bash "$SCRIPT" > /dev/null 2>&1
	local code=$?
	set -e
	echo "exit=${code}"
}

echo "setting a status"

out="$(run DESCRIPTION=Running TARGET_URL=https://example.com/run/1)"
log="$(cat "$STUB_LOG")"
assert_equals "exit=0" "$out" "succeeds with valid input"
assert_contains "$log" "api repos/elementor/elementor/statuses/${SHA}" "calls the statuses endpoint for the SHA"
assert_contains "$log" 'state=pending' "sends the state"
assert_contains "$log" 'context=ci/code-checks' "sends the context"
assert_contains "$log" 'target_url=https://example.com/run/1' "sends the target URL"

run > /dev/null
assert_not_contains "$(cat "$STUB_LOG")" 'target_url' "omits the target URL when empty"

long="$(printf 'a%.0s' {1..200})"
run DESCRIPTION="$long" > /dev/null
expected="$(printf 'a%.0s' {1..140})"
assert_contains "$(cat "$STUB_LOG")" "description=${expected}" "cuts the description to 140 characters"
assert_not_contains "$(cat "$STUB_LOG")" "description=${expected}a" "does not keep more than 140 characters"

echo "validation"

assert_equals "exit=1" "$(run REPOSITORY='elementor')" "rejects a repository without an owner"
assert_equals "exit=1" "$(run SHA=abc123)" "rejects a short SHA"
assert_equals "exit=1" "$(run STATE=done)" "rejects an unknown state"
assert_equals "exit=1" "$(run CONTEXT=)" "rejects an empty context"

echo ""
echo "Tests run: ${TESTS_RUN}, failures: ${FAILURES}"

if [ "$FAILURES" -gt 0 ]; then
	exit 1
fi
