#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
POLL_MAX_ATTEMPTS=8
POLL_INTERVAL_SECONDS=30
WRITE_GITHUB_OUTPUT=false

if [[ "${1:-}" == "--github-output" ]]; then
	WRITE_GITHUB_OUTPUT=true
fi

parse_section() {
	gh pr view "$PR_NUMBER" --repo "$GITHUB_REPOSITORY" --json body --jq .body | node -e '
	const { shouldCaptureVisualProof, extractBrokenCaption, buildOverlayCaption } = require(process.argv[1]);
	const fs = require("fs");
	const body = fs.readFileSync(0, "utf8");
	const result = shouldCaptureVisualProof(body);
	const broken = extractBrokenCaption(result.section);
	const overlay = buildOverlayCaption(result.section);
	process.stdout.write(JSON.stringify({ ...result, broken, overlay }));
	' "${SCRIPT_DIR}/parse-section.cjs"
}

DECISION=$(parse_section)
REASON=$(echo "$DECISION" | jq -r .reason)

if [[ "$REASON" == "missing-section" ]]; then
	echo "[visual-proof] step=wait-author polling PR body for Visual proof" >&2
	for ((attempt = 1; attempt <= POLL_MAX_ATTEMPTS; attempt++)); do
		sleep "$POLL_INTERVAL_SECONDS"
		DECISION=$(parse_section)
		REASON=$(echo "$DECISION" | jq -r .reason)
		echo "[visual-proof] step=wait-author attempt=${attempt}/${POLL_MAX_ATTEMPTS} reason=${REASON}" >&2
		if [[ "$REASON" != "missing-section" ]]; then
			break
		fi
	done
fi

CAPTURE=$(echo "$DECISION" | jq -r .capture)
echo "[visual-proof] pre-check reason=${REASON} capture=${CAPTURE}" >&2

if [[ "$WRITE_GITHUB_OUTPUT" == "true" ]]; then
	echo "should_capture=${CAPTURE}" >> "$GITHUB_OUTPUT"
else
	printf '%s\n' "$DECISION"
fi
