#!/usr/bin/env bash
set -euo pipefail

# Upload PNGs, GIF, and MP4 to ci/visual-proof-assets in a single commit and comment on the PR.

ARTIFACTS_DIR="${VISUAL_PROOF_OUT_DIR:-visual-proof-shots}"
MARKER="<!-- visual-proof-ci -->"
ASSETS_BRANCH="ci/visual-proof-assets"
RECAPTURE_LABEL="recapture-visual-proof"
MAX_SHOTS="${VISUAL_PROOF_MAX_SHOTS:-6}"
MAX_GIF_BYTES="${VISUAL_PROOF_MAX_GIF_BYTES:-15000000}"
MAX_VIDEO_BYTES="${VISUAL_PROOF_MAX_VIDEO_BYTES:-40000000}"
MAX_REF_RETRIES=3

log() {
	echo "[visual-proof:comment] $*"
}

err() {
	echo "[visual-proof:comment] $*" >&2
}

gh_api() {
	local err_file
	err_file=$(mktemp)
	if ! gh api "$@" 2>"$err_file"; then
		err "gh api failed: $*"
		err "$(cat "$err_file")"
		rm -f "$err_file"
		return 1
	fi
	rm -f "$err_file"
}

require_env() {
	local name="$1"
	if [[ -z "${!name:-}" ]]; then
		err "${name} is required"
		exit 1
	fi
}

require_env GITHUB_REPOSITORY
require_env GITHUB_SERVER_URL
require_env GITHUB_RUN_ID
require_env PR_NUMBER

run_url="${GITHUB_SERVER_URL}/${GITHUB_REPOSITORY}/actions/runs/${GITHUB_RUN_ID}"

log "step=start PR_NUMBER=${PR_NUMBER} assets_branch=${ASSETS_BRANCH} ARTIFACTS_DIR=${ARTIFACTS_DIR}"

png_count=0
if [[ -d "$ARTIFACTS_DIR" ]]; then
	png_count=$(find "$ARTIFACTS_DIR" -maxdepth 1 -type f -name '*.png' | wc -l | tr -d ' ')
fi
log "step=scan png_count=${png_count}"

if [[ ! -d "$ARTIFACTS_DIR" ]] || [[ "$png_count" -eq 0 ]]; then
	log "No PNG shots in ${ARTIFACTS_DIR}; skipping comment"
	exit 0
fi

ensure_assets_branch() {
	if gh_api "repos/${GITHUB_REPOSITORY}/git/ref/heads/${ASSETS_BRANCH}" &>/dev/null; then
		log "step=assets-branch exists=${ASSETS_BRANCH}"
		return 0
	fi
	log "step=assets-branch creating ${ASSETS_BRANCH}"
	local default_branch base_sha
	default_branch=$(gh_api "repos/${GITHUB_REPOSITORY}" --jq .default_branch)
	base_sha=$(gh_api "repos/${GITHUB_REPOSITORY}/git/ref/heads/${default_branch}" --jq .object.sha)
	gh_api "repos/${GITHUB_REPOSITORY}/git/refs" \
		-f ref="refs/heads/${ASSETS_BRANCH}" \
		-f sha="${base_sha}" >/dev/null
}

TREE_ENTRIES_FILE=$(mktemp)
trap 'rm -f "$TREE_ENTRIES_FILE"' EXIT

stage_blob() {
	local local_path="$1"
	local repo_path="$2"
	local b64_file payload_file blob_sha

	b64_file=$(mktemp)
	payload_file=$(mktemp)
	base64 -w 0 "$local_path" >"$b64_file"
	jq -n \
		--rawfile content "$b64_file" \
		'{content: $content, encoding: "base64"}' >"$payload_file"
	blob_sha=$(gh_api "repos/${GITHUB_REPOSITORY}/git/blobs" -X POST --input "$payload_file" --jq .sha || true)
	rm -f "$b64_file" "$payload_file"
	if [[ -z "$blob_sha" ]]; then
		return 1
	fi
	jq -n \
		--arg path "$repo_path" \
		--arg sha "$blob_sha" \
		'{path: $path, mode: "100644", type: "blob", sha: $sha}' >>"$TREE_ENTRIES_FILE"
	echo "${GITHUB_SERVER_URL}/${GITHUB_REPOSITORY}/raw/${ASSETS_BRANCH}/${repo_path}"
}

commit_staged_blobs() {
	if [[ ! -s "$TREE_ENTRIES_FILE" ]]; then
		log "step=commit nothing staged"
		return 0
	fi

	local message="Visual proof assets (PR ${PR_NUMBER}, run ${GITHUB_RUN_ID})"
	local attempt=1
	while [[ "$attempt" -le "$MAX_REF_RETRIES" ]]; do
		local parent_sha base_tree tree_payload tree_sha commit_payload commit_sha
		parent_sha=$(gh_api "repos/${GITHUB_REPOSITORY}/git/ref/heads/${ASSETS_BRANCH}" --jq .object.sha)
		base_tree=$(gh_api "repos/${GITHUB_REPOSITORY}/git/commits/${parent_sha}" --jq .tree.sha)

		tree_payload=$(mktemp)
		jq -s --arg base_tree "$base_tree" '{base_tree: $base_tree, tree: .}' "$TREE_ENTRIES_FILE" >"$tree_payload"
		tree_sha=$(gh_api "repos/${GITHUB_REPOSITORY}/git/trees" -X POST --input "$tree_payload" --jq .sha)
		rm -f "$tree_payload"

		commit_payload=$(mktemp)
		jq -n \
			--arg message "$message" \
			--arg tree "$tree_sha" \
			--arg parent "$parent_sha" \
			'{message: $message, tree: $tree, parents: [$parent]}' >"$commit_payload"
		commit_sha=$(gh_api "repos/${GITHUB_REPOSITORY}/git/commits" -X POST --input "$commit_payload" --jq .sha)
		rm -f "$commit_payload"

		if gh_api "repos/${GITHUB_REPOSITORY}/git/refs/heads/${ASSETS_BRANCH}" \
			-X PATCH -f sha="$commit_sha" -F force=false >/dev/null; then
			log "step=commit ok sha=${commit_sha} attempt=${attempt}"
			return 0
		fi

		err "step=commit ref update failed (attempt ${attempt}/${MAX_REF_RETRIES}); retrying"
		attempt=$((attempt + 1))
		sleep 2
	done

	err "step=commit failed after ${MAX_REF_RETRIES} attempts"
	return 1
}

log "step=assets-branch ensuring ${ASSETS_BRANCH}"
ensure_assets_branch

COMMENT_SECTIONS=()
COMMENT_SECTIONS+=("${MARKER}")
COMMENT_SECTIONS+=("## Visual proof")
COMMENT_SECTIONS+=("")

if [[ -f "${ARTIFACTS_DIR}/verdict.json" ]]; then
	verdict=$(jq -r '.verdict // "inconclusive"' "${ARTIFACTS_DIR}/verdict.json" 2>/dev/null || echo "inconclusive")
	verdict_reason=$(jq -r '.reason // ""' "${ARTIFACTS_DIR}/verdict.json" 2>/dev/null || echo "")
	case "$verdict" in
		pass)
			verdict_label="PASS"
			;;
		fail)
			verdict_label="FAIL"
			;;
		*)
			verdict_label="INCONCLUSIVE"
			;;
	esac
	if [[ -n "$verdict_reason" ]]; then
		COMMENT_SECTIONS+=("**Verdict: ${verdict_label}** — ${verdict_reason}")
	else
		COMMENT_SECTIONS+=("**Verdict: ${verdict_label}**")
	fi
	COMMENT_SECTIONS+=("")
fi

COMMENT_SECTIONS+=("Recorded by a live browser agent (Playwright MCP) against a fresh ddev WordPress site running this PR’s build, following **Steps** from the PR’s **Visual proof** section.")
COMMENT_SECTIONS+=("")

if [[ -f "${ARTIFACTS_DIR}/visual-proof.gif" ]]; then
	gif_size=$(wc -c < "${ARTIFACTS_DIR}/visual-proof.gif" | tr -d ' ')
	log "step=stage-gif bytes=${gif_size}"
	if [[ "$gif_size" -le "$MAX_GIF_BYTES" ]]; then
		gpath="ci/visual-proof/pr-${PR_NUMBER}/run-${GITHUB_RUN_ID}/visual-proof.gif"
		if gurl=$(stage_blob "${ARTIFACTS_DIR}/visual-proof.gif" "$gpath"); then
			COMMENT_SECTIONS+=("**Recording**")
			COMMENT_SECTIONS+=("![visual-proof.gif](${gurl})")
			COMMENT_SECTIONS+=("")
		fi
	else
		err "step=stage-gif skipped (over ${MAX_GIF_BYTES} bytes)"
	fi
fi

video_file=""
if [[ -f "${ARTIFACTS_DIR}/visual-proof.mp4" ]]; then
	video_file="${ARTIFACTS_DIR}/visual-proof.mp4"
elif [[ -f "${ARTIFACTS_DIR}/visual-proof-raw.webm" ]]; then
	video_file="${ARTIFACTS_DIR}/visual-proof-raw.webm"
fi

if [[ -n "$video_file" ]]; then
	video_size=$(wc -c < "$video_file" | tr -d ' ')
	log "step=stage-video file=$(basename "$video_file") bytes=${video_size}"
	if [[ "$video_size" -le "$MAX_VIDEO_BYTES" ]]; then
		vname=$(basename "$video_file")
		vpath="ci/visual-proof/pr-${PR_NUMBER}/run-${GITHUB_RUN_ID}/${vname}"
		if vurl=$(stage_blob "$video_file" "$vpath"); then
			COMMENT_SECTIONS+=("Full video: [${vname}](${vurl})")
			COMMENT_SECTIONS+=("")
		fi
	else
		err "step=stage-video skipped (over ${MAX_VIDEO_BYTES} bytes); see workflow artifacts"
	fi
fi

count=0
while IFS= read -r -d '' file; do
	count=$((count + 1))
	name=$(basename "$file")
	object_path="ci/visual-proof/pr-${PR_NUMBER}/run-${GITHUB_RUN_ID}/${name}"
	log "step=stage-png name=${name}"
	if url=$(stage_blob "$file" "$object_path"); then
		COMMENT_SECTIONS+=("**${name}**")
		COMMENT_SECTIONS+=("![${name}](${url})")
		COMMENT_SECTIONS+=("")
	fi
	if [[ "$count" -ge "$MAX_SHOTS" ]]; then
		break
	fi
done < <(find "$ARTIFACTS_DIR" -maxdepth 1 -type f -name '*.png' -print0 | sort -z)

log "step=commit committing all staged assets in a single commit"
if ! commit_staged_blobs; then
	err "step=commit failed; assets will not be visible in comment"
	COMMENT_SECTIONS+=("> [!WARNING]")
	COMMENT_SECTIONS+=("> Failed to upload visual-proof assets to \`${ASSETS_BRANCH}\` after ${MAX_REF_RETRIES} attempts. Recording and screenshots may be missing from this comment.")
	COMMENT_SECTIONS+=("")
fi

COMMENT_SECTIONS+=("_Also on the [workflow run](${run_url})._")
COMMENT_SECTIONS+=("")
COMMENT_SECTIONS+=("_Captured once per PR. To capture again, add the \`${RECAPTURE_LABEL}\` label, then push or re-run this job._")

COMMENT_BODY=$(printf '%s\n' "${COMMENT_SECTIONS[@]}")

log "step=find-comment looking for existing visual-proof-ci marker"
existing_id=$(
	gh_api "repos/${GITHUB_REPOSITORY}/issues/${PR_NUMBER}/comments" --paginate \
		--jq "[.[] | select(.body | contains(\"${MARKER}\")) | .id][0] // empty"
)

payload=$(jq -n --arg body "$COMMENT_BODY" '{body: $body}')

if [[ -n "${existing_id:-}" && "${existing_id}" != "null" ]]; then
	log "step=upsert mode=update comment_id=${existing_id}"
	echo "$payload" | gh_api "repos/${GITHUB_REPOSITORY}/issues/comments/${existing_id}" -X PATCH --input - >/dev/null
	log "Updated visual-proof comment ${existing_id} on PR ${PR_NUMBER}"
else
	log "step=upsert mode=create"
	echo "$payload" | gh_api "repos/${GITHUB_REPOSITORY}/issues/${PR_NUMBER}/comments" --input - >/dev/null
	log "Posted visual-proof comment on PR ${PR_NUMBER}"
fi

has_recapture_label=$(
	gh_api "repos/${GITHUB_REPOSITORY}/issues/${PR_NUMBER}/labels" --paginate \
		--jq ".[].name | select(. == \"${RECAPTURE_LABEL}\")" || true
)
if [[ -n "$has_recapture_label" ]]; then
	log "step=label removing ${RECAPTURE_LABEL}"
	gh_api "repos/${GITHUB_REPOSITORY}/issues/${PR_NUMBER}/labels/${RECAPTURE_LABEL}" -X DELETE >/dev/null || true
fi

log "step=done"
