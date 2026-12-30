#!/usr/bin/env bash
# Test suite for the models and usage reporting in act.sh and judge.sh
# Run with: bash agent-model.test.sh

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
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

mkdir -p "$WORK/bin" "$WORK/out"
cat > "$WORK/bin/timeout" <<'STUB'
#!/usr/bin/env bash
shift
exec "$@"
STUB
cat > "$WORK/bin/cursor-agent" <<'STUB'
#!/usr/bin/env bash
[[ "$*" == *" mcp "* ]] && exit 0
model=default
while [[ $# -gt 0 ]]; do
	[[ "$1" == "--model" ]] && model="$2"
	shift
done
echo "$model" >> "$STUB_MODELS"
if [[ "$model" == "${STUB_BROKEN_MODEL:-}" ]]; then
	echo "Cannot use this model"
	exit 1
fi
touch "$VISUAL_PROOF_OUT_DIR/01-shot.png"
echo '{"type":"tool_call","subtype":"started","model_call_id":"a"}'
echo '{"type":"tool_call","subtype":"started","model_call_id":"a"}'
echo '{"type":"tool_call","subtype":"completed","model_call_id":"a"}'
echo '{"type":"result","result":"Looks right.\n{\"verdict\": \"pass\", \"reason\": \"Visible.\"}","usage":{"inputTokens":10,"outputTokens":3,"cacheReadTokens":20,"cacheWriteTokens":0}}'
STUB
chmod +x "$WORK/bin/timeout" "$WORK/bin/cursor-agent"
echo "**Pass:** visible" > "$WORK/section.md"

run() {
	local script="$1"
	shift
	: > "$WORK/models"
	: > "$WORK/summary"
	env PATH="$WORK/bin:$PATH" STUB_MODELS="$WORK/models" GITHUB_STEP_SUMMARY="$WORK/summary" CURSOR_API_KEY=key \
		SITE_URL=https://example.test PLAYWRIGHT_MCP_BIN=mcp VISUAL_PROOF_OUT_DIR="$WORK/out" \
		VISUAL_PROOF_SECTION_FILE="$WORK/section.md" PR_REVIEW_MODEL=main "$@" \
		bash "${SCRIPT_DIR}/${script}" > "$WORK/log" 2>&1 || true
	paste -sd, "$WORK/models"
}

echo "choosing the browser agent model"
assert_equals "main" "$(run act.sh PR_NUMBER=101 VISUAL_PROOF_AB_MODEL=cheap)" "odd PR numbers keep the main model"
assert_equals "cheap" "$(run act.sh PR_NUMBER=102 VISUAL_PROOF_AB_MODEL=cheap)" "even PR numbers use the tested model"
assert_equals "main" "$(run act.sh PR_NUMBER=102 VISUAL_PROOF_AB_MODEL=)" "an empty tested model turns the test off"

echo "reporting usage"
assert_equals '- Visual proof usage: `role=actor model=main tool_calls=2 tool_turns=1 input=10 cache_read=20 cache_write=0 output=3`' \
	"$(cat "$WORK/summary")" "writes tool calls and tokens to the job summary"

echo "choosing the verifier model"
assert_equals "cheap" "$(run judge.sh VISUAL_PROOF_JUDGE_MODEL=cheap)" "uses the verifier model"
assert_equals "pass" "$(jq -r .verdict "$WORK/out/verdict.json")" "reads the verdict from the agent result"
assert_equals "cheap,main" "$(run judge.sh VISUAL_PROOF_JUDGE_MODEL=cheap STUB_BROKEN_MODEL=cheap)" "falls back to the main model"
assert_equals "pass" "$(jq -r .verdict "$WORK/out/verdict.json")" "keeps a verdict after the fallback"
assert_equals "main" "$(run judge.sh VISUAL_PROOF_JUDGE_MODEL= STUB_BROKEN_MODEL=main)" "does not retry the same model"
assert_equals "inconclusive" "$(jq -r .verdict "$WORK/out/verdict.json")" "is inconclusive when the verifier fails"

echo ""
echo "Tests run: ${TESTS_RUN}, failures: ${FAILURES}"

if [ "$FAILURES" -gt 0 ]; then
	exit 1
fi
