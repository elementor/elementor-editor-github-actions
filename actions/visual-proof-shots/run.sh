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

parse_visual_proof_section() {
	gh pr view "$PR_NUMBER" --repo "$GITHUB_REPOSITORY" --json body --jq .body | node -e '
	const { shouldCaptureVisualProof, extractBrokenCaption, buildOverlayCaption } = require(process.argv[1]);
	const fs = require("fs");
	const body = fs.readFileSync(0, "utf8");
	const result = shouldCaptureVisualProof(body);
	const broken = extractBrokenCaption(result.section);
	const overlay = buildOverlayCaption(result.section);
	process.stdout.write(JSON.stringify({ ...result, broken, overlay }));
	' "${SCRIPT_DIR}/../visual-proof/parse-section.cjs"
}

log "step=start PR_NUMBER=${PR_NUMBER} HEAD_SHA=${HEAD_SHA} GITHUB_REPOSITORY=${GITHUB_REPOSITORY}"

log "step=parse-section about to read PR body via gh|node"
DECISION=$(parse_visual_proof_section)

if [[ "$(echo "$DECISION" | jq -r .reason)" == "missing-section" ]]; then
	log "step=wait-author polling PR body for Visual proof (up to 4 minutes)"
	for _ in 1 2 3 4 5 6 7 8; do
		sleep 30
		DECISION=$(parse_visual_proof_section)
		REASON=$(echo "$DECISION" | jq -r .reason)
		log "step=wait-author reason=${REASON}"
		if [[ "$REASON" != "missing-section" ]]; then
			break
		fi
	done
fi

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

log "step=actor running live browser agent via Playwright MCP"
if ! bash "${SCRIPT_DIR}/act.sh"; then
	err "step=actor failed png_count=$(png_count)"
	if [[ "$(png_count)" -eq 0 ]]; then
		exit 1
	fi
fi
log "step=actor done png_count=$(png_count)"

RAW_VIDEO=$(node -e '
const fs = require("fs");
const path = require("path");
const dir = process.argv[1];
if (!fs.existsSync(dir)) process.exit(0);
const files = fs.readdirSync(dir)
	.filter((f) => f.endsWith(".webm"))
	.map((f) => { const p = path.join(dir, f); return { p, size: fs.statSync(p).size }; })
	.sort((a, b) => b.size - a.size);
if (files.length) process.stdout.write(files[0].p);
' "${OUT_DIR}/video-raw" 2>/dev/null || true)
if [[ -n "$RAW_VIDEO" && -f "$RAW_VIDEO" ]]; then
	cp "$RAW_VIDEO" "${OUT_DIR}/visual-proof-raw.webm"
	log "step=video found raw recording $(basename "$RAW_VIDEO")"
	if command -v ffmpeg >/dev/null 2>&1; then
		log "step=ffmpeg trimming frozen frames to visual-proof.mp4"
		if ffmpeg -y -i "${OUT_DIR}/visual-proof-raw.webm" \
			-vf "mpdecimate=hi=64*12:lo=64*5:frac=0.33,setpts=N/FRAME_RATE/TB" \
			-an -c:v libx264 -pix_fmt yuv420p -movflags +faststart \
			"${OUT_DIR}/visual-proof.mp4" >/dev/null 2>&1; then
			log "step=ffmpeg mp4 ok"
		else
			err "step=ffmpeg trim failed; falling back to plain transcode"
			ffmpeg -y -i "${OUT_DIR}/visual-proof-raw.webm" \
				-an -c:v libx264 -pix_fmt yuv420p -movflags +faststart \
				"${OUT_DIR}/visual-proof.mp4" >/dev/null 2>&1 || true
		fi

		if [[ -f "${OUT_DIR}/visual-proof.mp4" ]]; then
			log "step=ffmpeg generating inline visual-proof.gif"
			PALETTE=$(mktemp /tmp/vp-palette-XXXXXX.png)
			if ffmpeg -y -t 25 -i "${OUT_DIR}/visual-proof.mp4" \
				-vf "fps=6,scale=960:-1:flags=lanczos,palettegen=stats_mode=diff" \
				"$PALETTE" >/dev/null 2>&1 && \
				ffmpeg -y -t 25 -i "${OUT_DIR}/visual-proof.mp4" -i "$PALETTE" \
				-lavfi "fps=6,scale=960:-1:flags=lanczos[x];[x][1:v]paletteuse=dither=bayer:bayer_scale=3" \
				"${OUT_DIR}/visual-proof.gif" >/dev/null 2>&1; then
				log "step=ffmpeg gif ok"
			else
				err "step=ffmpeg gif failed (continuing without gif)"
			fi
			rm -f "$PALETTE"
		fi
	fi
else
	log "step=video no raw webm found in ${OUT_DIR}/video-raw"
fi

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
