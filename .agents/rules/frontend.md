---
applyTo: '**/*.tsx,**/*.jsx,**/*.vue,**/*.svelte,**/*.css,**/*.scss,**/*.html'
trigger: glob
globs: '**/*.tsx, **/*.jsx, **/*.vue, **/*.svelte, **/*.css, **/*.scss, **/*.html'
paths:
  - '**/*.tsx'
  - '**/*.jsx'
  - '**/*.vue'
  - '**/*.svelte'
  - '**/*.css'
  - '**/*.scss'
  - '**/*.html'
---

# Frontend and Browser Rules

## Business Invariants
- Design like Steve Jobs: scannable, visually harmonious, frictionless. Typography, spacing, hierarchy, and micro-interactions are load-bearing, not decorative.
- Prioritize visual affordances and layout structure over explanatory text. Cut taglines, helper prose, and secondary labels that repeat what a visual element already communicates; if a screen needs prose to make sense, fix the layout. Field labels, accessible names, error and empty-state messages, and required money or legal disclosures stay.
- Do not make a page bland: pages, cards, tables, and views must not read as plain white boxes only. Use icons and purposeful complementing color to carry hierarchy, status, or focus; color never decorates alone.
- Every rendered text element and interactive button state (default, hover, active, selected, toggled) must meet a contrast ratio of at least 4.5:1 for normal text (3:1 for large text). Never ship light text on a light fill or dark text on a dark fill.
- No dead or silently inert controls: if a control is visible and enabled, clicking it must produce a visible effect (or auto-enable the mode/overlay it depends on) rather than appearing broken.
- Render and inspect the output itself at desktop and mobile widths before presenting it — in both its default state and stressed states (all optional columns/toggles enabled, menus/popovers/drawers opened). Fix collisions, clipping, crushed columns, and readability first.
- When the user supplies a reference or competitor, click through every interactive surface (menus, popovers, row actions, settings, and live result states) rather than relying on a static landing screenshot, and match its usability bar before showing yours.
- Nothing internal reaches a user surface: no raw ids, fixture or test-vendor values, seed or loader names, or codenames. The one visible placeholder is the user's copy (root `AGENTS.md`, Copy in the user's voice).
- Playwright MCP is the only browser surface. Route every browser task through it — a local dev server, a static file, or a public page — along with layout inspection, screenshots, responsive checks, interaction tests, and any page `WebFetch` cannot parse.

## Abnormal Cases and Rationale
- A page that renders through JavaScript returns markup with no content to `WebFetch`. The call succeeds and the content is absent, so the failure is silent. Playwright renders the page first, which is why it is the only surface and not the preferred one.

## Out of Scope
- Do not restate a framework's own conventions here. A stack rule under `.agents/rules/` owns those.
