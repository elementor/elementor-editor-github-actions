#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUT_DIR="${VISUAL_PROOF_OUT_DIR:-visual-proof-shots}"
SECTION_FILE="${VISUAL_PROOF_SECTION_FILE:-}"
VERDICT_FILE="${OUT_DIR}/verdict.json"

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

DYNAMIC_CONTEXT=$(cat << EOF
## Visual proof section
${SECTION}

## Screenshots to inspect (use Read tool on each path)
${PNG_LIST}
EOF
)

log "step=cursor-agent verifying screenshots model=${MODEL:-default}"

RAW_OUT=$(mktemp)
set +e
if [[ -n "$MODEL" ]]; then
	timeout 180 env -u GH_TOKEN -u GITHUB_TOKEN cursor-agent --mode=plan --trust --workspace "$OUT_DIR" --model "$MODEL" --output-format=text --print "$PROMPT" "$DYNAMIC_CONTEXT" > "$RAW_OUT" 2>&1
else
	timeout 180 env -u GH_TOKEN -u GITHUB_TOKEN cursor-agent --mode=plan --trust --workspace "$OUT_DIR" --output-format=text --print "$PROMPT" "$DYNAMIC_CONTEXT" > "$RAW_OUT" 2>&1
fi
EXIT_CODE=$?
set -e

if [[ "$EXIT_CODE" -ne 0 ]]; then
	err "step=cursor-agent failed exit=${EXIT_CODE}"
	rm -f "$RAW_OUT"
	write_fallback "Verifier agent failed (exit ${EXIT_CODE})."
	exit 0
fi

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
' "$RAW_OUT" 2>/dev/null || true)

rm -f "$RAW_OUT"

if [[ -n "$PARSED" ]]; then
	printf '%s\n' "$PARSED" > "$VERDICT_FILE"
	log "step=done verdict=$(printf '%s' "$PARSED" | jq -r .verdict)"
else
	err "step=parse could not extract JSON verdict"
	write_fallback "Verifier output could not be parsed."
fi
