#!/usr/bin/env bash
set -euo pipefail

# Recorded before the paid agent run, so a failed or cancelled capture is not repeated on every push.

MARKER="<!-- visual-proof-ci -->"
COMMENT_AUTHOR="github-actions[bot]"
RECAPTURE_LABEL="recapture-visual-proof"
ISSUE_API="repos/${GITHUB_REPOSITORY}/issues/${PR_NUMBER}"

existing_comments=$(
	gh api "${ISSUE_API}/comments" --paginate \
		--jq ".[] | select(.user.login == \"${COMMENT_AUTHOR}\" and (.body | contains(\"${MARKER}\"))) | .id"
)

if [[ -z "$existing_comments" ]]; then
	body=$(printf '%s\n' \
		"$MARKER" \
		"## Visual proof" \
		"" \
		"Capture started. Screenshots replace this message when it finishes." \
		"" \
		"_Captured once per PR. If no screenshots appear, or to capture again, add the \`${RECAPTURE_LABEL}\` label, then push or re-run this job._")
	gh api "${ISSUE_API}/comments" -f body="$body" >/dev/null
fi

recapture_requested=$(
	gh api "${ISSUE_API}/labels" --paginate --jq ".[].name | select(. == \"${RECAPTURE_LABEL}\")"
)

if [[ -n "$recapture_requested" ]]; then
	gh api "${ISSUE_API}/labels/${RECAPTURE_LABEL}" -X DELETE >/dev/null
fi
