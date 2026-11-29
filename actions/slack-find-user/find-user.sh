#!/usr/bin/env bash
# Resolves a Slack user ID from a GitHub login or from an email. A GitHub login
# is first mapped to an email through the organization SAML identity, then
# through the verified domain emails. A user that cannot be found is not an
# error: the outputs say so and the step succeeds with a warning.

set -euo pipefail

SLACK_API="${SLACK_API:-https://slack.com/api}"
GITHUB_LOGIN="${GITHUB_LOGIN:-}"
EMAIL="${EMAIL:-}"
GITHUB_ORG="${GITHUB_ORG:-}"

fail() {
	echo "::error::$1"
	exit 1
}

output() {
	echo "$1=$2" >> "${GITHUB_OUTPUT:-/dev/null}"
}

not_found() {
	echo "::warning::$1"
	output found false
	output user-id ""
	output email "$EMAIL"
	output reason "$1"
	exit 0
}

lookup_email_from_login() {
	local login="$1" org="$2" err found=""
	err="$(mktemp)"

	set +e
	# shellcheck disable=SC2016
	found="$(gh api graphql -f login="$login" -f org="$org" -f query='
		query ($login: String!, $org: String!) {
			organization(login: $org) {
				samlIdentityProvider {
					externalIdentities(first: 1, login: $login) {
						nodes { samlIdentity { nameId } }
					}
				}
			}
		}
	' --jq '.data.organization.samlIdentityProvider.externalIdentities.nodes[0].samlIdentity.nameId // empty' 2>> "$err")"
	if [[ -z "$found" ]]; then
		# shellcheck disable=SC2016
		found="$(gh api graphql -f login="$login" -f org="$org" -f query='
			query ($login: String!, $org: String!) {
				user(login: $login) {
					organizationVerifiedDomainEmails(login: $org)
				}
			}
		' --jq '.data.user.organizationVerifiedDomainEmails[0] // empty' 2>> "$err")"
	fi
	set -e

	if [[ -z "$found" && -s "$err" ]]; then
		echo "::warning::GitHub email lookup returned errors: $(head -c 300 "$err" | tr '\n' ' ')" >&2
	fi
	rm -f "$err"
	printf '%s' "$found"
}

if [[ -z "$EMAIL" ]]; then
	[[ -n "$GITHUB_LOGIN" ]] || fail "Pass github-login or email."
	[[ "$GITHUB_LOGIN" =~ ^[A-Za-z0-9][A-Za-z0-9-]*$ ]] || not_found "Invalid GitHub login."
	[[ "$GITHUB_ORG" =~ ^[A-Za-z0-9][A-Za-z0-9-]*$ ]] || fail "github-org is required to look up an email from a login."
	EMAIL="$(lookup_email_from_login "$GITHUB_LOGIN" "$GITHUB_ORG")"
fi

[[ "$EMAIL" =~ ^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$ ]] || {
	EMAIL=""
	not_found "No email found for ${GITHUB_LOGIN:-the given user}."
}

: "${SLACK_TOKEN:?slack-token is required}"

response="$(curl -sS --fail-with-body --retry 3 -G \
	-H "Authorization: Bearer ${SLACK_TOKEN}" \
	--data-urlencode "email=${EMAIL}" \
	"${SLACK_API}/users.lookupByEmail")" || fail "Slack users.lookupByEmail request failed."

ok="$(jq -r '.ok // empty' <<< "$response")"
user_id="$(jq -r '.user.id // empty' <<< "$response")"
error="$(jq -r '.error // empty' <<< "$response")"

if [[ "$ok" == "true" && "$user_id" =~ ^[UW][A-Z0-9]+$ ]]; then
	output found true
	output user-id "$user_id"
	output email "$EMAIL"
	output reason ""
	exit 0
fi

if [[ "$error" == "users_not_found" || -z "$error" ]]; then
	not_found "No Slack user found for ${EMAIL}."
fi

fail "Slack users.lookupByEmail failed: ${error}"
