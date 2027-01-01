---
name: frontend-design
description: >
  Designs, builds, and refines production-grade web interfaces — both repeat-use
  product UI (web apps, tools, editors, dashboards, data tables, settings) and
  editorial or marketing pages. Enforces scannability, clear hierarchy, native
  and purposeful controls, layout resilience under real data, and pre-ship
  browser DOM and visual verification. Use when creating, redesigning, styling,
  or polishing any web component, page, or application.
license: Complete terms in LICENSE.txt
---

> **Notice of modification (Apache 2.0 §4(b)):** This file was modified on 2026-12-03 and 2027-01-01 from the original Apache-2.0 `frontend-design` skill to add product/tool UI craft, interactive reference auditing, upfront art direction briefs, copy-density benchmarking, control selection, and pre-ship DOM/visual verification. See `LICENSE.txt` and `.agents/licenses/frontend-design-NOTICE.md`.

# Frontend Design

Build interfaces that hold up after a thousand real uses, not only in a first screenshot. Choose the right surface mode first, design from the user's task instead of generic defaults, and verify the rendered DOM and visuals in a real browser before reporting done.

## 1. Choose the Surface Mode First

Most frontend failures come from applying marketing-poster instincts to repeat-use tools (or vice versa). Declare which mode governs the screen before writing CSS or markup:

| Mode | Use for | Guiding priorities |
| --- | --- | --- |
| **Product / Tool UI** (default for apps) | Web apps, calculators, editors, dashboards, admin panels, data tables, settings, forms | Restraint, instant scannability (3-second comprehension), high signal-to-noise, keyboard speed, resilient density, zero decorative clutter |
| **Marketing / Editorial** | Landing pages, launch sites, campaigns, posters, storytelling pages | Expressive typography, distinctive art direction, focal visual storytelling, deliberate negative space, high-impact entrance motion |

Never apply poster gimmicks (diagonal grids, noise overlays, glowing orbs, floating decorative backgrounds, theatrical multi-second reveals) to a Product / Tool UI. Never ship a bland wall of identical white boxes on either mode.

## 2. Intent & Reference Audit Before Coding

Before editing markup or CSS, pin down five specifics:

1. **Human and verb:** Who opens this screen, and what one job must they finish in the fewest clicks? That job owns the primary focal area.
2. **Surface and density:** Pick an explicit spacing base (`4px` or `8px`) and density (`compact workbench` vs `airy review`), and hold it consistently.
3. **Interactive reference click-through (mandatory when a reference or competitor is given):** Open it in Playwright MCP and **click through every interactive surface** — topbar menus, table overflow (`≡` / `⋯`) menus, per-row action (`⋮`) menus, settings popovers/modals, mobile drawer/tabs, and a live active result state. Never rely on a static landing screenshot alone. Record what makes the reference fast to operate repeatedly, not just how it looks at rest.
4. **Reuse what exists:** Inspect the repository's existing tokens, component primitives, and CSS conventions first. Prefer native HTML (`<button>`, `<a>`, `<dialog>`) and installed headless primitives over hand-rolled `<div>` controls.
5. **Art direction brief (mandatory for new apps or multi-screen UI):** Reuse an existing Figma, design tokens, or style guide if the repository already has one; otherwise write a short repo brief (`DESIGN.md` or `docs/design-system.md`) before building screens — defining color palette tokens, typography scale, spacing base, radius/elevation rules, 2–3 named reference apps, visual mood/tone, and concrete do/don't rules so every screen and subagent ships one consistent visual language.

## 3. Product UI Craft & Scannability

For Product / Tool UI, every pixel must earn its place:

- **One focal area per screen:** The primary workspace (canvas, editor, table, or chart) dominates. Secondary panels (summary, history, inspector, detail lists) live in collapsible side drawers or dedicated tabs — never stacked beneath the main view leaving a huge empty half-page beside them.
- **Cut explanatory prose & check word-to-element ratio:** Remove taglines, helper paragraphs, and labels that merely narrate what a control already communicates. Replace prose with icons, compact badges, status dots, and clear layout structure. Compare the Playwright audit's advisory `copyDensity` readout (`wordsPerElement`) against well-loved reference apps in the same category and trim copy wherever prose outweighs controls. Keep field labels, accessible names, error/empty states, and required money or legal disclosures.
- **Self-explanatory top-level triggers:** Group controls into clear, labeled menus with meaningful icons — and show the active value on the trigger when it matters (e.g., `[Ruler] mm ▾` rather than an opaque gear icon hiding units, solver settings, and project actions together). Never ship awkward nested `"Options"` → `"More options"` drawers buried at the bottom of a sidebar.
- **Control selection ladder:**
  - **2–4 mutually exclusive choices** → segmented control or toggle chips, not a native `<select>` inside a popover (OS `<select>` menus break visual cohesion and cover neighboring controls).
  - **Spatial / multi-edge properties** (e.g., 4-side borders, margins, trim, banding) → compact visual mini-diagram control + popover, not 4 separate table columns of checkboxes.
  - **Frequent 2–3 state cell toggles** (e.g., orientation, priority, status) → 1-click cycle button, not a wide dropdown inside a narrow grid cell.
  - **Wide tables inside a narrow pane** → enforce strict column `min-width` so numbers and values never crush into 1-character slivers; pair with a resizable pane handle, auto-sizing, or an explicit horizontal scroll region.
- **No dead or silently inert controls:** Every visible enabled control must produce an immediate visible effect. If a stepper (`<` / `>`) depends on an overlay or mode checkbox, clicking the stepper auto-enables that overlay or keeps the stepper visibly disabled with clear state.
- **Stable dynamic readouts:** Avoid free-floating text strings that jump horizontally as numbers update. Put live stats inside structured pills, cards, or aligned inspector rows with `font-variant-numeric: tabular-nums`.

For full control matrices, anti-patterns, and worst-case data stress fixtures, read [references/product-ui-patterns.md](./references/product-ui-patterns.md).

## 4. Visual Foundations, States & Motion

- **Hierarchy through weight, contrast, and space — not size mush:** Use a deliberate type ratio (`~1.2` for compact tools, `~1.25` for standard product UI) and 3–4 text levels (primary, secondary, tertiary, muted). Tighten letter spacing slightly on large headings; use `tabular-nums` on every counter, price, dimension, or table column.
- **Color discipline (~60/30/10):** Dominant neutral canvas, subtle tonal elevation for working surfaces, and one purposeful primary accent plus semantic colors (success, warning, destructive). Color communicates status, selection, or focus — never unmotivated decoration. Keep surfaces in one neutral temperature; shift lightness or subtle shadows for elevation.
- **Contrast floor (non-negotiable):** Every visible text element and every interactive button state (`default`, `hover`, `active`, `selected`, `toggled`, `focus`) must meet **≥ 4.5:1** contrast for normal text (**≥ 3:1** for large text ≥ 18pt / 14pt bold). Never rely on CSS inheritance that can pair white text with a white/light surface on an active or toggled pill.
- **Borders and radii:** Use low-opacity neutral borders (`rgba`) that structure without shouting; keep concentric radii on nested containers (`outerRadius = innerRadius + padding`).
- **Complete states:** Every interactive element defines default, hover, active (`scale(0.97)` where tactile feedback fits), visible keyboard focus ring, and disabled states. Every data view defines loading, empty, error, and populated states.
- **Hit areas:** At least `44×44px` on touch/mobile (`48×48px` for primary touch controls) with `≥ 8px` gap between adjacent targets; compact desktop-only pointer-fine controls stay `≥ 32px` tall with generous padding and zero overlapping hitboxes.
- **Purposeful motion:** Animate `transform` and `opacity` only (`< 300ms`, strong ease-out such as `cubic-bezier(0.23, 1, 0.32, 1)`, never `transition: all`, never `scale(0)`). Actions repeated 100+ times/day (keyboard shortcuts, grid cell edits, command palettes) get **no animation**. Always honor `prefers-reduced-motion`.

## 5. Marketing & Editorial Surfaces

When the mode is **Marketing / Editorial**, commit to a clear, domain-grounded point of view instead of generic templates:

- Pair a characterful display typeface with a readable body face (avoid generic defaults when setting a brand direction).
- Compose with clear visual rhythm: strong focal hero, deliberate section pacing, purposeful imagery or diagrams, and restrained accents rather than cliché purple-gradient-on-white SaaS templates.
- Concentrate motion on high-impact moments (crisp entrance stagger, scroll reveals honoring reduced motion) rather than noisy hover gimmicks everywhere.
- All contrast, zero-overflow, responsive, and browser-verification rules in Sections 4 and 6 still bind without exception.

## 6. Pre-Ship Visual & DOM Verification (Mandatory)

A default-state screenshot alone misses the bugs users hit in minute two. Before reporting any UI change done, render it via **Playwright MCP** and verify:

1. **Both viewports:** Desktop (`1440×900` and `1366×768`) and mobile (`390×844`), plus `200%` text zoom on key flows.
2. **Stressed states — not only defaults:**
   - Toggle **all optional columns, feature chips, and filters ON at once**.
   - Open **every dropdown, popover, modal, and side drawer**.
   - Test **worst-case realistic data** (long names/labels, 4–5 digit numbers, 0 items, 1 item, many rows) and verify every interactive state (active, selected, error).
3. **Run the automated DOM + contrast audit** in [references/visual-verification.md](./references/visual-verification.md) via Playwright MCP `browser_evaluate` (checks horizontal overflow, clipped text, crushed narrow columns / mid-word breaks, select padding, computed text-to-background contrast ≥ 4.5:1, and reports the advisory `copyDensity` visible-word-to-element ratio), then capture and inspect screenshots with `browser_take_screenshot`.
4. **Fix every failure before showing the user** — zero console errors, zero white-on-white or low-contrast controls, zero crushed/clipped labels, zero dead controls.

## Resources

- [references/product-ui-patterns.md](./references/product-ui-patterns.md) — Control-selection matrix, workspace layout patterns, AI-slop anti-patterns, and worst-case data stress catalog.
- [references/visual-verification.md](./references/visual-verification.md) — Stack-agnostic Playwright MCP `browser_evaluate` DOM layout and contrast audit recipe and pre-ship verification protocol.
