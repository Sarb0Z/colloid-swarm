// @ts-check
// The website builder a site runs on, for the fix kit's paste steps. Only WordPress documents its marker (the REST API
// link, developer.wordpress.org/rest-api/using-the-rest-api/discovery); the others are widely seen markers, so this is
// a guess the owner confirms. Real tags only: comments, inline script bodies and templates are blanked first, asset
// hosts must match whole, and two builders' assets on one page give no guess (a WordPress site with a Shopify button).
import { blankComments, tagsOf } from "../lib/html.mjs";

// [name, marker strength 2: a header, generator or attribute the builder itself writes; 1: its asset hosts].
const BUILDERS = [
  {
    name: "WordPress",
    header: h => /rel="?https:\/\/api\.w\.org\/"?/.test(h.get("link") || ""),
    generator: /^WordPress\b/i,
    attr: (/** @type {string} */ html) => tagsOf(html, "link").some(l => l.rel === "https://api.w.org/"),
    path: /\/wp-(?:content|includes)\//,
  },
  {
    name: "Shopify",
    header: h => h.has("x-shopid") || h.has("x-shopify-stage") || /shopify/i.test(h.get("powered-by") || ""),
    hosts: ["cdn.shopify.com"],
  },
  {
    name: "Wix",
    header: h => h.has("x-wix-request-id"),
    generator: /^Wix\.com\b/i,
    hosts: ["static.wixstatic.com"],
    suffix: ".parastorage.com",
  },
  {
    name: "Squarespace",
    header: h => /^Squarespace$/i.test(h.get("server") || ""),
    generator: /^Squarespace\b/i,
    hosts: ["static1.squarespace.com", "images.squarespace-cdn.com"],
  },
  {
    name: "Webflow",
    generator: /^Webflow\b/i,
    attr: html => tagsOf(html, "html").some(t => "data-wf-site" in t),
    hosts: ["cdn.prod.website-files.com", "assets.website-files.com"],
  },
];

/** @param {string} html @param {Headers} headers @returns {{ name: string, plugin?: string } | null} */
export function platformOf(html, headers) {
  const h = blankComments(html)
    .replace(/<template\b[\s\S]*?<\/template>/gi, " ")
    .replace(/(<script\b[^>]*>)[\s\S]*?<\/script>/gi, "$1</script>");
  const generator = tagsOf(h, "meta").find(m => String(m.name).toLowerCase() === "generator")?.content || "";
  // Asset addresses: what the page loads, not what it links to.
  const assets = [
    ...tagsOf(h, "script").map(t => t.src),
    ...tagsOf(h, "link")
      .filter(t => /stylesheet|preload|icon/i.test(t.rel || ""))
      .map(t => t.href),
    ...tagsOf(h, "img").map(t => t.src),
  ].filter(Boolean);
  const hostOf = u => {
    try {
      return new URL(u, "https://site.invalid").hostname;
    } catch {
      return "";
    }
  };
  const scored = BUILDERS.map(b => {
    const strong = (b.header?.(headers) || (b.generator?.test(generator) ?? false) || b.attr?.(h)) ?? false;
    const weak = assets.some(u => {
      const host = hostOf(u);
      return (b.hosts || []).includes(host) || (b.suffix && host.endsWith(b.suffix)) || (b.path && b.path.test(u));
    });
    return { name: b.name, score: strong ? 2 : weak ? 1 : 0 };
  }).filter(s => s.score);
  const top = Math.max(0, ...scored.map(s => s.score)),
    best = scored.filter(s => s.score === top);
  if (best.length !== 1) return null;
  const name = best[0].name;
  if (name !== "WordPress") return { name };
  // The two big SEO plugins mark their JSON-LD block with a class of their own.
  const cls = tagsOf(h, "script").map(t => String(t.class || ""));
  const plugin = cls.some(c => /\byoast-schema-graph\b/.test(c))
    ? "Yoast SEO"
    : cls.some(c => /\brank-math-schema\b/.test(c))
      ? "Rank Math"
      : null;
  return plugin ? { name, plugin } : { name };
}
