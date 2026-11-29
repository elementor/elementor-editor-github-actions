# Slack find user

Resolves a Slack user ID from a GitHub login or an email. Pair it with
[slack-send-message](../slack-send-message/README.md) to DM someone.

A GitHub login is mapped to an email through the organization SAML identity,
then through the verified domain emails. Both queries need org-level access, so
pass a `github-token` that has it (for example a classic PAT with `read:org`
that is authorized for SAML SSO). The default workflow token usually cannot
read them, and the step then reports the user as not found with a warning.

A user that cannot be found does not fail the step. Check `found`.

## Usage

```yaml
- name: Find the PR author in Slack
  id: user
  uses: elementor/elementor-editor-github-actions/actions/slack-find-user@main
  with:
    slack-token: ${{ secrets.SLACK_BOT_TOKEN }}
    github-token: ${{ secrets.ORG_LOOKUP_TOKEN }}
    github-login: ${{ github.event.pull_request.user.login }}
```

## Inputs

| Input          | Required | Default                   | Notes                             |
| -------------- | -------- | ------------------------- | --------------------------------- |
| `slack-token`  | yes      |                           | Bot token with `users:read.email` |
| `github-login` | no       |                           | Ignored when `email` is passed    |
| `email`        | no       |                           | Skips the GitHub lookup           |
| `github-org`   | no       | `github.repository_owner` | Organization for the email lookup |
| `github-token` | no       | `github.token`            | Token for the email lookup        |

One of `github-login` or `email` is required.

## Outputs

| Output    | Notes                                        |
| --------- | -------------------------------------------- |
| `found`   | `true` or `false`                            |
| `user-id` | Slack user ID, empty when not found          |
| `email`   | Email used for the Slack lookup              |
| `reason`  | Why the user was not found, empty when found |

Slack API errors other than `users_not_found` fail the step.
