#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="${GITHUB_WORKSPACE:-$(pwd)}"
OUT_DIR="${VISUAL_PROOF_OUT_DIR:-${REPO_ROOT}/visual-proof-shots}"
DDEV_PROJECT_DIR="${DDEV_PROJECT_DIR:-/tmp/ddev-visual-proof}"
SITE_URL="https://visual-proof.ddev.site"

log() {
	echo "[visual-proof] $*"
}

err() {
	echo "[visual-proof] $*" >&2
}

require_env() {
	local name="$1"
	if [[ -z "${!name:-}" ]]; then
		err "step=require-env error=${name} is required"
		exit 1
	fi
}

cleanup() {
	if [[ -n "${VISUAL_PROOF_SEED_SQL_FILE:-}" && -f "$VISUAL_PROOF_SEED_SQL_FILE" ]]; then
		rm -f "$VISUAL_PROOF_SEED_SQL_FILE"
	fi
	if [[ -d "$DDEV_PROJECT_DIR" ]] && command -v ddev >/dev/null 2>&1; then
		log "step=cleanup tearing down ddev project"
		( cd "$DDEV_PROJECT_DIR" && ddev delete -Oy visual-proof >/dev/null 2>&1 ) || true
	fi
}
trap cleanup EXIT

require_env GH_TOKEN
require_env GITHUB_REPOSITORY
require_env PR_NUMBER
require_env HEAD_SHA
require_env VISUAL_PROOF_PLUGIN_DIR

log "step=start PR_NUMBER=${PR_NUMBER} HEAD_SHA=${HEAD_SHA} GITHUB_REPOSITORY=${GITHUB_REPOSITORY}"

log "step=parse-section about to read PR body via check-capture.sh"
DECISION=$(bash "${SCRIPT_DIR}/../visual-proof/check-capture.sh")

REASON=$(echo "$DECISION" | jq -r .reason)
CAPTURE=$(echo "$DECISION" | jq -r .capture)
BROKEN=$(echo "$DECISION" | jq -r .broken)
OVERLAY=$(echo "$DECISION" | jq -r '.overlay // empty')

log "step=parse-section reason=${REASON} capture=${CAPTURE}"
echo "Visual proof decision: ${REASON}"

if [[ "$CAPTURE" != "true" ]]; then
	log "step=skip Skipping capture (${REASON})"
	exit 0
fi

if [[ ! -d "$VISUAL_PROOF_PLUGIN_DIR" ]]; then
	if [[ -d "${REPO_ROOT}/${VISUAL_PROOF_PLUGIN_DIR}" ]]; then
		VISUAL_PROOF_PLUGIN_DIR="${REPO_ROOT}/${VISUAL_PROOF_PLUGIN_DIR}"
	else
		err "step=plugin-dir directory not found: ${VISUAL_PROOF_PLUGIN_DIR}"
		exit 1
	fi
fi
VISUAL_PROOF_PLUGIN_DIR="$(cd "$VISUAL_PROOF_PLUGIN_DIR" && pwd)"

if [[ -n "${VISUAL_PROOF_DEPENDENCY_PLUGIN_DIR:-}" ]]; then
	if [[ ! -d "$VISUAL_PROOF_DEPENDENCY_PLUGIN_DIR" ]]; then
		if [[ -d "${REPO_ROOT}/${VISUAL_PROOF_DEPENDENCY_PLUGIN_DIR}" ]]; then
			VISUAL_PROOF_DEPENDENCY_PLUGIN_DIR="${REPO_ROOT}/${VISUAL_PROOF_DEPENDENCY_PLUGIN_DIR}"
		else
			err "step=dependency-plugin-dir directory not found: ${VISUAL_PROOF_DEPENDENCY_PLUGIN_DIR}"
			exit 1
		fi
	fi
	VISUAL_PROOF_DEPENDENCY_PLUGIN_DIR="$(cd "$VISUAL_PROOF_DEPENDENCY_PLUGIN_DIR" && pwd)"
fi

if [[ -n "${VISUAL_PROOF_SEED_SQL_FILE:-}" ]]; then
	if [[ ! -f "$VISUAL_PROOF_SEED_SQL_FILE" ]]; then
		if [[ -f "${REPO_ROOT}/${VISUAL_PROOF_SEED_SQL_FILE}" ]]; then
			VISUAL_PROOF_SEED_SQL_FILE="${REPO_ROOT}/${VISUAL_PROOF_SEED_SQL_FILE}"
		else
			err "step=seed-sql-file file not found: ${VISUAL_PROOF_SEED_SQL_FILE}"
			exit 1
		fi
	fi
	VISUAL_PROOF_SEED_SQL_FILE="$(cd "$(dirname "$VISUAL_PROOF_SEED_SQL_FILE")" && pwd)/$(basename "$VISUAL_PROOF_SEED_SQL_FILE")"
fi

mkdir -p "$OUT_DIR"
printf '%s' "$OVERLAY" > "${OUT_DIR}/overlay.txt"
echo "$DECISION" | jq -r '.section // empty' > "${OUT_DIR}/section.md"

export VISUAL_PROOF_PLUGIN_DIR
export VISUAL_PROOF_DEPENDENCY_PLUGIN_DIR
export VISUAL_PROOF_DEPENDENCY_PLUGIN_SLUG
export VISUAL_PROOF_SEED_SQL_FILE
export DDEV_PROJECT_DIR
export SITE_URL
export VISUAL_PROOF_OUT_DIR="$OUT_DIR"
export VISUAL_PROOF_BROKEN="$BROKEN"
export VISUAL_PROOF_OVERLAY_FILE="${OUT_DIR}/overlay.txt"
export VISUAL_PROOF_SECTION_FILE="${OUT_DIR}/section.md"
export VISUAL_PROOF_FAILURE_FILE="${OUT_DIR}/failure.txt"

png_count() {
	find "$OUT_DIR" -maxdepth 1 -type f -name '*.png' 2>/dev/null | wc -l | tr -d ' '
}

log "step=ddev-up starting ddev WordPress site"
if ! bash "${SCRIPT_DIR}/ddev-up.sh"; then
	if [[ -n "${VISUAL_PROOF_SEED_SQL_FILE:-}" ]]; then
		rm -f "$VISUAL_PROOF_SEED_SQL_FILE"
	fi
	err "step=ddev-up failed"
	exit 1
fi
if [[ -n "${VISUAL_PROOF_SEED_SQL_FILE:-}" ]]; then
	rm -f "$VISUAL_PROOF_SEED_SQL_FILE"
	unset VISUAL_PROOF_SEED_SQL_FILE
fi
log "step=ddev-up ok url=${SITE_URL}"

MCP_DIR="${SCRIPT_DIR}/.npm-playwright-mcp"
PLAYWRIGHT_MCP_VERSION="0.0.87"
rm -rf "$MCP_DIR"
mkdir -p "$MCP_DIR"
printf '%s\n' '{"private":true}' > "${MCP_DIR}/package.json"
log "step=npm-install installing @playwright/mcp@${PLAYWRIGHT_MCP_VERSION} in ${MCP_DIR}"
if ! ( cd "$MCP_DIR" && env -u GH_TOKEN -u GITHUB_TOKEN -u CURSOR_API_KEY npm install --ignore-scripts --no-package-lock --no-fund --loglevel error "@playwright/mcp@${PLAYWRIGHT_MCP_VERSION}" ); then
	err "step=npm-install failed"
	exit 1
fi
log "step=npm-install ok"

export PLAYWRIGHT_MCP_BIN="${MCP_DIR}/node_modules/.bin/playwright-mcp"

log "step=playwright-install installing chromium"
if ! ( cd "$MCP_DIR" && env -u GH_TOKEN -u GITHUB_TOKEN -u CURSOR_API_KEY npx playwright install chromium ); then
	err "step=playwright-install failed"
	exit 1
fi
log "step=playwright-install ok"

cd "$REPO_ROOT"

if [[ -z "${CURSOR_API_KEY:-}" ]]; then
	err "step=actor CURSOR_API_KEY is required"
	exit 1
fi

log "step=claim recording the capture attempt on the PR"
if ! bash "${SCRIPT_DIR}/claim-capture.sh"; then
	err "step=claim failed; not running the agent"
	exit 1
fi

log "step=actor running live browser agent via Playwright MCP"
if ! bash "${SCRIPT_DIR}/act.sh"; then
	err "step=actor failed png_count=$(png_count)"
	if [[ "$(png_count)" -eq 0 ]]; then
		bash "${SCRIPT_DIR}/report-failure.sh" || err "step=report-failure failed"
		exit 1
	fi
fi
log "step=actor done png_count=$(png_count)"

bash "${SCRIPT_DIR}/render-media.sh" || err "step=render-media failed (continuing with screenshots only)"

log "step=judge verifying screenshots against Pass/Fail"
bash "${SCRIPT_DIR}/judge.sh" || true

export VISUAL_PROOF_SOURCE="actor"
export GITHUB_SERVER_URL="${GITHUB_SERVER_URL:-https://github.com}"
export GITHUB_RUN_ID="${GITHUB_RUN_ID:-0}"
log "step=post-comment about to run post-comment.sh GITHUB_RUN_ID=${GITHUB_RUN_ID}"
if ! bash "${SCRIPT_DIR}/post-comment.sh"; then
	err "step=post-comment failed"
	exit 1
fi
log "step=done"
