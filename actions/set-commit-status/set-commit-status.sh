#!/usr/bin/env bash
# Sets a commit status on a SHA. Inputs are validated before they reach the API
# call, and the description is cut to the 140 characters GitHub accepts.

set -euo pipefail

REPOSITORY="${REPOSITORY:-}"
SHA="${SHA:-}"
STATE="${STATE:-}"
CONTEXT="${CONTEXT:-}"
DESCRIPTION="${DESCRIPTION:-}"
TARGET_URL="${TARGET_URL:-}"

fail() {
	echo "::error::$1"
	exit 1
}

[[ "$REPOSITORY" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || fail "repository must be owner/name."
[[ "$SHA" =~ ^[0-9a-f]{40}$ ]] || fail "sha must be a full 40 character commit SHA."
[[ "$STATE" =~ ^(error|failure|pending|success)$ ]] || fail "state must be error, failure, pending or success."
[[ -n "$CONTEXT" ]] || fail "context is required."

args=(-f "state=${STATE}" -f "context=${CONTEXT}" -f "description=${DESCRIPTION:0:140}")
if [[ -n "$TARGET_URL" ]]; then
	args+=(-f "target_url=${TARGET_URL}")
fi

gh api "repos/${REPOSITORY}/statuses/${SHA}" "${args[@]}" > /dev/null
