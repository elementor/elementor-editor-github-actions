#!/usr/bin/env bash
set -euo pipefail

# Adds the failure to the claimed comment and keeps screenshots from an earlier capture.

MARKER="<!-- visual-proof-ci -->"
FAILURE_MARKER="<!-- visual-proof-failure -->"
STARTED_PREFIX="Capture started."
COMMENT_AUTHOR="github-actions[bot]"
RECAPTURE_LABEL="recapture-visual-proof"
REPO_API="repos/${GITHUB_REPOSITORY}"
RUN_URL="${GITHUB_SERVER_URL:-https://github.com}/${GITHUB_REPOSITORY}/actions/runs/${GITHUB_RUN_ID:-0}"

reason="The browser agent failed."
if [[ -s "${VISUAL_PROOF_FAILURE_FILE:-}" ]]; then
	reason=$(cat "$VISUAL_PROOF_FAILURE_FILE")
fi

comment_id=$(
	gh api "${REPO_API}/issues/${PR_NUMBER}/comments" --paginate \
		--jq ".[] | select(.user.login == \"${COMMENT_AUTHOR}\" and (.body | contains(\"${MARKER}\"))) | .id" |
		sed -n '1p'
)
if [[ -z "$comment_id" ]]; then
	echo "[visual-proof:failure] no claimed comment to update" >&2
	exit 1
fi

current_body=$(gh api "${REPO_API}/issues/comments/${comment_id}" --jq .body)

jq -n \
	--arg current "$current_body" \
	--arg failure_marker "$FAILURE_MARKER" \
	--arg started "$STARTED_PREFIX" \
	--arg failure "**Capture blocked:** ${reason} See the [workflow run](${RUN_URL}). To retry, add the \`${RECAPTURE_LABEL}\` label, then push or re-run this job." \
	'($current | split($failure_marker)[0] | split("\n") | map(select(startswith($started) | not)) | join("\n") | sub("\\s+$"; "")) as $kept
	| {body: ($kept + "\n\n" + $failure_marker + "\n" + $failure)}' |
	gh api "${REPO_API}/issues/comments/${comment_id}" -X PATCH --input - >/dev/null
