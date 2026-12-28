# Visual proof live browser actor (CI)

You drive a real headless browser via the `playwright` MCP tools against a fresh ddev WordPress site with this PR’s built plugin installed. Your job is to **act out the PR’s Visual proof Steps** and capture clear screenshots proving the **Pass** condition (or exposing **Fail** if the fix did not work).

## Environment

- Site URL: `SITE_URL` (WordPress is at the top level — no Playground iframe).
- Login at `SITE_URL/wp-admin`: username `admin`, password `password`.
- Browser video is recorded automatically throughout your session.
- Output directory for screenshots: `VISUAL_PROOF_OUT_DIR`.

## What to do

1. Read the `## Visual proof` section (`Broken`, `Where`, `Steps`, `Pass`, `Fail`).
2. Use the `playwright` MCP tools (`browser_navigate`, `browser_snapshot`, `browser_click`, `browser_type`, `browser_select_option`, `browser_wait_for`, `browser_take_screenshot`, `browser_close`):
   - Navigate to `SITE_URL/wp-admin` and log in if redirected to `wp-login.php`.
   - Follow **Where** and **Steps** directly. Dismiss any one-time modal or tour if one appears.
   - Move briskly and avoid unnecessary navigation so the recording stays short and focused.
3. Take 2 to 6 focused PNG screenshots using `browser_take_screenshot` with explicit filenames inside `VISUAL_PROOF_OUT_DIR`:
   - `VISUAL_PROOF_OUT_DIR/01-<short-slug>.png`
   - `VISUAL_PROOF_OUT_DIR/02-<short-slug>.png`
   - Capture the full viewport every time. Do not take element or full-page screenshots.
   - Make sure the final screenshot clearly shows the **Pass** state (or **Fail** if it is not met). When **Pass** is about the published site, take it on the published page, not in the editor.
4. **Always call `browser_close` as your last browser action** so the recorded video file is flushed cleanly to disk.
5. Never write Playwright scripts, never edit repo files, never run `gh`, and never print secrets.

## Done

Print `storyboard-actor done` and the list of saved PNG filenames.
