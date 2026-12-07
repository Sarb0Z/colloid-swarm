// @ts-check
// A site's own redirect rules as old,new pairs: vercel.json, Next's routes-manifest.json, netlify.toml and _redirects.
import { readFileSync } from "node:fs";

// Placeholders, splats and regex groups in either syntax.
const PATTERN = /[:*(){}]/;

// https://docs.netlify.com/manage/routing/redirects/overview/
// https://docs.netlify.com/manage/routing/redirects/redirect-options/
function tomlRules(text) {
  const out = [];
  /** @type {{ from?: string, to?: string, status?: number, conditional: boolean } | null} */
  let rule = null;
  for (const line of text.split(/\r?\n/)) {
    const header = /^\s*\[\[?\s*([\w.]+)\s*\]\]?/.exec(line);
    if (header) {
      if (header[1] === "redirects" && line.includes("[[")) out.push((rule = { conditional: false }));
      else if (rule && header[1].startsWith("redirects.")) rule.conditional = true;
      else rule = null;
      continue;
    }
    const kv = rule && /^\s*(\w+)\s*=\s*("(?:[^"\\]|\\.)*"|'[^']*'|[^\s#]+)/.exec(line);
    if (!kv) continue;
    const v = kv[2].startsWith('"') ? JSON.parse(kv[2]) : kv[2].startsWith("'") ? kv[2].slice(1, -1) : kv[2];
    if (["query", "conditions", "headers", "signed"].includes(kv[1])) rule.conditional = true;
    else if (kv[1] === "status") rule.status = Number(v);
    else if (kv[1] === "from" || kv[1] === "to") rule[kv[1]] = v;
  }
  return out;
}

// Netlify: from [query params] to [status[!]] [conditions]. Cloudflare Pages: from to [status].
// https://developers.cloudflare.com/pages/configuration/redirects/
function lineRules(text) {
  const out = [];
  for (const line of text.split(/\r?\n/)) {
    const t = line.trim().split(/\s+/);
    if (!/^(\/|https?:)/i.test(t[0])) continue;
    let i = 1;
    while (t[i] && t[i].includes("=") && !/^(\/|https?:)/i.test(t[i])) i++;
    const status = /^\d{3}!?$/.test(t[i + 1] || "") ? parseInt(t[i + 1]) : null;
    out.push({ from: t[0], to: t[i], status, conditional: i > 1 || t.length > i + (status == null ? 1 : 2) });
  }
  return out;
}

/** The fixed-path redirects in a rules file, and how many redirects it has that can't be asked as one URL (a
 * pattern, a condition, another host's address). Rewrites and Next's own trailing-slash redirects aren't counted.
 * @param {string} file */
export function readRedirectRules(file) {
  const text = readFileSync(file, "utf8").replace(/^\uFEFF/, "");
  let json, found;
  try {
    json = JSON.parse(text);
  } catch {}
  // https://vercel.com/docs/project-configuration/vercel-json#redirects
  if (json !== undefined) {
    if (!Array.isArray(json?.redirects)) throw new Error("it has no redirects list");
    found = json.redirects
      .filter(r => !r?.internal)
      .map(r => ({
        from: r?.source,
        to: r?.destination,
        status: r?.statusCode ?? null,
        conditional: !!(r?.has || r?.missing),
      }));
  } else found = /^\s*\[\[\s*redirects\s*\]\]/m.test(text) ? tomlRules(text) : lineRules(text);
  const rules = [];
  let skipped = 0;
  // Default statuses differ by host (Netlify 301, Cloudflare 302), so the crawl asks each rule for its real one.
  for (const r of found) {
    if (r.status != null && !(r.status >= 300 && r.status < 400)) continue;
    if (typeof r.from !== "string" || typeof r.to !== "string" || !r.to) continue;
    if (r.conditional || !r.from.startsWith("/") || PATTERN.test(r.from)) skipped++;
    else rules.push({ from: r.from, to: r.to });
  }
  return { rules, skipped };
}

/** Each rule whose target is another rule's source: the paths it passes through, and whether it comes back round.
 * key gives a URL's path key, or null for another site.
 * @template {{ from: string, to: string }} R
 * @param {R[]} rules
 * @param {(u: string) => string | null} key */
export function ruleChains(rules, key) {
  const bySource = new Map();
  for (const r of rules) if (!bySource.has(key(r.from))) bySource.set(key(r.from), r); // the first match wins
  const out = [];
  for (const r of rules) {
    const hops = [r.from],
      seen = new Set([key(r.from)]);
    let cur = r,
      loop = false;
    for (let next; (next = bySource.get(key(cur.to))); cur = next) {
      hops.push(next.from);
      if ((loop = seen.has(key(next.from)))) break;
      seen.add(key(next.from));
    }
    if (hops.length > 1) out.push({ rule: r, hops: loop ? hops : [...hops, cur.to], loop });
  }
  return out;
}
