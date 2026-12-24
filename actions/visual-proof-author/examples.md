# Visual proof — examples

## Editor bug

```markdown
## Visual proof

**Broken:** Z-index stayed disabled on Tablet when Position was inherited from Desktop.
**Where:** Edit with Elementor → select a container → Style → Position → device switcher
**Steps:** on Desktop set Position to Absolute → switch to Tablet → open Style → Position → set Z-index to 5
**Pass:** Z-index is enabled on Tablet and value 5 is accepted
**Fail:** Z-index remains disabled on Tablet
```

## Editor bug with Setup

```markdown
## Visual proof

**Broken:** Atomic menu element handles overlapped the top border of the menu item.
**Where:** Edit with Elementor → add Atomic Menu → hover menu item
**Setup:**
- `wp elementor experiments activate atomic_menu`
**Steps:** open a new page with Edit with Elementor → add Atomic Menu → select a menu item on the canvas
**Pass:** Element handles render cleanly above or below the menu item without overlapping
**Fail:** Element handles overlap the menu item border
```

## Published site bug

```markdown
## Visual proof

**Broken:** A popup built only from V4 elements never opened on a page without Elementor content.
**Where:** Templates → Popups → Add New Popup, then the published page "Plain"
**Setup:**
- `wp post create --post_type=page --post_status=publish --post_title=Plain`
**Steps:** add a new popup → add a V4 Flexbox with a V4 Heading inside → Publish → Add Condition → keep Entire Site → Next → turn on On Page Load → Save & Close → Pages → hover "Plain" → View
**Pass:** The popup with the heading is open over the "Plain" page
**Fail:** The "Plain" page loads and no popup appears
```

## Skip — not a bug

```markdown
## Visual proof

#skip_proof
Task adds a new Style control; visual proof is for bugs only.
```

## Skip — bug with no visible UI

```markdown
## Visual proof

#skip_proof
Fixes a PHP notice in the debug log; nothing changes on screen.
```

## Skip — cannot run in ddev

```markdown
## Visual proof

#skip_proof
Fix requires WooCommerce Subscriptions, which is not installed in the ddev environment.
```
