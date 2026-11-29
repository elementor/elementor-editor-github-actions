# Slack send message

Posts a message to a Slack channel, or to a DM when `channel` is a user ID.
Untrusted text (for example content derived from a PR diff) can be escaped,
truncated and wrapped in a code block so it cannot trigger mentions or links.

## Usage

```yaml
- name: Send findings
  uses: elementor/elementor-editor-github-actions/actions/slack-send-message@main
  with:
    slack-token: ${{ secrets.SLACK_BOT_TOKEN }}
    channel: ${{ steps.map_user.outputs.slack_user }}
    title: 'Checks found items on ${{ github.event.pull_request.html_url }}'
    text-file: findings.txt
    code-block: 'true'
```

To DM someone, map their GitHub login to Slack first. The organization already has
the `map-github-to-slack` action in `elementor-tests-configuration` for that, and it
returns the `@username` this action accepts as `channel`.

## Inputs

| Input         | Required | Default | Notes                                                              |
| ------------- | -------- | ------- | ------------------------------------------------------------------ |
| `slack-token` | yes      |         | Bot token with `chat:write`, plus `im:write` for DMs               |
| `channel`     | yes      |         | Channel ID (`C…`, `G…`, `D…`), user ID (`U…`, `W…`) or `@username` |
| `text`        | no       |         | Message body                                                       |
| `text-file`   | no       |         | File with the body, takes precedence over `text`                   |
| `title`       | no       |         | Trusted first line, posted as is                                   |
| `code-block`  | no       | `false` | Wrap the body in a code block                                      |
| `escape`      | no       | `true`  | Escape `&`, `<`, `>` in the body                                   |
| `max-length`  | no       | `3500`  | Body is cut to this length and ends with an ellipsis               |
| `dry-run`     | no       | `false` | Print the payload and do not post                                  |

One of `text` or `text-file` is required.

## Outputs

`ts` and `channel` of the posted message.

Requests use `--fail-with-body --retry 3`. A Slack `ok: false` response fails
the step with the Slack error name.
