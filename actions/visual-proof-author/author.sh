#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="${GITHUB_WORKSPACE:-$(pwd)}"

log() {
	echo "[visual-proof:author] $*"
}

err() {
	echo "[visual-proof:author] $*" >&2
}

require_env() {
	local name="$1"
	if [[ -z "${!name:-}" ]]; then
		err "${name} is required"
		exit 1
	fi
}

require_env GH_TOKEN
require_env GITHUB_REPOSITORY
require_env PR_NUMBER
require_env PR_HEAD_SHA
require_env PR_BASE_SHA
require_env CURSOR_API_KEY

log "step=start PR_NUMBER=${PR_NUMBER} HEAD_SHA=${PR_HEAD_SHA} BASE_SHA=${PR_BASE_SHA}"

log "step=parse-section reading PR body"
DECISION=$(
	gh pr view "$PR_NUMBER" --repo "$GITHUB_REPOSITORY" --json body --jq .body | node -e '
	const { shouldCaptureVisualProof } = require(process.argv[1]);
	const fs = require("fs");
	const body = fs.readFileSync(0, "utf8");
	process.stdout.write(JSON.stringify(shouldCaptureVisualProof(body)));
	' "${SCRIPT_DIR}/../visual-proof/parse-section.cjs"
)

REASON=$(echo "$DECISION" | jq -r .reason)
log "step=parse-section reason=${REASON}"

if [[ "$REASON" != "missing-section" ]]; then
	log "step=skip section already present (${REASON})"
	exit 0
fi

PROMPT_FILE="${SCRIPT_DIR}/author-prompt.md"
if [[ -n "${VISUAL_PROOF_SKILL_FILE:-}" && -f "$VISUAL_PROOF_SKILL_FILE" ]]; then
	SKILL_FILE="$VISUAL_PROOF_SKILL_FILE"
else
	SKILL_FILE="${SCRIPT_DIR}/skill.md"
fi

if [[ -n "${VISUAL_PROOF_EXAMPLES_FILE:-}" && -f "$VISUAL_PROOF_EXAMPLES_FILE" ]]; then
	EXAMPLES_FILE="$VISUAL_PROOF_EXAMPLES_FILE"
else
	EXAMPLES_FILE="${SCRIPT_DIR}/examples.md"
fi

if [[ ! -f "$PROMPT_FILE" || ! -f "$SKILL_FILE" ]]; then
	err "author prompt or visual-proof skill is missing"
	exit 1
fi

PROMPT=$(cat "$PROMPT_FILE")
SKILL=$(cat "$SKILL_FILE")
EXAMPLES=""
if [[ -f "$EXAMPLES_FILE" ]]; then
	EXAMPLES=$(cat "$EXAMPLES_FILE")
fi

PR_META=$(gh pr view "$PR_NUMBER" --repo "$GITHUB_REPOSITORY" --json title,body,headRefName,labels 2>/dev/null || echo '{}')
JIRA_PROJECT_REGEX=$(printf '%s' "${JIRA_PROJECT_KEYS:-ED}" | tr -cd 'A-Za-z0-9,' | sed 's/,/|/g')
JIRA_KEY=""
if [[ -n "$JIRA_PROJECT_REGEX" ]]; then
	JIRA_KEY=$(printf '%s' "$PR_META" | jq -r '[.title, .headRefName, .body] | join(" ")' | grep -oE "\b(${JIRA_PROJECT_REGEX})-[0-9]+\b" | head -1 || true)
fi

JIRA_CONTEXT="Unavailable"
if [[ -n "$JIRA_KEY" && -n "${JIRA_API_EMAIL:-}" && -n "${JIRA_API_TOKEN:-}" ]]; then
	log "step=jira fetching ${JIRA_KEY}"
	JIRA_RAW=$(curl -fsS --max-time 15 -u "${JIRA_API_EMAIL}:${JIRA_API_TOKEN}" \
		-H 'Accept: application/json' \
		"https://elementor.atlassian.net/rest/api/3/issue/${JIRA_KEY}?fields=summary,description,issuetype,security,labels" 2>/dev/null || true)
	if [[ -n "$JIRA_RAW" ]]; then
		JIRA_CONTEXT=$(printf '%s' "$JIRA_RAW" | node -e '
		const fs = require("fs");
		const data = JSON.parse(fs.readFileSync(0, "utf8"));
		const fields = data.fields || {};
		const type = fields.issuetype ? fields.issuetype.name : "";
		const labels = Array.isArray(fields.labels) ? fields.labels : [];
		const restrictedRe = /security|cve|vuln|appsec|private/i;
		const isRestricted =
			Boolean(fields.security) ||
			restrictedRe.test(type) ||
			labels.some((l) => restrictedRe.test(String(l)));
		if (isRestricted) {
			process.stdout.write("Unavailable (restricted issue)");
			process.exit(0);
		}
		const summary = fields.summary || "";
		const extractText = (node) => {
			if (!node) return "";
			if (typeof node === "string") return node;
			if (node.text) return node.text;
			if (Array.isArray(node.content)) {
				return node.content.map(extractText).join(node.type === "paragraph" ? "\n" : " ");
			}
			return "";
		};
		const desc = extractText(fields.description).replace(/\n{3,}/g, "\n\n").trim().slice(0, 2500);
		process.stdout.write(`Key: ${data.key || ""}\nType: ${type}\nSummary: ${summary}\nDescription:\n${desc}`);
		' 2>/dev/null || echo "Unavailable")
	fi
fi
unset JIRA_API_EMAIL JIRA_API_TOKEN

cd "$REPO_ROOT"

CHANGED_TESTS=$(git diff --name-only "${PR_BASE_SHA}...${PR_HEAD_SHA}" 2>/dev/null | grep -E '(tests/playwright/|\.(spec|test)\.(js|ts|tsx|jsx|php)$)' || true)
TESTS_CONTEXT="None"
if [[ -n "$CHANGED_TESTS" ]]; then
	TESTS_DIFF=$(git diff "${PR_BASE_SHA}...${PR_HEAD_SHA}" -- $CHANGED_TESTS 2>/dev/null | head -n 200 || true)
	TESTS_CONTEXT=$(printf 'Changed test files:\n%s\n\nDiff excerpt:\n%s' "$CHANGED_TESTS" "$TESTS_DIFF")
fi

DYNAMIC_CONTEXT=$(cat << EOF
## Runtime
- Product: ${PRODUCT_NAME:-Elementor}
- Repository: ${GITHUB_REPOSITORY}
- PR Number: ${PR_NUMBER}
- PR Head SHA: ${PR_HEAD_SHA}
- PR Base SHA: ${PR_BASE_SHA}
- Default active experiments in ddev: e_atomic_elements, container, e_opt_in_v4
- Allowed Setup WP-CLI prefixes: wp elementor experiments activate, wp post create, wp option update, wp option add, wp plugin activate

## Jira Ticket
${JIRA_CONTEXT}

## Changed Tests
${TESTS_CONTEXT}

## Skill
${SKILL}

## Examples
${EXAMPLES}
EOF
)

MODEL="${PR_REVIEW_MODEL:-}"
log "step=cursor-agent about to author Visual proof model=${MODEL:-default}"

set +e
if [[ -n "$MODEL" ]]; then
	timeout 300 env -u JIRA_API_EMAIL -u JIRA_API_TOKEN cursor-agent --force --trust --model "$MODEL" --output-format=text --print "$PROMPT" "$DYNAMIC_CONTEXT"
else
	timeout 300 env -u JIRA_API_EMAIL -u JIRA_API_TOKEN cursor-agent --force --trust --output-format=text --print "$PROMPT" "$DYNAMIC_CONTEXT"
fi
AGENT_EXIT=$?
set -e

if [[ "$AGENT_EXIT" -eq 124 ]]; then
	err "step=cursor-agent timed out after 5 minutes"
	exit 1
fi
if [[ "$AGENT_EXIT" -ne 0 ]]; then
	err "step=cursor-agent failed exit=${AGENT_EXIT}"
	exit "$AGENT_EXIT"
fi

AFTER=$(
	gh pr view "$PR_NUMBER" --repo "$GITHUB_REPOSITORY" --json body --jq .body | node -e '
	const { shouldCaptureVisualProof } = require(process.argv[1]);
	const fs = require("fs");
	const body = fs.readFileSync(0, "utf8");
	process.stdout.write(JSON.stringify(shouldCaptureVisualProof(body)));
	' "${SCRIPT_DIR}/../visual-proof/parse-section.cjs"
)
AFTER_REASON=$(echo "$AFTER" | jq -r .reason)
log "step=verify reason=${AFTER_REASON}"

if [[ "$AFTER_REASON" == "missing-section" ]]; then
	err "cursor-agent finished but ## Visual proof is still missing"
	exit 1
fi

log "step=done"
