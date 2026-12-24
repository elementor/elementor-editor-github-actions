#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="${DDEV_PROJECT_DIR:-/tmp/ddev-visual-proof}"
PLUGIN_DIR="${VISUAL_PROOF_PLUGIN_DIR:-}"
PLUGIN_SLUG="${VISUAL_PROOF_PLUGIN_SLUG:-elementor}"
DEPENDENCY_PLUGIN_DIR="${VISUAL_PROOF_DEPENDENCY_PLUGIN_DIR:-}"
DEPENDENCY_PLUGIN_SLUG="${VISUAL_PROOF_DEPENDENCY_PLUGIN_SLUG:-elementor}"
SEED_SQL_FILE="${VISUAL_PROOF_SEED_SQL_FILE:-}"
WP_VERSION="${VISUAL_PROOF_WP_VERSION:-7.0.2}"
SECTION_FILE="${VISUAL_PROOF_SECTION_FILE:-}"
SITE_URL="https://visual-proof.ddev.site"

log() {
	echo "[visual-proof:ddev] $*"
}

err() {
	echo "[visual-proof:ddev] $*" >&2
}

retry() {
	local max_attempts="$1"
	shift
	local attempt=1
	until "$@"; do
		if [[ "$attempt" -ge "$max_attempts" ]]; then
			return 1
		fi
		err "command failed (attempt ${attempt}/${max_attempts}); retrying in 5s: $*"
		attempt=$((attempt + 1))
		sleep 5
	done
}

if [[ -z "$PLUGIN_DIR" || ! -d "$PLUGIN_DIR" ]]; then
	err "VISUAL_PROOF_PLUGIN_DIR is required and must be an existing directory"
	exit 1
fi

log "step=prepare project_dir=${PROJECT_DIR} plugin_slug=${PLUGIN_SLUG} wp_version=${WP_VERSION}"
rm -rf "$PROJECT_DIR"
mkdir -p "${PROJECT_DIR}/.ddev"
cp "${SCRIPT_DIR}/ddev/config.yaml" "${PROJECT_DIR}/.ddev/config.yaml"

cd "$PROJECT_DIR"

log "step=ddev-start"
ddev start

log "step=wp-download version=${WP_VERSION}"
retry 3 ddev wp core download --version="$WP_VERSION" --force

log "step=wp-install url=${SITE_URL}"
ddev wp core install \
	--url="$SITE_URL" \
	--title="Visual Proof" \
	--admin_user=admin \
	--admin_password=password \
	--admin_email=admin@example.com \
	--skip-email

log "step=wp-config"
ddev wp config set ELEMENTOR_SHOW_HIDDEN_EXPERIMENTS true --raw

if [[ -n "$DEPENDENCY_PLUGIN_DIR" ]]; then
	if [[ ! -d "$DEPENDENCY_PLUGIN_DIR" ]]; then
		err "VISUAL_PROOF_DEPENDENCY_PLUGIN_DIR is set but is not a directory: ${DEPENDENCY_PLUGIN_DIR}"
		exit 1
	fi
	if [[ "$DEPENDENCY_PLUGIN_SLUG" == "$PLUGIN_SLUG" ]]; then
		err "dependency-plugin-slug must differ from plugin-slug (${PLUGIN_SLUG})"
		exit 1
	fi
	log "step=install-dependency from=${DEPENDENCY_PLUGIN_DIR} slug=${DEPENDENCY_PLUGIN_SLUG}"
	mkdir -p "${PROJECT_DIR}/wp-content/plugins/${DEPENDENCY_PLUGIN_SLUG}"
	cp -a "${DEPENDENCY_PLUGIN_DIR}/." "${PROJECT_DIR}/wp-content/plugins/${DEPENDENCY_PLUGIN_SLUG}/"
	ddev wp plugin activate "$DEPENDENCY_PLUGIN_SLUG"
fi

log "step=install-plugin from=${PLUGIN_DIR}"
mkdir -p "${PROJECT_DIR}/wp-content/plugins/${PLUGIN_SLUG}"
cp -a "${PLUGIN_DIR}/." "${PROJECT_DIR}/wp-content/plugins/${PLUGIN_SLUG}/"
ddev wp plugin activate "$PLUGIN_SLUG"

if [[ -n "$SEED_SQL_FILE" ]]; then
	if [[ ! -f "$SEED_SQL_FILE" ]]; then
		err "VISUAL_PROOF_SEED_SQL_FILE is set but does not exist: ${SEED_SQL_FILE}"
		exit 1
	fi
	log "step=import-seed-sql"
	ddev wp db import - < "$SEED_SQL_FILE"
fi

log "step=install-theme hello-elementor"
retry 3 ddev wp theme install hello-elementor --activate

log "step=blueprint-parity"
ddev wp option update elementor_onboarded 1
ddev wp elementor experiments activate e_atomic_elements,container,e_opt_in_v4
ddev wp user meta update 1 announcements_user_counter 999
ddev wp user meta update 1 elementor_enable_ai 0
ddev wp user meta update 1 _e_welcome_popover_displayed 1
ddev wp rewrite structure '/%postname%/' --hard
ddev wp rewrite flush --hard

if [[ -n "$SECTION_FILE" && -f "$SECTION_FILE" ]]; then
	SETUP_CMDS=$(node -e '
	const { extractSetupCommands } = require(process.argv[1]);
	const fs = require("fs");
	const section = fs.readFileSync(process.argv[2], "utf8");
	for (const cmd of extractSetupCommands(section)) {
		console.log(cmd);
	}
	' "${SCRIPT_DIR}/../visual-proof/parse-section.cjs" "$SECTION_FILE")

	if [[ -n "$SETUP_CMDS" ]]; then
		log "step=setup-commands running allow-listed WP-CLI setup"
		while IFS= read -r cmd; do
			[[ -z "$cmd" ]] && continue
			log "step=setup-run cmd=${cmd}"
			read -r -a args <<< "$cmd"
			if [[ "${args[0]}" == "wp" ]]; then
				if ! ddev "${args[@]}"; then
					err "step=setup-run failed: ${cmd}"
					exit 1
				fi
			fi
		done <<< "$SETUP_CMDS"
	fi
fi

ddev wp elementor flush-css

log "step=ready url=${SITE_URL}"
