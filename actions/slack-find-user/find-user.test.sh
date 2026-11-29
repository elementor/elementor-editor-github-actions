#!/usr/bin/env bash
# Test suite for find-user.sh
# Run with: bash find-user.test.sh

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="${SCRIPT_DIR}/find-user.sh"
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
echo "gh" >> "$STUB_LOG"
if [ -n "${STUB_GH_ERROR:-}" ]; then
	echo "$STUB_GH_ERROR" >&2
	exit 1
fi
printf '%s' "${STUB_GH_EMAIL:-}"
STUB
cat > "$WORK/bin/curl" <<'STUB'
#!/usr/bin/env bash
echo "curl $*" >> "$STUB_LOG"
response="${STUB_SLACK_RESPONSE:-}"
if [ -z "$response" ]; then
	response='{"ok":false,"error":"users_not_found"}'
fi
echo "$response"
STUB
chmod +x "$WORK/bin/gh" "$WORK/bin/curl"
export STUB_LOG="$WORK/log"

# Runs the script with the stubs. Prints the outputs, then "exit=<code>".
run() {
	: > "$STUB_LOG"
	: > "$WORK/out"
	set +e
	env PATH="$WORK/bin:$PATH" SLACK_TOKEN=x GITHUB_ORG=elementor GITHUB_OUTPUT="$WORK/out" "$@" bash "$SCRIPT" > "$WORK/stdout" 2>&1
	local code=$?
	set -e
	cat "$WORK/out"
	echo "exit=${code}"
}

FOUND='{"ok":true,"user":{"id":"U123ABC"}}'

echo "lookup by email"

out="$(run EMAIL=dev@example.com STUB_SLACK_RESPONSE="$FOUND")"
assert_contains "$out" 'found=true' "finds a Slack user by email"
assert_contains "$out" 'user-id=U123ABC' "returns the Slack user ID"
assert_not_contains "$(cat "$STUB_LOG")" 'gh' "does not call GitHub when an email is passed"

out="$(run EMAIL=dev@example.com)"
assert_contains "$out" 'found=false' "reports found=false for users_not_found"
assert_contains "$out" 'exit=0' "does not fail when the user is not found"

out="$(run EMAIL=dev@example.com STUB_SLACK_RESPONSE='{"ok":false,"error":"invalid_auth"}')"
assert_contains "$out" 'exit=1' "fails on other Slack errors"

echo "lookup by GitHub login"

out="$(run GITHUB_LOGIN=octo-dev STUB_GH_EMAIL=dev@example.com STUB_SLACK_RESPONSE="$FOUND")"
assert_contains "$out" 'user-id=U123ABC' "maps a login to an email and finds the user"
assert_contains "$out" 'email=dev@example.com' "returns the email that was used"

out="$(run GITHUB_LOGIN=octo-dev)"
assert_contains "$out" 'found=false' "reports found=false when no email is found"
assert_not_contains "$(cat "$STUB_LOG")" 'curl' "skips Slack when there is no email"

out="$(run GITHUB_LOGIN=octo-dev STUB_GH_ERROR='Resource not accessible by integration')"
assert_contains "$out" 'exit=0' "does not fail when the GitHub lookup is denied"
assert_contains "$(cat "$WORK/stdout")" 'Resource not accessible' "warns with the GitHub error"

echo "validation"

out="$(run GITHUB_LOGIN='bad login; rm')"
assert_contains "$out" 'found=false' "rejects an invalid login"

out="$(run)"
assert_contains "$out" 'exit=1' "fails when neither login nor email is passed"

out="$(run GITHUB_LOGIN=octo-dev GITHUB_ORG=)"
assert_contains "$out" 'exit=1' "fails when a login is passed without an organization"

echo ""
echo "Tests run: ${TESTS_RUN}, failures: ${FAILURES}"

if [ "$FAILURES" -gt 0 ]; then
	exit 1
fi
