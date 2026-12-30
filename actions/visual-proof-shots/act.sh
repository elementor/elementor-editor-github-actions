#!/usr/bin/env bash
set -euo pipefail

# WARNING: This script runs an unsandboxed Cursor Agent driving a live headless
# browser via @playwright/mcp against the PR's ddev WordPress site. Only use
# with same-repo PRs (fork PRs are blocked by the workflow).

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUT_DIR="${VISUAL_PROOF_OUT_DIR:-visual-proof-shots}"
# shellcheck source=agent-output.sh
source "${SCRIPT_DIR}/agent-output.sh"

log() {
	echo "[visual-proof:actor] $*"
}

err() {
	echo "[visual-proof:actor] $*" >&2
}

png_count() {
	find "$OUT_DIR" -maxdepth 1 -type f -name '*.png' 2>/dev/null | wc -l | tr -d ' '
}

require_env() {
	local name="$1"
	if [[ -z "${!name:-}" ]]; then
		err "${name} is required"
		exit 1
	fi
}

fail_with() {
	if [[ -n "${VISUAL_PROOF_FAILURE_FILE:-}" ]]; then
		printf '%s\n' "$1" > "$VISUAL_PROOF_FAILURE_FILE"
	fi
}

require_env CURSOR_API_KEY
require_env SITE_URL
require_env VISUAL_PROOF_SECTION_FILE
require_env VISUAL_PROOF_OUT_DIR
require_env PLAYWRIGHT_MCP_BIN

if [[ ! -f "$VISUAL_PROOF_SECTION_FILE" ]]; then
	err "section file missing: ${VISUAL_PROOF_SECTION_FILE}"
	exit 1
fi

PROMPT_FILE="${SCRIPT_DIR}/storyboard-prompt.md"
if [[ ! -f "$PROMPT_FILE" ]]; then
	err "storyboard prompt missing"
	exit 1
fi

VIDEO_RAW_DIR="${OUT_DIR}/video-raw"
AGENT_WS=$(mktemp -d /tmp/visual-proof-agent-ws-XXXXXX)
MCP_CONFIG_FILE="${OUT_DIR}/playwright-mcp-config.json"
AGENT_LOG="${AGENT_WS}/agent.log"

trap 'rm -rf "$AGENT_WS"' EXIT

rm -rf "$VIDEO_RAW_DIR"
mkdir -p "$VIDEO_RAW_DIR" "${AGENT_WS}/.cursor"

jq -n \
	--arg out_dir "$OUT_DIR" \
	--arg video_dir "$VIDEO_RAW_DIR" \
	'{
		browser: {
			browserName: "chromium",
			isolated: true,
			launchOptions: { headless: true },
			contextOptions: {
				viewport: { width: 1440, height: 900 },
				ignoreHTTPSErrors: true,
				recordVideo: {
					dir: $video_dir,
					size: { width: 1440, height: 900 }
				}
			}
		},
		outputDir: $out_dir,
		timeouts: {
			action: 15000,
			navigation: 60000
		}
	}' > "$MCP_CONFIG_FILE"

jq -n \
	--arg bin "$PLAYWRIGHT_MCP_BIN" \
	--arg cfg "$MCP_CONFIG_FILE" \
	'{
		mcpServers: {
			playwright: {
				command: $bin,
				args: ["--config", $cfg]
			}
		}
	}' > "${AGENT_WS}/.cursor/mcp.json"

PROMPT=$(cat "$PROMPT_FILE")
SECTION=$(cat "$VISUAL_PROOF_SECTION_FILE")
MODEL="${PR_REVIEW_MODEL:-}"
# Split by PR number so a recapture of the same PR stays on the same model.
if [[ -n "${VISUAL_PROOF_AB_MODEL:-}" && "${PR_NUMBER:-}" =~ [02468]$ ]]; then
	MODEL="$VISUAL_PROOF_AB_MODEL"
fi

DYNAMIC_CONTEXT=$(cat << EOF
## Runtime
- SITE_URL: ${SITE_URL}
- WP_ADMIN_URL: ${SITE_URL}/wp-admin
- Login credentials: username \`admin\`, password \`password\`
- VISUAL_PROOF_OUT_DIR: ${OUT_DIR}

## Visual proof section
${SECTION}
EOF
)

log "step=mcp-enable enabling playwright MCP server in ${AGENT_WS}"
(
	cd "$AGENT_WS"
	env -u GH_TOKEN -u GITHUB_TOKEN cursor-agent --workspace "$AGENT_WS" mcp enable playwright
	env -u GH_TOKEN -u GITHUB_TOKEN cursor-agent --workspace "$AGENT_WS" mcp list || true
)

log "step=cursor-agent live browser actor model=${MODEL:-default} site=${SITE_URL}"

AGENT_ARGS=(--force --approve-mcps --trust --workspace "$AGENT_WS" --output-format=stream-json)
if [[ -n "$MODEL" ]]; then
	AGENT_ARGS+=(--model "$MODEL")
fi

set +e
( cd "$AGENT_WS" && timeout 480 env -u GH_TOKEN -u GITHUB_TOKEN cursor-agent "${AGENT_ARGS[@]}" --print "$PROMPT" "$DYNAMIC_CONTEXT" ) > "$AGENT_LOG" 2>&1
AGENT_EXIT=$?
set -e
agent_errors "$AGENT_LOG"
agent_result "$AGENT_LOG"
report_agent_usage actor "$MODEL" "$AGENT_LOG"

if [[ "$AGENT_EXIT" -eq 124 ]]; then
	err "step=cursor-agent timed out after 8 minutes"
	fail_with "The browser agent timed out after 8 minutes."
	exit 1
fi
if [[ "$AGENT_EXIT" -ne 0 ]]; then
	err "step=cursor-agent failed exit=${AGENT_EXIT}"
	if grep -qi 'usage limit' "$AGENT_LOG"; then
		fail_with "The Cursor account reached its usage limit."
	else
		fail_with "The browser agent exited with code ${AGENT_EXIT}."
	fi
	exit "$AGENT_EXIT"
fi

COUNT="$(png_count)"
log "step=verify png_count=${COUNT}"
if [[ "$COUNT" -eq 0 ]]; then
	err "live browser actor produced no PNGs"
	fail_with "The browser agent finished without saving screenshots."
	exit 1
fi

log "step=done"
