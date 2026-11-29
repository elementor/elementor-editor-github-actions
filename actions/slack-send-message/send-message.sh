#!/usr/bin/env bash
# Posts a message to a Slack channel or, when the target is a user ID, to a DM
# with that user. An @username is passed to Slack as is. Untrusted text can be escaped, truncated and wrapped in a code
# block so that it cannot trigger mentions or links.

set -euo pipefail

SLACK_API="${SLACK_API:-https://slack.com/api}"
CHANNEL="${CHANNEL:-}"
TITLE="${TITLE:-}"
TEXT="${TEXT:-}"
TEXT_FILE="${TEXT_FILE:-}"
CODE_BLOCK="${CODE_BLOCK:-false}"
ESCAPE="${ESCAPE:-true}"
MAX_LENGTH="${MAX_LENGTH:-3500}"
DRY_RUN="${DRY_RUN:-false}"

fail() {
	echo "::error::$1"
	exit 1
}

output() {
	echo "$1=$2" >> "${GITHUB_OUTPUT:-/dev/null}"
}

[[ "$CHANNEL" =~ ^([CGDUW][A-Z0-9]+|@[A-Za-z0-9._-]+)$ ]] || fail "channel must be a Slack channel ID, user ID or @username."
[[ "$CODE_BLOCK" == "true" || "$CODE_BLOCK" == "false" ]] || fail "code-block must be true or false."
[[ "$ESCAPE" == "true" || "$ESCAPE" == "false" ]] || fail "escape must be true or false."
[[ "$DRY_RUN" == "true" || "$DRY_RUN" == "false" ]] || fail "dry-run must be true or false."
[[ "$MAX_LENGTH" =~ ^[0-9]+$ ]] || fail "max-length must be a number."

if [[ -n "$TEXT_FILE" ]]; then
	[[ -f "$TEXT_FILE" ]] || fail "text-file does not exist."
	body="$(cat "$TEXT_FILE")"
else
	body="$TEXT"
fi
[[ -n "$body" ]] || fail "Pass text or text-file."

build_payload() {
	local channel="$1"
	jq -cn \
		--arg channel "$channel" \
		--arg title "$TITLE" \
		--arg body "$body" \
		--argjson escape "$ESCAPE" \
		--argjson code "$CODE_BLOCK" \
		--argjson max "$MAX_LENGTH" '
		(if ($body | length) > $max then ($body | .[0:$max]) + "…" else $body end) as $cut
		| ($cut
			| if $escape then gsub("&"; "&amp;") | gsub("<"; "&lt;") | gsub(">"; "&gt;") else . end
			| if $code then gsub("```"; "ʼʼʼ") else . end) as $safe
		| {
			channel: $channel,
			text: (
				(if $title != "" then $title + "\n" else "" end)
				+ (if $code then "```" + $safe + "```" else $safe end)
			)
		}'
}

if [[ "$DRY_RUN" == "true" ]]; then
	build_payload "$CHANNEL"
	exit 0
fi

: "${SLACK_TOKEN:?slack-token is required}"

# Calls a Slack API method and stores the response in REPLY. It is not run in a
# subshell, so a failure reaches the workflow log as an error annotation.
slack_call() {
	local method="$1" payload="$2"
	REPLY="$(printf '%s' "$payload" | curl -sS --fail-with-body --retry 3 -X POST \
		-H "Authorization: Bearer ${SLACK_TOKEN}" \
		-H "Content-type: application/json; charset=utf-8" \
		--data-binary @- \
		"${SLACK_API}/${method}")" || fail "Slack ${method} request failed."
	if [[ "$(jq -r '.ok // empty' <<< "$REPLY")" != "true" ]]; then
		fail "Slack ${method} failed: $(jq -r '.error // "unknown error"' <<< "$REPLY")"
	fi
}

target="$CHANNEL"
if [[ "$CHANNEL" =~ ^[UW] ]]; then
	slack_call conversations.open "$(jq -cn --arg users "$CHANNEL" '{users:$users}')"
	target="$(jq -r '.channel.id // empty' <<< "$REPLY")"
	[[ -n "$target" ]] || fail "Slack did not return a DM channel."
fi

slack_call chat.postMessage "$(build_payload "$target")"
output ts "$(jq -r '.ts // empty' <<< "$REPLY")"
output channel "$(jq -r '.channel // empty' <<< "$REPLY")"
