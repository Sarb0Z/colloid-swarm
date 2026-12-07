// @ts-check
import { CHECKS } from "./catalog.mjs";
import { isLocal } from "./fetch.mjs";
import { SITEMAP_KEEP } from "../checks/sitemap.mjs";

// What the crawler can't judge, and what this run's setup (a build folder, robots.txt down, a capped sitemap) leaves unjudged.
export function markNotChecked({
  findings,
  evaluated,
  skip,
  sm,
  robotsRes,
  robotsDown,
  redirectSources,
  botCompared,
  DIR,
  BANNED,
  VERIFY,
  IGNORE_NOINDEX,
  START_ORIGIN,
}) {
  // CRAWL-09 never passes here: a real Googlebot comes from Google's IP addresses, which no request from here can.
  const NOT_CRAWLABLE = [
    ...(["googlebot-blocked", "googlebot-differs", "googlebot-firewall"].some(k => findings.has(k))
      ? []
      : [
          [
            "CRAWL-09",
            "Bot protection and firewall",
            botCompared
              ? `A Googlebot user agent got the same status, robots tag, canonical, title and text as a visitor on ${botCompared} page(s)${isLocal(START_ORIGIN) ? " of the local build, where no CDN or firewall sits in between; crawl the live site to include them" : ""}. A real Googlebot comes from Google's IP addresses, which a firewall can treat differently; confirm with the live test in Search Console's URL Inspection.`
              : "A local crawl can't see CDN or WAF behaviour toward Googlebot; check the CDN settings and URL Inspection after launch.",
          ],
        ]),
    [
      "CRAWL-11",
      "Drafts and publish flags",
      "The crawler can't see publish flags; check the content layer (scripts/content-scan.mjs).",
    ],
    ["SCHEMA-08", "Rich result eligibility", "Run one URL per template through Google's Rich Results Test."],
    ["META-07", "Search Console and Bing verification", "Check DNS or ask the owner."],
    ["LINK-03", "Circular linking design", "Needs a read of the related-content code and data."],
    ["CONTENT-03", "Keyword targeting and cannibalization", "Needs the content plan or Search Console query data."],
    [
      "CONTENT-11",
      "Spam policies (scaled content, doorways, site reputation, back-button hijacking)",
      'Needs a read of content strategy and scripts. The crawler covers parts of it: near-duplicate pages, links in comment sections without rel="ugc" or "nofollow", affiliate links without rel="sponsored" or "nofollow", inline scripts that may trap the Back button, and text for AI tools hidden in comments, hidden elements and data attributes; scripts loaded from files aren\'t read.',
    ],
    [
      "AI-02",
      "AI crawler access through the CDN/WAF",
      "robots.txt is checked; firewall behaviour toward OAI-SearchBot, Claude-SearchBot and PerplexityBot isn't visible locally.",
    ],
  ];
  for (const [rule, area, reason] of NOT_CRAWLABLE) skip(rule, reason, `${rule} ${area}`);
  // A build folder has no server of its own: the host sets the headers, status codes and redirects once it's deployed,
  // so what the folder server sent proves nothing either way.
  if (DIR) {
    for (const k of ["sec-headers", "csp-weak", "charset-mismatch", "redirect-chain", "link-to-redirect"])
      findings.delete(k);
    for (const [rule, area] of [
      ["TRUST-01", "Security headers and HSTS"],
      ["META-06", "Robots rules in the X-Robots-Tag header"],
      ["CRAWL-05", "The status code of unknown addresses"],
      ["CRAWL-08", "Server redirects"],
      ["URL-02", "Trailing-slash redirects"],
    ]) {
      evaluated.delete(rule);
      skip(
        rule,
        "A build folder has no web server, so these are up to the host once the site is deployed. Crawl the deployed site to check them.",
        `${rule} ${area}`,
      );
    }
  }
  // MAP-01 is half the robots.txt Sitemap: line, so only a sitemap finding settles it while robots.txt is down.
  if (robotsDown)
    for (const rule of ["MAP-01", "MAP-05", "MAP-06"])
      if (![...findings.keys()].some(k => CHECKS[k][0] === rule))
        skip(
          rule,
          `robots.txt answered ${robotsRes.status ? `status ${robotsRes.status}` : "nothing"}, so its ${rule === "MAP-01" ? "Sitemap: line" : "rules"} couldn't be read. Re-run once it returns 200.`,
        );
  // A page missing from the sitemap URLs read may be in the part past SITEMAP_KEEP.
  if (sm.cut && findings.delete("missing-from-sitemap") && evaluated.delete("MAP-03"))
    skip(
      "MAP-03",
      sm.filesLeft
        ? "Some crawled pages aren't in the first 60 sitemap files, the most this audit reads, so they may still be in the files after them."
        : `Some crawled pages aren't among the first ${SITEMAP_KEEP.toLocaleString("en-US")} sitemap URLs, the most this audit reads, so they may still be in the rest of the sitemap.`,
    );
  if (!redirectSources.length)
    skip(
      "URL-07",
      DIR
        ? "A build folder has no redirects. Pass --urls (old site URLs) when you crawl the running site."
        : "No redirect list given. Pass --urls (old site URLs), --redirect-rules (vercel.json, netlify.toml or _redirects) or --next-manifest .next/routes-manifest.json.",
      "URL-07 Old-URL redirects",
    );
  if (!BANNED && !VERIFY)
    skip(
      "CONTENT-10",
      "Pass --banned and --verify with the profile's claim lists.",
      "CONTENT-10 Banned and unconfirmed claims",
    );
  if (IGNORE_NOINDEX && evaluated.delete("CRAWL-02"))
    skip(
      "CRAWL-02",
      "Pre-launch run: noindex is expected now. Re-check after launch (CRAWL-03).",
      "CRAWL-02 Pages meant to rank are not noindex",
    );
}
