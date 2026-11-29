#!/usr/bin/env bash
# Test suite for send-message.sh
# Run with: bash send-message.test.sh

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="${SCRIPT_DIR}/send-message.sh"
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

# Runs the script in dry-run mode and prints the payload text.
dry_text() {
	env DRY_RUN=true CHANNEL=C123ABC "$@" bash "$SCRIPT" | jq -r '.text'
}

echo "escaping and formatting"

out="$(dry_text TEXT='hi <!channel> <https://evil|click> & done')"
assert_equals 'hi &lt;!channel&gt; &lt;https://evil|click&gt; &amp; done' "$out" "escapes &, < and >"

out="$(dry_text ESCAPE=false TEXT='<b>')"
assert_equals '<b>' "$out" "keeps text as is when escape is false"

out="$(dry_text CODE_BLOCK=true TEXT='a ```b``` c')"
assert_equals '```a ʼʼʼbʼʼʼ c```' "$out" "wraps in a code block and defuses fences"

out="$(dry_text TITLE='Found items' TEXT='body')"
assert_equals $'Found items\nbody' "$out" "puts the trusted title on the first line"

out="$(dry_text MAX_LENGTH=5 TEXT='abcdefghij')"
assert_equals 'abcde…' "$out" "truncates long text with an ellipsis"

out="$(dry_text MAX_LENGTH=4 TEXT='<<<<<<')"
assert_equals '&lt;&lt;&lt;&lt;…' "$out" "truncates before escaping so entities stay intact"

printf 'from a file' > "$WORK/body.txt"
out="$(dry_text TEXT_FILE="$WORK/body.txt" TEXT='ignored')"
assert_equals 'from a file' "$out" "text-file takes precedence over text"

echo "validation"

for bad in 'CHANNEL=general' 'CHANNEL=@bad name' 'CHANNEL=@' 'CODE_BLOCK=yes' 'ESCAPE=1' 'MAX_LENGTH=abc' 'TEXT='; do
	set +e
	env DRY_RUN=true CHANNEL=C123ABC TEXT=x "$bad" bash "$SCRIPT" > /dev/null 2>&1
	code=$?
	set -e
	assert_equals "1" "$code" "rejects ${bad}"
done

echo "posting"

mkdir -p "$WORK/bin"
cat > "$WORK/bin/curl" <<'STUB'
#!/usr/bin/env bash
url="${@: -1}"
method="${url##*/}"
printf '%s ' "$method" >> "$STUB_LOG"
cat >> "$STUB_LOG"
printf '\n' >> "$STUB_LOG"
case "$method" in
	conversations.open) echo '{"ok":true,"channel":{"id":"D999DM"}}' ;;
	chat.postMessage)
		response="${STUB_POST_RESPONSE:-}"
		if [ -z "$response" ]; then
			response='{"ok":true,"ts":"1.2","channel":"C123ABC"}'
		fi
		echo "$response"
		;;
esac
STUB
chmod +x "$WORK/bin/curl"

export STUB_LOG="$WORK/log"
: > "$STUB_LOG"
out_file="$WORK/out"
PATH="$WORK/bin:$PATH" SLACK_TOKEN=x CHANNEL=C123ABC TEXT=hello GITHUB_OUTPUT="$out_file" bash "$SCRIPT"
log="$(cat "$STUB_LOG")"
assert_contains "$log" 'chat.postMessage {"channel":"C123ABC","text":"hello"}' "posts to a channel"
assert_not_contains "$log" 'conversations.open' "does not open a DM for a channel"
assert_contains "$(cat "$out_file")" 'ts=1.2' "writes the ts output"

: > "$STUB_LOG"
PATH="$WORK/bin:$PATH" SLACK_TOKEN=x CHANNEL=U123ABC TEXT=hello bash "$SCRIPT"
log="$(cat "$STUB_LOG")"
assert_contains "$log" 'conversations.open {"users":"U123ABC"}' "opens a DM for a user ID"
assert_contains "$log" 'chat.postMessage {"channel":"D999DM","text":"hello"}' "posts to the DM channel"

: > "$STUB_LOG"
PATH="$WORK/bin:$PATH" SLACK_TOKEN=x CHANNEL=@octo.dev TEXT=hello bash "$SCRIPT"
log="$(cat "$STUB_LOG")"
assert_contains "$log" 'chat.postMessage {"channel":"@octo.dev","text":"hello"}' "posts to an @username as is"
assert_not_contains "$log" 'conversations.open' "does not open a DM for an @username"

set +e
STUB_POST_RESPONSE='{"ok":false,"error":"channel_not_found"}' PATH="$WORK/bin:$PATH" SLACK_TOKEN=x CHANNEL=C123ABC TEXT=hello bash "$SCRIPT" > "$WORK/err" 2>&1
code=$?
set -e
assert_equals "1" "$code" "fails when Slack returns ok false"
assert_contains "$(cat "$WORK/err")" 'channel_not_found' "reports the Slack error name"

echo ""
echo "Tests run: ${TESTS_RUN}, failures: ${FAILURES}"

if [ "$FAILURES" -gt 0 ]; then
	exit 1
fi
