---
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
- Design like Steve Jobs: scannable, visually harmonious, frictionless. Typography, spacing, hierarchy, and micro-interactions carry usability and structure.
- Art direction before multi-screen UI: before building a new app or multi-screen surface, establish or reuse one visual direction source (`DESIGN.md`, `docs/design-system.md`, or existing design tokens/Figma) defining palette, typography scale, spacing base, elevation, and component states so screens stay cohesive across sessions.
- Prioritize visual affordances and layout structure over explanatory text. Cut taglines, helper prose, and secondary labels that repeat what a visual element already communicates, keeping the visible word-to-interactive-element ratio lean against well-loved reference apps in the same category; if a screen needs prose to make sense, fix the layout. Field labels, accessible names, error and empty-state messages, and required money or legal disclosures stay.
- Do not make a page bland: pages, cards, tables, and views must not read as plain white boxes only. Use icons and purposeful complementing color to carry hierarchy, status, or focus; color never decorates alone.
- Every rendered text element and interactive button state (default, hover, active, selected, toggled) must meet a contrast ratio of at least 4.5:1 for normal text (3:1 for large text). Never ship light text on a light fill or dark text on a dark fill.
- No dead or silently inert controls: if a control is visible and enabled, clicking it must produce a visible effect (or auto-enable the mode/overlay it depends on) rather than appearing broken.
- Render and inspect the output itself at desktop and mobile widths before presenting it, in both default and stressed states (all optional columns/toggles enabled, menus/popovers/drawers opened). Fix collisions, clipping, crushed columns, and readability first.
- When the user supplies a reference or competitor, click through every interactive surface (menus, popovers, row actions, settings, and live result states) rather than relying on a static landing screenshot, and match its usability bar before showing yours.
- Nothing internal reaches a user surface: no raw ids, fixture or test-vendor values, seed or loader names, or codenames. The one visible placeholder is the user's copy (`.agents/rules/conduct.md`, Copy in the user's voice).
- Playwright is the browser surface: route browser checks (local dev server, static file, or public page) along with layout inspection, responsive checks, interaction tests, and any page `WebFetch` cannot parse through Playwright MCP for short checks and the UI gate's `browser_take_screenshot`, or a Playwright Node script for multi-step flows (`.agents/knowledge/research/2026-10-15-playwright-mcp-vs-scripts.md`).

## Abnormal Cases and Rationale
- A page that renders through JavaScript returns markup with no content to `WebFetch`. The call succeeds and the content is absent, so the failure is silent. Playwright renders the page first, which is why every browser check runs through it rather than `WebFetch`.

## Out of Scope
- Do not restate a framework's own conventions here. A stack rule under `.agents/rules/` owns those.
