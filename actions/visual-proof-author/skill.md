# Visual proof

This skill is for the **CI author** action. Local Cursor agents should not add
`## Visual proof` on `gh pr create` or `gh pr edit`. Capturing screenshots is
not this skill.

## What triggers it

The caller’s `visual-proof-author` workflow runs this action when a same-repo
PR is **opened** or marked **ready for review**, and only if `## Visual proof`
is still missing. Capture is a separate `visual-proof-shots` action after
`build`.

## Environment

The proof target is a fresh **ddev WordPress** site (PHP 8.2, WordPress 7.0.2,
Hello Elementor theme) with this PR’s built plugin installed and activated.
For Elementor Pro, Core is installed first as a dependency, then the Pro build.

Login: `admin` / `password`. Landing page is `/wp-admin`.

Default active experiments: `e_atomic_elements`, `container`, `e_opt_in_v4`.
`ELEMENTOR_SHOW_HIDDEN_EXPERIMENTS` is enabled, so additional experiments can
be activated via `**Setup:**` using `wp elementor experiments activate <slug>`.

If the bug cannot be shown on this ddev site (for example, it requires a paid
third-party plugin or external service), use `#skip_proof`.

## When to fill vs skip

**Fill** for every bug fix with a user-visible UI, no matter which area it is in
(Broken + Where / optional Setup / Steps / Pass / Fail):

- Jira type `Bug` or `Editor Bug` (or a clear regression fix)
- The UI can be in the **editor** (panel, canvas, navigator, Style / Content), in
  **wp-admin**, or on the **published site** (popups, forms, widgets, templates)
- Can be shown on this repo’s ddev WordPress site (using `**Setup:**` if an
  extra experiment or seeded page is needed)

**`#skip_proof`** + one sentence:

- Story / Task / feature
- No user-visible UI anywhere (editor, wp-admin or published site)
- Jira context is `Unavailable (restricted issue)`. Write only
  "Not applicable for this change." and do not say why
- Needs an external plugin or service not available in ddev
- Docs or CI

## Rules

1. Write **Steps** a live browser agent can follow: short, visible labels. For a
   published-site change, build what is needed in the editor, then end on the
   published page.
2. Visible in-app labels only. No file paths, no GitHub, no workflow names.
3. Use `**Setup:**` when an extra experiment or seeded page is required so fewer PRs skip.
4. Do not act out the bug. The ddev site has the **fixed** build. Put the old
   behaviour in `**Broken:**`, then show the fixed path.
5. **Pass** must name something visible in a screenshot. For behaviour that only
   shows after an action (scroll, click, page load), include the action in **Steps**.

## PR body

Order: Summary → Test plan → Visual proof → Jira.

### Bug

```markdown
## Visual proof

**Broken:** <one sentence: what used to happen>
**Where:** <editor, wp-admin or published page path using visible labels>
**Setup:** <optional allow-listed WP-CLI commands, one per line>
**Steps:** <happy path on this PR’s build>
**Pass:** <fixed behaviour visible>
**Fail:** <bug still visible>
```

### Skip

```markdown
## Visual proof

#skip_proof
<One sentence why this cannot be shown on the ddev WordPress site.>
```
