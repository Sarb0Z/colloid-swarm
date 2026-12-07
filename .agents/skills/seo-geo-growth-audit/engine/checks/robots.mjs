// @ts-check
// robots.txt checks, and the AI crawler access the report shows. Parsing and matching live in lib/robots.mjs.
import { AI_BOTS, signalPlacement, aiRobots } from "./agents.mjs";
import { quote } from "../lib/findings.mjs";
import { pathKey } from "../crawl/fetch.mjs";
import { allowedBy, googleField, groupFor, groupOf, keyAndValue, parseRobots } from "../lib/robots.mjs";
export { allowedBy, groupFor, groupOf, parseRobots } from "../lib/robots.mjs";

/** A redirect chain that never ended: "a redirect loop: A → B → A", or "more than <max> redirects: A → … → Z". */
export function endlessRedirect(chain, max) {
  const urls = chain.map(c => c.url),
    again = urls.findIndex((u, i) => urls.indexOf(u) < i);
  return again > 0
    ? `a redirect loop: ${[...urls.slice(0, again), urls[again]].join(" → ")}`
    : `more than ${max} redirects: ${urls[0]} → … → ${urls.at(-1)}`;
}

// Returns the parsed rules (null when unreadable), whether the server failed, and the `User-agent: *` group.
export function checkRobots(robotsRes, { add, evalRules, startOrigin: START_ORIGIN }) {
  // An empty file is valid: no rules.
  const robots =
    robotsRes.status === 200 && !robotsRes.over && !/<html/i.test(robotsRes.body || "")
      ? parseRobots(robotsRes.body || "")
      : null;
  // Google treats a 4xx other than 429 as no rules, and a 5xx, 429 or no answer as a server error that halts crawling.
  // After five redirects it treats the file as missing.
  // https://developers.google.com/search/docs/crawling-indexing/robots/robots_txt
  const robotsHops = robotsRes.error === "too many redirects";
  const robotsDown = !robotsHops && (robotsRes.status >= 500 || robotsRes.status === 429 || robotsRes.status === 0);
  evalRules("CRAWL-01", ...(robotsDown ? [] : ["MAP-01", "MAP-05", "MAP-06"]));
  const star = robots ? groupFor(robots, "*") : null;
  if (robotsDown)
    add(
      "robots-server-error",
      START_ORIGIN + "/robots.txt",
      robotsRes.status ? `status ${robotsRes.status}` : `no answer: ${robotsRes.error}`,
    );
  else if (robotsHops)
    add(
      "robots-missing",
      START_ORIGIN + "/robots.txt",
      `${endlessRedirect(robotsRes.chain, 5)}. Google stops after 5 and reads that as no robots.txt`,
    );
  else if (!robots)
    add(
      "robots-missing",
      START_ORIGIN + "/robots.txt",
      robotsRes.status !== 200
        ? `status ${robotsRes.status}`
        : robotsRes.body
          ? "returns an HTML page instead (soft 404)"
          : "an empty file",
    );
  else {
    // Judged as Googlebot reads it: its own group if it has one, else `User-agent: *`.
    const google = groupOf(robots.google, "googlebot"),
      which = groupFor(robots.google, "googlebot")
        ? "Googlebot's own group (User-agent: Googlebot)"
        : "User-agent: *, which Googlebot follows as it has no group of its own,";
    if (google && !allowedBy(google, "/"))
      add("robots-blocks-all", START_ORIGIN + "/robots.txt", `${which} is not allowed to crawl /`);
    // Bingbot ignores `*` once it has a group of its own, and Bing documents no forgiving reading, so RFC 9309's.
    // https://www.bing.com/webmasters/help/how-to-create-a-robots-txt-file-cb7c31ec
    else if (!allowedBy(groupOf(robots, "bingbot"), "/"))
      add(
        "robots-blocks-bing",
        START_ORIGIN + "/robots.txt",
        `${groupFor(robots, "bingbot") ? "Bingbot's own group (User-agent: Bingbot)" : "User-agent: *, which Bingbot follows as it has no group of its own,"} is not allowed to crawl /`,
      );
    // Only a bot's own group counts here; a block by `User-agent: *` shows in the AI bot table instead.
    for (const [bot, , , , { alias } = {}] of AI_BOTS) {
      const g = ownGroup(robots, bot, alias);
      if (g && !allowedBy(g, "/")) add("ai-bots-blocked", START_ORIGIN + "/robots.txt", bot);
    }
    // Anthropic names only ClaudeBot, Claude-SearchBot and Claude-User, so a group for its old names keeps none out.
    // https://support.claude.com/en/articles/8896518
    const old = ["anthropic-ai", "Claude-Web"].filter(n => groupFor(robots, n)?.rules.some(r => !r.allow && r.path));
    if (old.length && !groupFor(robots, "ClaudeBot"))
      add(
        "anthropic-old-names",
        START_ORIGIN + "/robots.txt",
        `User-agent: ${old.join(", ")}, and no group names ClaudeBot`,
      );
    // Link previews in Meta's apps, X and LinkedIn come from these crawlers, which must be able to fetch the page.
    // https://developers.facebook.com/docs/sharing/webmasters/web-crawlers
    // https://developer.x.com/en/docs/x-for-websites/cards/guides/troubleshooting-cards
    // https://www.linkedin.com/help/linkedin/answer/a521928
    for (const bot of ["facebookexternalhit", "Twitterbot", "LinkedInBot"]) {
      const g = groupFor(robots, bot);
      if (g && !allowedBy(g, "/"))
        add("share-crawler-blocked", START_ORIGIN + "/robots.txt", `User-agent: ${bot} disallows /`);
    }
    if (!robots.sitemaps.length) add("sitemap-not-in-robots", START_ORIGIN + "/robots.txt");
    for (const [id, d] of robotsLint(robotsRes.body)) add(id, START_ORIGIN + "/robots.txt", d);
    // A line may start with the path it applies to: `Content-Signal: /blog/ search=yes`. https://contentsignals.org
    for (const m of robotsRes.body.matchAll(/^\s*content-signal\s*:\s*(?:\/\S*\s+)?(.*)$/gim))
      for (const pair of m[1]
        .replace(/#.*/, "")
        .split(",")
        .map(x => x.trim())
        .filter(Boolean)) {
        // The policy's three keys, plus the use= field Cloudflare is testing in its managed robots.txt.
        const [k, v] = pair.split("=").map(x => (x || "").trim().toLowerCase());
        if (!/^(?:(?:search|ai-input|ai-train)=(?:yes|no)|use=(?:immediate|reference|full))$/.test(`${k}=${v}`))
          add("content-signal-invalid", START_ORIGIN + "/robots.txt", pair);
      }
  }
  return { robots, robotsDown, star };
}

// The files pages meant to rank load, against robots.txt: stylesheets and scripts for Googlebot, images for
// Googlebot-Image, which follows its own group or `*`, never Googlebot's. Images its own group blocks are kept out of
// Google Images on purpose, and a site Googlebot can't crawl at all is robots-blocks-all's. A host's robots.txt covers
// only that host, so files on the site's other hosts (a CDN, an images. subdomain) are judged by theirs, which only
// --outside reads, for 10 hosts at most (a local cap), the most used first.
// https://developers.google.com/search/docs/crawling-indexing/robots/robots_txt#order-of-precedence-for-user-agents
// https://developers.google.com/search/docs/crawling-indexing/robots/intro
// https://developers.google.com/search/docs/crawling-indexing/prevent-images-on-your-page
export async function blockedFiles(site, { outside }) {
  const { htmlPages, robots, indexable, add, notes, notChecked, follow, startOrigin, expectOrigin } = site;
  const byHost = new Map(); // origin -> file URL -> [kind, the first page loading it]
  for (const p of htmlPages)
    if (p.loads && indexable(p))
      for (const [kind, files] of Object.entries(p.loads))
        for (const f of files) {
          const o = new URL(f).origin,
            used = byHost.get(o) || byHost.set(o, new Map()).get(o);
          if (!used.has(f)) used.set(f, [kind, p.finalUrl]);
        }
  if (robots && byHost.has(startOrigin)) judgeFiles(robots, byHost.get(startOrigin), add);
  const bare = o => new URL(o).hostname.replace(/^www\./, ""),
    own = new Set([startOrigin, expectOrigin].map(bare)),
    others = [...byHost]
      .filter(([o]) => o !== startOrigin && [...own].some(h => bare(o) === h || bare(o).endsWith("." + h)))
      .sort((a, b) => b[1].size - a[1].size);
  if (!others.length) return;
  if (!outside) {
    notChecked.push({
      rule: "MAP-05",
      area: "MAP-05 robots.txt on the site's other hosts",
      reason: `The pages load files from ${others.length} other host(s) of the site, e.g. ${others[0][0]}, and each host's own robots.txt decides whether Google may fetch them. It wasn't read: that contacts more than the server being crawled, so it needs outside checks on (--outside).`,
    });
    return;
  }
  for (const [o, used] of others.slice(0, 10)) {
    const r = await follow(o + "/robots.txt", undefined, 5);
    if (r.status === 200 && r.body && !/<html/i.test(r.body)) judgeFiles(parseRobots(r.body), used, add, o);
    else if (r.status >= 500 || r.status === 429 || r.status === 0)
      notes.push(
        `${o}/robots.txt answered ${r.status ? `status ${r.status}` : "nothing"}. Google reads that as the whole host blocked for now, so it may not fetch the pages' files from there.`,
      );
  }
  if (others.length > 10)
    notes.push(
      `The pages load files from ${others.length} of the site's other hosts; the robots.txt of the first 10 was read.`,
    );
}
const KIND = { css: "stylesheet", js: "script", img: "image" };
// at: the other host the rules come from; null for the site's own, whose block of / is robots-blocks-all's.
function judgeFiles(robots, used, add, at = null) {
  const google = groupOf(robots.google, "googlebot"),
    image = groupFor(robots.google, "googlebot-image") ? null : groupFor(robots.google, "*");
  if (!at && google && !allowedBy(google, "/")) return;
  for (const [f, [kind, page]] of used) {
    const g = kind === "img" ? image : google;
    if (g && !allowedBy(g, pathKey(f)))
      add(
        "robots-blocks-assets",
        page,
        `${KIND[kind]} ${f}${at ? ` (${at}/robots.txt)` : ""}${kind === "img" ? ", by User-agent: *, which Googlebot-Image follows when it has no group of its own" : ""}`,
      );
  }
}

// Bing honours Crawl-delay, from Bingbot's own group or else `*`, over Crawl Control: one URL per delay, so 86,400 / delay
// a day. Medium once the site has more URLs than that, a local line, else a note. urls: the URLs the crawl knew of.
// https://www.bing.com/webmasters/help/crawl-error-alerts-e29a3f3e
// https://www.bing.com/webmasters/help/crawl-control-55a30303
export function bingDelay(robots, { add, notes, startOrigin: START_ORIGIN, urls }) {
  const g = robots && groupOf(robots, "bingbot");
  if (!g?.delay) return;
  const day = Math.floor(86400 / g.delay),
    n = x => x.toLocaleString("en-US"),
    which = groupFor(robots, "bingbot")
      ? "Bingbot's own group (User-agent: Bingbot)"
      : "User-agent: *, which Bingbot follows as it has no group of its own";
  if (urls > day)
    add(
      "bing-crawl-delay",
      START_ORIGIN + "/robots.txt",
      `Crawl-delay: ${g.delay} in ${which}: at most ${n(day)} URLs a day, and the crawl knew of ${n(urls)}`,
    );
  else
    notes.push(
      `robots.txt sets Crawl-delay: ${g.delay} in ${which}, so Bing fetches at most ${n(day)} URLs a day, and that overrides Crawl Control in Bing Webmaster Tools. It's more than the ${n(urls)} URLs the crawl knew of.`,
    );
}

// Google skips the fields in OTHER_FIELDS, but other crawlers read them.
// https://developers.google.com/search/docs/crawling-indexing/robots/robots_txt
const OTHER_FIELDS = new Set([
    "crawl-delay",
    "host",
    "clean-param",
    "content-signal",
    "content-usage",
    "request-rate",
    "visit-time",
  ]),
  ROBOTS_MAX = 500 * 1024;
/** [finding id, detail] for each line crawlers skip or misread, and a file over Google's size limit. @param {string} txt */
export function robotsLint(txt) {
  /** @type {[string, string][]} */
  const out = [];
  let grouped = false,
    afterRule = false,
    paths = new Map(); // a group's rule paths -> [allow, the line]
  txt.split(/\r\n|\r|\n/).forEach((raw, i) => {
    const line = raw.replace(/#.*/, "").trim();
    if (!line) return;
    const c = line.indexOf(":"),
      key = (c < 0 ? line.split(/\s+/)[0] : line.slice(0, c).trim()).toLowerCase(),
      at = `line ${i + 1}: ${quote(line)}`,
      forgiven = googleField(key) !== null && (c >= 0 || keyAndValue(line)),
      skipped = why =>
        out.push([
          "robots-line-ignored",
          `${at} ${why}${forgiven ? ": Google reads it, but other crawlers that follow RFC 9309 skip it" : ", so crawlers skip it"}`,
        ]);
    // Google still starts a group at a forgiven User-agent line, which is reported on its own.
    if (forgiven && googleField(key) === "user-agent") grouped = true;
    if (c < 0) skipped("has no colon");
    else if (key === "user-agent") {
      grouped = true;
      if (afterRule) [paths, afterRule] = [new Map(), false];
    } else if (key === "allow" || key === "disallow") {
      if (!grouped)
        out.push(["robots-line-ignored", `${at} comes before any User-agent line, so it belongs to no group`]);
      // The same path allowed and disallowed: Google uses the least restrictive rule.
      // https://developers.google.com/search/docs/crawling-indexing/robots/robots_txt#order-of-precedence-for-rules
      const v = line.slice(c + 1).trim(),
        allow = key === "allow",
        seen = v && paths.get(v);
      afterRule = true;
      if (seen && seen[0] !== allow)
        out.push([
          "robots-allow-disallow",
          `${seen[1]} and ${at} in one group: Google uses the least restrictive rule, so ${v} stays crawlable`,
        ]);
      else if (v && !seen) paths.set(v, [allow, at]);
    } else if (key === "sitemap") {
      const v = line.slice(c + 1).trim();
      if (v && !/^https?:\/\//i.test(v)) out.push(["robots-sitemap-relative", at]);
    } else if (key === "noindex") out.push(["robots-noindex", at]);
    else if (key === "content-signals")
      skipped(`is spelt ${line.slice(0, c).trim()}, but the field is Content-Signal, singular`);
    else if (!OTHER_FIELDS.has(key)) skipped("has an unknown field");
  });
  const bytes = Buffer.byteLength(txt);
  if (bytes > ROBOTS_MAX) {
    const kept = Buffer.from(txt).subarray(0, ROBOTS_MAX).toString();
    out.push([
      "robots-too-big",
      `${Math.round(bytes / 1024)} KiB: Google stops reading partway through line ${kept.split(/\r\n|\r|\n/).length}`,
    ]);
  }
  return out;
}

// A versioned user-agent still matches by its bare name, so this is a note, not a finding.
export function versionedNote(robots, notes) {
  if (robots?.versioned.length) {
    const v = robots.versioned[0],
      bare = /^[A-Za-z_-]+/.exec(v)[0];
    const more = robots.versioned.length - 3;
    notes.push(
      `robots.txt names ${robots.versioned
        .slice(0, 3)
        .map(x => `User-agent: ${quote(x)}`)
        .join(
          ", ",
        )}${more > 0 ? ` and ${more} more` : ""} with more than the crawler's name. Google reads only the name, up to the first character that isn't a letter, "_" or "-", so ${quote(v)} counts as ${bare}. RFC 9309 allows only those characters, so other crawlers may not match it: write the bare name, such as \`User-agent: ${bare}\`.`,
    );
  }
}

// The group naming the bot, or the second name its vendor accepts.
const ownGroup = (robots, bot, alias) => groupFor(robots, bot) || (alias ? groupFor(robots, alias) : null);

// Search engines besides Google and Bing, each with the name its vendor's robots.txt help uses, as "Bot (group)" when
// robots.txt keeps it out of the whole site. Information only: it matters only for sites aiming at their markets.
// YandexBot reads its own group, else `User-agent: Yandex`, else `*`. https://yandex.com/support/webmaster/en/robot-workings/user-agent
// https://www.baidu.com/search/spider.html https://naver.me/spd https://o-seznam.cz/napoveda/vyhledavani/en/crawling-control/
// https://duckduckgo.com/duckduckgo-help-pages/results/duckduckbot https://webmaster.petalsearch.com/site/petalbot
const ENGINES = [["YandexBot", "Yandex"], ["Baiduspider"], ["Yeti"], ["SeznamBot"], ["DuckDuckBot"], ["PetalBot"]];
export function otherEnginesBlocked(robots) {
  if (!robots) return [];
  const star = groupFor(robots, "*");
  return ENGINES.flatMap(([bot, alias]) => {
    const own = groupFor(robots, bot),
      g = own || (alias && groupFor(robots, alias)) || star;
    if (!g || allowedBy(g, "/")) return [];
    return [`${bot} (${own ? "its own group" : g === star ? "User-agent: *" : `User-agent: ${alias}`})`];
  });
}

// Each AI bot's access: its own group, else `User-agent: *`. Also flags Content-Signal lines crawlers won't read.
// https://www.rfc-editor.org/rfc/rfc9309#section-2.2.1
export function aiBotAccess({ robots, robotsRes, star }, { add, extra, notes = [], startOrigin: START_ORIGIN }) {
  const others = otherEnginesBlocked(robots),
    google = robots && groupOf(robots.google, "googlebot");
  // Googlebot shut out too is robots-blocks-all, which says more.
  if (others.length && (!google || allowedBy(google, "/")))
    notes.push(
      `robots.txt keeps these search engines out of the whole site: ${others.join(", ")}. Fine if the site doesn't aim at their markets (Yandex: Russia; Baidu: China; Naver: South Korea; Seznam: Czechia; Petal Search: Huawei phones); otherwise allow them.`,
    );
  if (robots) {
    // Applebot falls back to Googlebot's group when it isn't named (https://support.apple.com/en-us/119829), and
    // YandexAdditional reads only its own group, never `*`.
    extra.aiBots = AI_BOTS.map(([bot, vendor, kind, mayIgnore, { alias, fallback, ownGroupOnly } = {}]) => {
      const own = ownGroup(robots, bot, alias),
        via = !own && fallback ? groupFor(robots, fallback) : null,
        g = own || via || (ownGroupOnly ? null : star);
      return {
        bot,
        vendor,
        kind,
        robots:
          !g || allowedBy(g, "/")
            ? "allowed"
            : own
              ? "blocked"
              : via
                ? `blocked-by-${fallback.toLowerCase()}`
                : "blocked-by-star",
        ...(mayIgnore ? { mayIgnore } : {}),
      };
    });
    // The shared AI-training opt-out (IETF draft-kelley-aipref-training-preference-signal) matches only its own group.
    const shared = groupFor(robots, "__usage_ai-training");
    extra.trainingOptOut = !shared
      ? "not-set"
      : !allowedBy(shared, "/")
        ? "blocked"
        : shared.rules.some(x => !x.allow && x.path)
          ? "partly"
          : "allowed";
    // Google plans to read the shared opt-out as a Google-Extended disallow when Google-Extended isn't named.
    // https://developers.google.com/search/blog/2026/10/ai-training-control
    if (extra.trainingOptOut === "blocked" && !groupFor(robots, "Google-Extended")) extra.googleExtendedGroup = false;
    for (const d of signalPlacement(robotsRes.body, g => !allowedBy(g, "/")))
      add("content-signal-placement", START_ORIGIN + "/robots.txt", d);
  }
}

// AI crawler rules that contradict each other, aipref Content-Usage lines, and Cloudflare's managed block. Both of
// Cloudflare's markers set botPreferenceSync, the field older reports use.
// https://developers.cloudflare.com/bots/additional-configurations/managed-robots-txt/
export function aiRobotRules({ robots, robotsRes }, { add, extra, startOrigin: START_ORIGIN }) {
  if (robots) {
    const ai = aiRobots(robotsRes.body, allowedBy);
    for (const c of ai.conflicts) add("ai-robots-conflict", START_ORIGIN + "/robots.txt", c);
    if (ai.usage.length) extra.contentUsage = ai.usage;
    if (/^\s*#\s*BEGIN Cloudflare (?:Bot Preference Sync|Managed content)\b/im.test(robotsRes.body))
      extra.botPreferenceSync = true;
  }
}
