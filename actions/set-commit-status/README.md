# Set commit status

Sets a commit status on a SHA. Useful when a check runs in one repository and
reports its result on a commit in another one.

The token needs commit statuses write access to the target repository. Inputs
are validated (full SHA, known state) before the API call, and the description
is cut to the 140 characters GitHub accepts.

## Usage

```yaml
- name: Mark pending
  uses: elementor/elementor-editor-github-actions/actions/set-commit-status@main
  with:
    github-token: ${{ steps.app.outputs.token }}
    repository: elementor/elementor
    sha: ${{ steps.payload.outputs.sha }}
    context: ci/code-checks
    state: pending
    description: Running
```

## Inputs

| Input          | Required | Default              | Notes                                      |
| -------------- | -------- | -------------------- | ------------------------------------------ |
| `github-token` | yes      |                      | Commit statuses write access               |
| `sha`          | yes      |                      | Full 40 character SHA                      |
| `state`        | yes      |                      | `pending`, `success`, `failure` or `error` |
| `context`      | yes      |                      | For example `ci/code-checks`               |
| `description`  | no       |                      | Cut to 140 characters                      |
| `target-url`   | no       | current workflow run | URL the status links to                    |
| `repository`   | no       | `github.repository`  | `owner/name` that owns the commit          |
