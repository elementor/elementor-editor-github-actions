# Visual proof shots

After the PR plugin `build` succeeds, boots a fresh `ddev` WordPress site with
the built plugin installed, runs any allow-listed `**Setup:**` WP-CLI commands,
and drives a live headless browser via `@playwright/mcp` to follow **Steps**
from the PR’s `## Visual proof` section.

Frozen frames during agent thinking are trimmed with `ffmpeg` (`mpdecimate`),
producing a short inline GIF and MP4 recording. A verifier agent then checks
the captured screenshots against **Pass** / **Fail** and posts a verdict along
with the GIF and screenshots on the PR.

Needs job permissions `contents: write` and `pull-requests: write` so images
can land on `ci/visual-proof-assets` in the **calling** repo.

## Usage

```yaml
visual-proof-shots:
  name: Visual proof shots
  needs: [build, detect-changes]
  if: |
    always() &&
    needs.detect-changes.outputs.skip_checks != 'true' &&
    needs.build.result == 'success' &&
    github.event.pull_request.draft == false &&
    github.event.action != 'labeled' &&
    github.event.pull_request.head.repo.full_name == github.repository
  runs-on: ubuntu-24.04
  timeout-minutes: 25
  permissions:
    contents: write
    pull-requests: write
  steps:
    - uses: actions/checkout@v6

    - uses: actions/download-artifact@v8
      with:
        name: ${{ needs.build.outputs.artifact_name }}
        path: plugin-build

    - uses: elementor/elementor-editor-github-actions/actions/visual-proof-shots@main
      with:
        pr-number: ${{ github.event.pull_request.number }}
        head-sha: ${{ github.event.pull_request.head.sha }}
        product-name: 'Elementor'
        plugin-dir: 'plugin-build'
        cursor-api-key: ${{ secrets.CURSOR_APIKEY }}
        model: ${{ vars.PR_REVIEW_MODEL }}
```

## Elementor Pro (Core dependency)

Pro needs Elementor Core installed before the Pro build. Resolve a Core nightly
zip (or any unpacked Core build), then pass it as the dependency plugin:

```yaml
- uses: elementor/elementor-editor-github-actions/actions/resolve-core-nightly@main
  id: core-release
  with:
    core-branch: ${{ github.base_ref }}
    token: ${{ github.token }}
    zip-path: core-nightly.zip

- name: Unpack Core nightly
  run: |
    unzip -q core-nightly.zip -d core-unpacked
    test -f core-unpacked/elementor/elementor.php

- uses: actions/download-artifact@v8
  with:
    name: ${{ needs.build.outputs.artifact_name }}
    path: plugin-build

- name: Generate Pro E2E license SQL
  env:
    E2E_PRO_LICENSE: ${{ secrets.E2E_PRO_LICENSE }}
  run: node ./.github/scripts/playwright-license-setup.js

- uses: elementor/elementor-editor-github-actions/actions/visual-proof-shots@main
  with:
    pr-number: ${{ github.event.pull_request.number }}
    head-sha: ${{ github.event.pull_request.head.sha }}
    product-name: 'Elementor Pro'
    plugin-dir: 'plugin-build'
    plugin-slug: 'elementor-pro'
    dependency-plugin-dir: 'core-unpacked/elementor'
    dependency-plugin-slug: 'elementor'
    seed-sql-file: 'query.sql'
    cursor-api-key: ${{ secrets.CURSOR_APIKEY }}
    model: ${{ vars.PR_REVIEW_MODEL }}
```
