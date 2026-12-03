# Product UI Patterns & Worst-Case Stress Catalog

## Contents

- Control-Selection Matrix
- Workspace Layout & Information Architecture
- Anti-Patterns That Signal Unfinished or AI-Generated UI
- Worst-Case Data Stress Catalog
- Truncate, Wrap, or Clamp

---

## Control-Selection Matrix

Pick the control that matches cardinality, frequency, and spatial meaning — do
not default to raw checkboxes or native `<select>` elements everywhere.

| Need | Prefer | Avoid | Why |
| --- | --- | --- | --- |
| 2–4 mutually exclusive options (mode, priority, sort, cut direction) | Segmented control or compact toggle pills | Native `<select>` inside a popover | Native OS select menus clash visually, hide options until clicked, and cover nearby inputs |
| 5–12 discrete options (units, templates, presets) | Custom popover menu or compact tile grid with active value shown on trigger | Unlabeled gear icon or raw OS `<select>` | Shows the current choice at a glance (`mm ▾`) without clicking to discover what is inside |
| Spatial / multi-edge selection (4 sides: top/bottom/left/right) | Single compact visual mini-rectangle cell opening a 4-edge diagram popover | 4 separate table columns of checkboxes | Saves horizontal space in dense grids and matches the user's mental model |
| High-frequency 2–3 state cell toggle (orientation, direction, lock) | 1-click cycle button with clear icon (`—` → `↔` → `↕`) | Inline `<select>` dropdown in every table row | Eliminates 2-click friction and prevents dropdown arrows from crushing narrow columns |
| Optional grid columns / secondary modes | Compact feature toggle chips + auto-expanding or resizable table pane | Dumping all fields into a cramped fixed-width sidebar | Keeps the default screen clean while ensuring enabling all features stays usable |
| Secondary details (summary, metrics, step list, history, offcuts) | Collapsible right inspector drawer with tabs beside the main canvas | Stacking small cards under the main canvas beside huge empty whitespace | Preserves full viewport height for the primary work surface and groups related readouts |
| Per-row secondary actions (duplicate, swap, delete) | Clean hover/focus action group or compact `⋮` row menu with ≥ 32px targets | Tiny crammed 16px icons squeezed next to input edges | Prevents mis-clicks while keeping rows scannable |
| Coupled controls (e.g., step arrows `< 1/13 >` that highlight a layer) | Clicking `<` or `>` auto-enables the layer (or clearly disables the stepper with a reason) | Enabled buttons that visually do nothing until another checkbox is ticked | Eliminates "broken button" perception |

---

## Workspace Layout & Information Architecture

- **Proportions declare hierarchy:** Give the primary work surface (canvas,
  document, diagram, main table) the clear majority of the viewport. A narrow
  control rail (`280–360px`) serves the canvas; when optional columns require
  more width, allow dragging the splitter or auto-expanding smoothly up to a
  sensible max with horizontal scroll inside the table region.
- **One scroll container per region:** Keep outer fixed-height workspace shells
  free of double scrollbars; let each panel (sidebar table, inspector, wide
  table region) scroll independently inside its own bounds.
- **No "Options → More options" nesting:** Put the 1–2 controls adjusted on
  every run inline where the user works, and move specialist settings into a
  labeled topbar popover (e.g., `Units`, `Solver`, `Export`) rather than a
  scrolling accordion jammed at the bottom of the sidebar.
- **Contained dynamic readouts:** Place live status (`Ready`, `Out of date`),
  sheet counts, percentages, and totals inside structured pills, header strips,
  or aligned inspector rows using `font-variant-numeric: tabular-nums`. Never
  let uncontained text float over open canvas whitespace or shift sibling
  buttons when digits change width.
- **Cards group — they do not atomize:** A card should group cohesive data with
  visible internal hierarchy (label, primary value, supporting delta). Do not
  turn every single scalar value into its own detached presentation box.

---

## Anti-Patterns That Signal Unfinished or AI-Generated UI

- **White-on-white / low-contrast toggled buttons:** Active/selected pill styles
  that override `color: #fff` while a competing rule sets `background: #fff` or
  transparent. Always define background and foreground color together on every
  state token.
- **Crushed columns when features stack:** Tables that look clean with 3 default
  columns but shrink `2440` to `24` and `Plywood` to `P` when optional columns
  are toggled on. Always set explicit `min-width` per column + overflow/resize
  strategy.
- **Decorative AI tropes on product screens:** Gradient-mesh/neural backgrounds,
  glow orbs, perspective grids, artificial loading splashes, and unmotivated
  multi-color accent rainbows.
- **Helper-text bloat:** Explanatory sentences under every heading, card, and
  input explaining what the label already says. Cut the sentence and sharpen the
  label/layout.
- **Opaque mystery menus:** Single `⚙` or `⋯` buttons hiding unrelated domains
  (units, file actions, presets, solver knobs) with no clue what sits inside
  until clicked.
- **Structural CSS hacks:** Negative margins fighting parent padding, hardcoded
  magic `calc()` offsets, or `overflow: hidden` used to sweep layout overflow
  under the rug.

---

## Worst-Case Data Stress Catalog

Demo data is chosen unconsciously to make layouts look good. Before finishing
any component or screen, exercise realistic worst cases through the real data
boundary (without faking CSS):

| Dimension | Realistic worst case to test | Common break & root fix |
| --- | --- | --- |
| **Long names / labels** | 35–60 char label or person name (`Aleksandra Wiśniewska-Kowalczyk`) | Overflows box or pushes action icons off-row → `min-width: 0` on flex/grid text column (`minmax(0, 1fr)`), `flex-shrink: 0` on trailing actions |
| **Unbreakable strings** | Long email, URL, or SKU with no spaces | Blows out container width → `overflow-wrap: anywhere` (never `word-break: break-all` on headings) |
| **Large numbers / dimensions** | `24400`, `1,284,950.75`, `23 15/16"` | Numbers wrap mid-value or jitter on update → `white-space: nowrap`, `tabular-nums`, adequate column `min-width` |
| **Empty & boundary counts** | `0` items, `1` item (`1 item` not `1 items`), `100+` rows | Blank screen, wrong plural, or unpaginated 500-row wall → explicit empty state, plural handling, pagination or virtualization |
| **Missing optional fields** | Empty label, null price, missing avatar | Orphaned punctuation (`— · `) or broken image → omit separator when field is absent; fallback icon/initials |
| **All optional toggles ON** | Every optional column, badge, and filter active at once | Cells collapse to 1–2 characters → strict per-column `min-width` + resizable pane or scoped horizontal scroll |
| **200% text scale / zoom** | Root font doubled at `390px` mobile and `1366px` laptop | Clipped button labels, overlapping sticky bars → flexible heights (`min-height`, never fixed `height` on text boxes), wrapping flex rows |

---

## Truncate, Wrap, or Clamp

Decide per field — never globally:

- **Wrap** text the user must read in full to act (primary titles, error
  messages, editable values). If a heading wraps past 3–4 lines, the column is
  too narrow.
- **Truncate at the end** (`text-overflow: ellipsis`) only on secondary metadata
  where the prefix carries the meaning, and always pair with full-text access
  (`title`, tooltip, or detail view).
- **Truncate in the middle** when values differ at the end (filenames, paths,
  emails sharing a domain, hashes).
- **Clamp** (`line-clamp: 2`) on multi-line card previews so row rhythm holds.
- **Never truncate** editable inputs, measurements, prices, dates, or numbers
  users compare.
