#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUT_DIR="${VISUAL_PROOF_OUT_DIR:-visual-proof-shots}"
SECTION_FILE="${VISUAL_PROOF_SECTION_FILE:-}"
VERDICT_FILE="${OUT_DIR}/verdict.json"
# shellcheck source=agent-output.sh
source "${SCRIPT_DIR}/agent-output.sh"

log() {
	echo "[visual-proof:judge] $*"
}

err() {
	echo "[visual-proof:judge] $*" >&2
}

write_fallback() {
	local reason="$1"
	jq -n --arg reason "$reason" '{verdict: "inconclusive", reason: $reason}' > "$VERDICT_FILE"
}

if [[ -z "${CURSOR_API_KEY:-}" ]]; then
	log "step=skip CURSOR_API_KEY empty"
	write_fallback "Verifier skipped because CURSOR_API_KEY is not configured."
	exit 0
fi

if [[ -z "$SECTION_FILE" || ! -f "$SECTION_FILE" ]]; then
	err "section file missing"
	write_fallback "Visual proof section file was missing."
	exit 0
fi

PNG_LIST=$(find "$OUT_DIR" -maxdepth 1 -type f -name '*.png' | sort)
if [[ -z "$PNG_LIST" ]]; then
	log "step=skip no PNG screenshots to verify"
	write_fallback "No screenshots were captured to verify."
	exit 0
fi

PROMPT=$(cat "${SCRIPT_DIR}/judge-prompt.md")
SECTION=$(cat "$SECTION_FILE")
MODEL="${PR_REVIEW_MODEL:-}"
JUDGE_MODEL="${VISUAL_PROOF_JUDGE_MODEL:-$MODEL}"

DYNAMIC_CONTEXT=$(cat << EOF
## Visual proof section
${SECTION}

## Screenshots to inspect (use Read tool on each path)
${PNG_LIST}
EOF
)

RAW_OUT=$(mktemp)
RESULT_FILE=$(mktemp)
trap 'rm -f "$RAW_OUT" "$RESULT_FILE"' EXIT

run_judge() {
	local model="$1" exit_code=0
	local args=(--mode=plan --trust --workspace "$OUT_DIR" --output-format=stream-json)
	if [[ -n "$model" ]]; then
		args+=(--model "$model")
	fi
	log "step=cursor-agent verifying screenshots model=${model:-default}"
	timeout 180 env -u GH_TOKEN -u GITHUB_TOKEN cursor-agent "${args[@]}" --print "$PROMPT" "$DYNAMIC_CONTEXT" > "$RAW_OUT" 2>&1 || exit_code=$?
	report_agent_usage judge "$model" "$RAW_OUT"
	return "$exit_code"
}

EXIT_CODE=0
run_judge "$JUDGE_MODEL" || EXIT_CODE=$?
if [[ "$EXIT_CODE" -ne 0 && "$JUDGE_MODEL" != "$MODEL" ]]; then
	err "step=cursor-agent failed model=${JUDGE_MODEL} exit=${EXIT_CODE}; retrying with ${MODEL:-default}"
	EXIT_CODE=0
	run_judge "$MODEL" || EXIT_CODE=$?
fi

if [[ "$EXIT_CODE" -ne 0 ]]; then
	err "step=cursor-agent failed exit=${EXIT_CODE}"
	agent_errors "$RAW_OUT" >&2
	write_fallback "Verifier agent failed (exit ${EXIT_CODE})."
	exit 0
fi

agent_result "$RAW_OUT" > "$RESULT_FILE"

PARSED=$(node -e '
const fs = require("fs");
const raw = fs.readFileSync(process.argv[1], "utf8");
const matches = raw.match(/\{[\s\S]*?"verdict"\s*:\s*"(pass|fail|inconclusive)"[\s\S]*?\}/gi);
if (!matches || !matches.length) {
	process.exit(1);
}
const last = matches[matches.length - 1];
const obj = JSON.parse(last);
const allowed = new Set(["pass", "fail", "inconclusive"]);
const verdict = String(obj.verdict || "").toLowerCase();
if (!allowed.has(verdict)) {
	process.exit(1);
}
const reason = String(obj.reason || "").trim() || "No reason provided.";
process.stdout.write(JSON.stringify({ verdict, reason }));
' "$RESULT_FILE" 2>/dev/null || true)

if [[ -n "$PARSED" ]]; then
	printf '%s\n' "$PARSED" > "$VERDICT_FILE"
	log "step=done verdict=$(printf '%s' "$PARSED" | jq -r .verdict)"
else
	err "step=parse could not extract JSON verdict"
	write_fallback "Verifier output could not be parsed."
fi
