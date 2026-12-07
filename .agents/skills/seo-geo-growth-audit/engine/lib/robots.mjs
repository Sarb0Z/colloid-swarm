// @ts-check
// robots.txt parsing and matching, shared by every script that reads one.

// A user-agent counts by its name up to the first character other than a letter, "_" or "-", so "GPTBot/1.1" is
// GPTBot, as in Google's open-source parser and RFC 9309. agents: those names, lowercased; names: the lines as written;
// versioned: the lines that carried more, for a note. Content-Signal and aipref Content-Usage lines (rules inside a
// group, draft-ietf-aipref-attach-05) go on their group's signals and usage, or on loose before the first User-agent
// line; line is 1-based. google is the file as Googlebot reads it, for judging Googlebot (see googleField).
// https://github.com/google/robotstxt
// https://www.rfc-editor.org/rfc/rfc9309#section-2.2.1
/** @param {string} txt */
export function parseRobots(txt) {
  return { ...readRobots(txt, false), google: readRobots(txt, true) };
}
// Google's parser reads a field by its start and forgives these misspellings, and takes whitespace for a missing colon
// when only a key and a value are left. RFC 9309 crawlers read only the exact names, each followed by a colon.
// https://github.com/google/robotstxt/blob/master/robots.cc
// https://www.rfc-editor.org/rfc/rfc9309#section-2.2
const GOOGLE_FIELDS = /** @type {[string, RegExp][]} */ ([
  ["user-agent", /^(?:user-agent|useragent|user agent)/],
  ["allow", /^allow/],
  ["disallow", /^(?:disallow|dissallow|dissalow|disalow|diasllow|disallaw)/],
  ["sitemap", /^(?:sitemap|site-map)/],
]);
/** The field Google reads a lowercased key as, or null. @param {string} key */
export const googleField = key => GOOGLE_FIELDS.find(([, re]) => re.test(key))?.[0] ?? null;
/** @param {string} line */
export const keyAndValue = line => /^\S+\s+\S+$/.test(line);
/** @param {string} txt @param {boolean} google */
function readRobots(txt, google) {
  /** @type {{ agents: string[], names: string[], rules: { allow: boolean, path: string }[], signals: { line: number, k: string, v: string }[], usage: { line: number, k: string, v: string }[], delay?: number }[]} */
  const groups = [];
  const sitemaps = [],
    versioned = [],
    loose = [];
  let cur = null;
  // RFC 9309: a line ends at CR, LF or CRLF.
  // https://www.rfc-editor.org/rfc/rfc9309
  String(txt || "")
    .split(/\r\n|\r|\n/)
    .forEach((raw, i) => {
      const line = raw.replace(/#.*/, "").trim(),
        c = google && !line.includes(":") && keyAndValue(line) ? line.search(/\s/) : line.indexOf(":");
      if (c < 0) return;
      const key = line.slice(0, c).trim().toLowerCase(),
        k = google ? (googleField(key) ?? key) : key,
        v = line.slice(c + 1).trim();
      if (k === "sitemap") {
        if (v) sitemaps.push(v);
      } else if (k === "user-agent") {
        if (!cur || cur.rules.length) groups.push((cur = { agents: [], names: [], rules: [], signals: [], usage: [] }));
        const name = v.startsWith("*") ? "*" : /^[A-Za-z_-]+/.exec(v)?.[0] || v;
        if (name !== v && name !== "*") versioned.push(v);
        cur.agents.push(name.toLowerCase());
        cur.names.push(v);
      } else if (k === "content-signal" || k === "content-usage")
        (cur ? cur[k === "content-signal" ? "signals" : "usage"] : loose).push({ line: i + 1, k, v });
      else if ((k === "allow" || k === "disallow") && cur) cur.rules.push({ allow: k === "allow", path: v });
      else if (k === "crawl-delay" && cur && Number(v) > 0) cur.delay = Number(v);
    });
  return { groups, sitemaps, versioned, loose };
}
// "*" matches anything, a "$" at the end anchors the path, and a "$" anywhere else is a plain character. Greedy
// two-pointer matching, not a regex: a rule like /a*a*a*…b would make a backtracking regex hang on a long path.
export function ruleMatches(rule, path) {
  const end = rule.endsWith("$"),
    p = end ? rule.slice(0, -1) : rule + "*"; // an unanchored rule matches any path it starts
  let i = 0,
    j = 0,
    star = -1,
    mark = 0;
  while (j < path.length) {
    if (i < p.length && p[i] !== "*" && p[i] === path[j]) {
      i++;
      j++;
    } else if (i < p.length && p[i] === "*") {
      star = i++;
      mark = j;
    } else if (star >= 0) {
      i = star + 1;
      j = ++mark;
    } else return false;
  }
  while (p[i] === "*") i++;
  return i === p.length;
}
// Rules and paths are compared percent-encoded: raw UTF-8 is encoded, hex digits uppercased, and an encoded unreserved
// character (%62 is "b") decoded.
// https://www.rfc-editor.org/rfc/rfc9309#section-2.2.2
// https://developers.google.com/search/docs/crawling-indexing/robots/robots_txt#url-matching-based-on-path-values
const encoded = s =>
  s.replace(/[\u0080-퟿-￿]|[\ud800-\udbff][\udc00-\udfff]/g, encodeURIComponent).replace(/%([0-9a-f]{2})/gi, (m, h) => {
    const c = String.fromCharCode(parseInt(h, 16));
    return /[\w.~-]/.test(c) ? c : m.toUpperCase();
  });
// The longest rule matching the path wins, an allow on a tie; rules with no path are ignored. No group: allowed.
export function allowedBy(group, path) {
  if (!group) return true;
  const p = encoded(path);
  let best = null,
    len = 0;
  for (const r of group.rules) {
    if (!r.path) continue;
    const rule = encoded(r.path);
    if (ruleMatches(rule, p) && (!best || rule.length > len || (rule.length === len && r.allow))) {
      best = r;
      len = rule.length;
    }
  }
  return !best || best.allow;
}
// Every group naming the crawler, combined into one, as RFC 9309 2.2.1 requires, or null. delay: the longest
// Crawl-delay among them, in seconds.
export const groupFor = (robots, agent) => {
  const a = agent.toLowerCase(),
    gs = robots.groups.filter(g => g.agents.includes(a));
  return gs.length
    ? { agents: [a], rules: gs.flatMap(g => g.rules), delay: Math.max(0, ...gs.map(g => g.delay ?? 0)) || null }
    : null;
};
// The one group a crawler obeys: its own groups combined, else the `User-agent: *` groups. Google never merges
// agent-specific and global groups.
// https://developers.google.com/search/docs/crawling-indexing/robots/robots_txt#order-of-precedence-for-user-agents
export const groupOf = (robots, agent) => groupFor(robots, agent) || groupFor(robots, "*");
