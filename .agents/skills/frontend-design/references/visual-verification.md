# Pre-Ship Visual & DOM Verification

## Contents

- Verification Protocol (Playwright MCP)
- Automated DOM Layout & Contrast Audit (`browser_evaluate`)
- What Each Check Catches & How to Fix It
- Multi-Route QA Script Note

---

## Verification Protocol (Playwright MCP)

Use Playwright MCP (`browser_navigate`, `browser_resize`, `browser_click`, `browser_evaluate`, `browser_take_screenshot`, `browser_console_messages`, `browser_close`) so the check stays on the sanctioned browser surface and clears the repository's UI screenshot gate.

Run these four passes before reporting any non-trivial UI done:

1. **Desktop standard + compact laptop:** `1440×900` and `1366×768`. Run the DOM
   + contrast audit below, then take and visually inspect screenshots.
2. **Stressed state (desktop):** Toggle **every optional column, feature chip, and panel ON at once**, populate realistic multi-digit/long-label values, and open each topbar menu, popover, and drawer one by one. Re-run the DOM + contrast audit on the stressed state and screenshot the densest view.
3. **Mobile (`390×844`):** Verify default view, interactive drawers/tabs, and form inputs; run the DOM + contrast audit and inspect screenshots.
4. **Enlarged text (`390×844` with `document.documentElement.style.fontSize = '200%'`):** Verify no text clips or overflows sideways, then reset `fontSize` and check `browser_console_messages` for zero errors.

Always call `browser_close` when finished.

---

## Automated DOM Layout & Contrast Audit (`browser_evaluate`)

Pass this function to Playwright MCP `browser_evaluate`. Change `const fixedShell = false;` to `true` **only** on fixed-viewport app shells where an inner container (like `<main>`) is the sole vertical scroller; leave it `false` on ordinary scrolling pages so normal vertical scroll never false-fails.

```js
() => {
  const fixedShell = false;
  const minContrast = 4.5;
  const largeMinContrast = 3.0;
  const root = document.querySelector('main#main-content') ?? document.querySelector('main') ?? document.body;

  const describe = (el) => {
    const txt = (el.getAttribute('aria-label') || el.textContent || el.value || '').trim().replace(/\s+/g, ' ');
    return `<${el.tagName.toLowerCase()}${el.id ? '#' + el.id : ''}> "${txt.slice(0, 50)}"`;
  };
  const visible = (el) => {
    const r = el.getBoundingClientRect();
    if (r.width <= 1 || r.height <= 1) return false;
    for (let cur = el; cur && cur !== document.documentElement; cur = cur.parentElement) {
      const s = getComputedStyle(cur);
      if (s.visibility === 'hidden' || s.display === 'none' || Number.parseFloat(s.opacity) <= 0.05) return false;
      if (cur !== el && (s.overflowX !== 'visible' || s.overflowY !== 'visible')) {
        const cr = cur.getBoundingClientRect();
        if (cr.width <= 1 || cr.height <= 1) return false;
      }
    }
    return true;
  };
  const inClosedDetails = (el) => {
    const sum = el.closest('summary');
    for (let d = el.closest('details:not([open])'); d; d = d.parentElement?.closest('details:not([open])')) {
      if (sum?.parentElement !== d) return true;
    }
    return false;
  };
  const blockOf = (node) => {
    for (let el = node.parentElement; el && el !== document.documentElement; el = el.parentElement) {
      const { display } = getComputedStyle(el);
      if (display !== 'inline' && display !== 'contents') return el;
    }
    return null;
  };
  const clipperOf = (node) => {
    for (let a = node.parentElement; a && a !== root && a !== document.body; a = a.parentElement) {
      if (getComputedStyle(a).overflowX !== 'visible') return a;
    }
    return null;
  };
  const contentWidth = (el) => {
    const s = getComputedStyle(el);
    return el.clientWidth - Number.parseFloat(s.paddingLeft) - Number.parseFloat(s.paddingRight);
  };
  const collectTextNodes = () => {
    const SKIP = new Set(['SCRIPT', 'STYLE', 'NOSCRIPT', 'OPTION', 'OPTGROUP', 'TEXTAREA', 'TITLE']);
    const out = [];
    const w = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
    for (let n = w.nextNode(); n; n = w.nextNode()) {
      const p = n.parentElement;
      if (!p || p instanceof SVGElement || SKIP.has(p.tagName)) continue;
      if (n.textContent.trim() && visible(p) && !inClosedDetails(p)) out.push(n);
    }
    return out;
  };

  const checkScroll = () => {
    const out = [];
    const doc = document.scrollingElement ?? document.documentElement;
    const docAcross = Math.round(doc.scrollWidth - window.innerWidth);
    if (docAcross > 1) out.push({ check: 'horizontal-overflow', detail: `document scrolls ${docAcross}px sideways` });
    if (fixedShell) {
      const docDown = Math.round(doc.scrollHeight - window.innerHeight);
      if (docDown > 1) out.push({ check: 'fixed-shell-vertical', detail: `fixed shell document scrolls ${docDown}px down` });
    }
    if (root !== document.body) {
      const rootAcross = Math.round(root.scrollWidth - root.clientWidth);
      if (rootAcross > 1) out.push({ check: 'sideways', detail: `${describe(root)} scrolls ${rootAcross}px sideways` });
    }
    return out;
  };

  const checkTextOverflowAndClip = (nodes) => {
    const out = [];
    const seenO = new Set();
    const seenC = new Set();
    const range = document.createRange();
    for (const n of nodes) {
      const b = blockOf(n);
      if (b && !seenO.has(b)) {
        seenO.add(b);
        const s = getComputedStyle(b);
        if (b.scrollWidth > b.clientWidth + 1 && !(s.textOverflow === 'ellipsis' && s.overflowX !== 'visible') && s.overflowX !== 'auto' && s.overflowX !== 'scroll') {
          out.push({ check: 'overflow', detail: `${describe(b)} needs ${b.scrollWidth}px in ${b.clientWidth}px` });
        }
      }
      const clip = clipperOf(n);
      if (!clip || seenC.has(clip) || clip === b) continue;
      const cs = getComputedStyle(clip);
      if (cs.overflowX === 'auto' || cs.overflowX === 'scroll' || cs.textOverflow === 'ellipsis') continue;
      if (getComputedStyle(n.parentElement).textOverflow === 'ellipsis') continue;
      const frame = clip.getBoundingClientRect();
      range.selectNodeContents(n);
      const cut = [...range.getClientRects()].find((box) => box.width > 0 && (box.right > frame.right + 1 || box.left < frame.left - 1));
      if (cut) {
        seenC.add(clip);
        out.push({ check: 'clip', detail: `${describe(clip)} clips "${n.textContent.trim().slice(0, 35)}"` });
      }
    }
    return out;
  };

  const checkWords = (nodes) => {
    const out = [];
    const seen = new Set();
    const range = document.createRange();
    const room = contentWidth(root);
    const linesOf = (boxes) => new Set(boxes.filter((b) => b.width > 0).map((b) => Math.round(b.top))).size;
    for (const n of nodes) {
      const b = blockOf(n);
      if (!b || seen.has(b)) continue;
      const bs = getComputedStyle(b);
      if (bs.overflowWrap === 'anywhere' || bs.wordBreak === 'break-all') continue;
      range.selectNodeContents(n);
      if (linesOf([...range.getClientRects()]) < 2) continue;
      for (const m of n.textContent.matchAll(/[^\s\-–—/]+[-–—/]*/g)) {
        if (m[0].includes('@') || m[0].includes('://')) continue;
        range.setStart(n, m.index);
        range.setEnd(n, m.index + m[0].length);
        const boxes = [...range.getClientRects()].filter((box) => box.width > 0);
        if (linesOf(boxes) < 2) continue;
        const w = boxes.reduce((acc, box) => acc + box.width, 0);
        const col = contentWidth(b);
        if (w <= col + 1 || w > room) continue;
        seen.add(b);
        out.push({ check: 'word', detail: `${describe(b)} is ${Math.round(col)}px wide, narrower than "${m[0]}" (${Math.round(w)}px)` });
        break;
      }
    }
    return out;
  };

  const checkInputsAndSelects = () => {
    const out = [];
    for (const inp of document.querySelectorAll('input:not([type="checkbox"]):not([type="radio"]):not([type="hidden"])')) {
      if (!visible(inp) || inClosedDetails(inp) || !inp.value) continue;
      const numeric = inp.type === 'number' || inp.inputMode === 'numeric' || inp.inputMode === 'decimal';
      if ((numeric || inp.clientWidth < 180) && inp.scrollWidth > inp.clientWidth + 2) {
        out.push({ check: 'input-clip', detail: `${describe(inp)} value "${inp.value}" needs ${inp.scrollWidth}px in ${inp.clientWidth}px` });
      }
    }
    for (const sel of document.querySelectorAll('select')) {
      if (!visible(sel) || inClosedDetails(sel)) continue;
      const s = getComputedStyle(sel);
      if (s.appearance !== 'none' && Number.parseFloat(s.paddingRight) < 24) {
        out.push({ check: 'select-padding', detail: `${describe(sel)} native arrow with padding-right ${s.paddingRight}` });
      }
    }
    for (const trig of document.querySelectorAll('[role="combobox"], [aria-haspopup="listbox"]')) {
      if (!visible(trig) || inClosedDetails(trig) || trig.tagName === 'SELECT') continue;
      const icon = trig.querySelector('[aria-hidden="true"]');
      if (!icon) continue;
      const gap = trig.getBoundingClientRect().right - icon.getBoundingClientRect().right;
      if (gap < 8) out.push({ check: 'select-padding', detail: `${describe(trig)} arrow ${Math.round(gap)}px from right edge` });
    }
    return out;
  };

  const makeColorResolver = () => {
    const canvas = document.createElement('canvas');
    canvas.width = 1;
    canvas.height = 1;
    const ctx = canvas.getContext('2d', { willReadFrequently: true });
    return (cssColor) => {
      if (!ctx || !cssColor) return null;
      ctx.clearRect(0, 0, 1, 1);
      ctx.fillStyle = 'rgba(0,0,0,0)';
      ctx.fillStyle = cssColor;
      if (ctx.fillStyle === 'rgba(0, 0, 0, 0)' && !/transparent|rgba\([^)]*,\s*0\s*\)|\/\s*0\s*\)/.test(cssColor)) return null;
      ctx.fillRect(0, 0, 1, 1);
      const [r, g, b, a] = ctx.getImageData(0, 0, 1, 1).data;
      return [r, g, b, a / 255];
    };
  };

  const checkContrast = (nodes) => {
    const out = [];
    const resolveColor = makeColorResolver();
    const blend = (fg, bg) => {
      const a = fg[3];
      return [fg[0] * a + bg[0] * (1 - a), fg[1] * a + bg[1] * (1 - a), fg[2] * a + bg[2] * (1 - a), 1];
    };
    const effectiveOpacity = (el) => {
      let op = 1;
      for (let cur = el; cur && cur !== document.documentElement; cur = cur.parentElement) op *= Number.parseFloat(getComputedStyle(cur).opacity);
      return op;
    };
    const bgOf = (el) => {
      const stack = [];
      for (let cur = el; cur; cur = cur.parentElement) {
        const raw = getComputedStyle(cur).backgroundColor;
        const c = resolveColor(raw);
        if (c && c[3] > 0) stack.push(c);
        if (c && c[3] >= 0.99) break;
      }
      let acc = [255, 255, 255, 1];
      for (let i = stack.length - 1; i >= 0; i--) acc = blend(stack[i], acc);
      return acc;
    };
    const lum = ([r, g, b]) => [r, g, b].map((v) => {
      const s = v / 255;
      return s <= 0.03928 ? s / 12.92 : Math.pow((s + 0.055) / 1.055, 2.4);
    }).reduce((acc, v, i) => acc + v * [0.2126, 0.7152, 0.0722][i], 0);
    const ratio = (c1, c2) => {
      const [l1, l2] = [lum(c1), lum(c2)].sort((a, b) => b - a);
      return (l1 + 0.05) / (l2 + 0.05);
    };

    const targets = new Set(nodes.map((n) => n.parentElement));
    for (const ctrl of document.querySelectorAll('input:not([type="checkbox"]):not([type="radio"]):not([type="hidden"]), textarea, select')) {
      if (visible(ctrl) && !inClosedDetails(ctrl)) targets.add(ctrl);
    }
    for (const el of targets) {
      if (!el || el.closest(':disabled, [aria-disabled="true"]')) continue;
      const s = getComputedStyle(el);
      const fg = resolveColor(s.color);
      if (!fg) {
        out.push({ check: 'contrast', detail: `${describe(el)} unparseable foreground color "${s.color}"` });
        continue;
      }
      const bg = bgOf(el);
      const effFg = blend([fg[0], fg[1], fg[2], fg[3] * effectiveOpacity(el)], bg);
      const cr = ratio(effFg, bg);
      const px = Number.parseFloat(s.fontSize);
      const bold = Number.parseInt(s.fontWeight, 10) >= 700;
      const floor = (px >= 24 || (px >= 18.66 && bold)) ? largeMinContrast : minContrast;
      if (cr < floor) {
        out.push({ check: 'contrast', detail: `${describe(el)} ratio ${cr.toFixed(2)}:1 < ${floor}:1 (fg ${s.color}, bg rgb(${bg.slice(0, 3).map(Math.round).join(',')}))` });
      }
    }
    return out;
  };

  const measureCopyDensity = (nodes) => {
    const CONTROLS = 'button, a[href], input:not([type="hidden"]), select, textarea, summary, [role="button"], [role="tab"], [role="menuitem"], [role="checkbox"], [role="switch"], [role="combobox"], [role="radio"], [role="slider"], [role="textbox"]';
    const visibleWords = nodes
      .filter((n) => root.contains(n))
      .reduce((sum, n) => sum + n.textContent.trim().split(/\s+/).filter(Boolean).length, 0);
    const interactiveElements = [...root.querySelectorAll(CONTROLS)].filter((el) => visible(el) && !inClosedDetails(el)).length;
    const wordsPerElement = interactiveElements > 0 ? Number((visibleWords / interactiveElements).toFixed(1)) : null;
    return { visibleWords, interactiveElements, wordsPerElement };
  };

  const nodes = collectTextNodes();
  const failures = [
    ...checkScroll(),
    ...checkTextOverflowAndClip(nodes),
    ...checkWords(nodes),
    ...checkInputsAndSelects(),
    ...checkContrast(nodes),
  ];
  return { ok: failures.length === 0, count: failures.length, failures: failures.slice(0, 40), copyDensity: measureCopyDensity(nodes) };
}
```

---

## What Each Check Catches & How to Fix It

| Check | Defect caught | Typical root fix |
| --- | --- | --- |
| `horizontal-overflow` / `sideways` | Elements pushing past viewport or `<main>` width | Fix fixed widths, add `min-width: 0` on flex/grid children, wrap wide tables in their own `overflow-x: auto` region |
| `fixed-shell-vertical` | Double scrollbar on a fixed-height workspace app | Ensure shell uses `height: 100dvh` with `overflow: hidden` and inner scroll regions use `min-height: 0; overflow-y: auto` |
| `overflow` / `clip` | Button labels, badges, or cells cut off by their box | Remove fixed widths on text controls; use content-driven `min-width` and wrapping flex containers |
| `word` / `input-clip` | Narrow table column crushing numbers/words to 1–2 chars | Set strict per-column `min-width`, collapse 4-checkbox edge controls into a visual popover, allow pane resize or table scroll |
| `select-padding` | Dropdown arrow colliding with `<select>` or combobox edge | Add right padding for the arrow (`>= 24px` native, `>= 8px` edge gap on custom triggers), or replace 2–4 option selects with segmented controls |
| `contrast` | White-on-white active buttons, washed-out muted labels, CSS Color 4 (`oklch`) and opacity slips | Pair explicit foreground and background tokens on every state (`:hover`, `.active`, `[aria-pressed="true"]`) |
| `copyDensity` *(advisory)* | Wordy product UI where explanatory prose outweighs controls (`visibleWords / interactiveElements`, `null` when zero controls) | Compare against well-loved reference apps in the same category; trim filler subtitles, card intros, and redundant helper text while keeping required labels, errors, and disclosures |

---

## Multi-Route QA Script Note

During interactive feature work, run the audit above via Playwright MCP `browser_evaluate` and capture screenshots with `browser_take_screenshot` (which also satisfies `.agents/hooks/policy/ui-gate.sh`). When a `qa-verifier` cell audits many routes or multi-step flows, it may embed the same checks in a single-call Node Playwright script per `.agents/personas/qa-verifier.md`.
