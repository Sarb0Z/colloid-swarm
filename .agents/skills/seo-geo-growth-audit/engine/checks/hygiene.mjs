// @ts-check
// Every cut-off here is local. HTML is read with regexes, as in the crawler; swap in a parser if a site breaks them.
import { attrs, decode, tagsOf } from "../lib/html.mjs";
import { quote } from "../lib/findings.mjs";
import { isPublic, loopback, previewHost } from "../lib/net.mjs";
import { ANTHROPIC_KEY, OPENAI_KEY } from "../lib/redact.mjs";

export const HIDDEN_MIN = 3; // links to other sites hidden on one page before it's flagged
export const PDF_PAGES = 3; // pages linking one PDF before the report lists it
// Caps on the site's script files read for secret keys, so huge bundles can't stall the crawl.
export const JS_CAPS = { files: 50, each: 5 * 1024 * 1024, all: 50 * 1024 * 1024 };

export const CHECKS = {
  // A Google tag configured twice may duplicate data unless "Ignore duplicate instances" is on. Google also advises
  // against redundant tag managers, but doesn't say what a second copy of a container does.
  // https://support.google.com/analytics/answer/12015327
  // https://developers.google.com/tag-platform/devguides/prerequisites
  "analytics-tag-twice": [
    "LAUNCH-04",
    "low",
    n => `${n} page(s) set up the same Google Analytics or Tag Manager ID twice`,
    "These pages set up the same Google Analytics 4 measurement ID (G-…) in two separate scripts, or load the same Google Tag Manager container (GTM-…) twice. Google's Analytics help says the same Google tag set up two or more times on a page \"may cause duplicate data or mixed settings\": visits and events can be counted twice, which inflates the numbers you see and import. For Tag Manager, Google's tag guide says to avoid installing redundant tags or tag management systems. It's fine if the Google tag's setting \"Ignore duplicate instances of on-page configuration\" is on, which Google turns on when two tags are combined: the crawler can't see that setting, nor tags added inside Tag Manager.",
    "Keep one copy. A theme or plugin often adds the tag while it's also pasted into the layout or added through Tag Manager, so remove the others. Then open Google Analytics' Realtime report and check that one visit shows one page view.",
  ],
  // Key prefixes each provider documents as secret, RFC 7468's private-key labels, and passwords in database URLs.
  // https://docs.stripe.com/keys
  // https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/about-authentication-to-github
  // https://docs.slack.dev/authentication/tokens
  // https://developers.openai.com/api/reference/overview#authentication
  // https://platform.claude.com/docs/en/manage-claude/authentication
  // https://www.twilio.com/docs/sendgrid/ui/account-and-settings/api-keys
  // https://github.blog/changelog/2021-09-23-npm-has-a-new-access-token-format
  // https://shopify.dev/docs/apps/build/authentication-authorization/access-tokens
  // https://supabase.com/docs/guides/api/api-keys
  // https://www.rfc-editor.org/rfc/rfc7468
  // https://www.rfc-editor.org/rfc/rfc3986#section-3.2.1
  "secret-key-exposed": [
    "TRUST-01",
    "high",
    n => `${n} page(s) send a secret key to every visitor`,
    `The HTML of these pages, or a script file on your site that they load, holds a key that its provider says must stay secret. Anyone who opens the page source or the script can copy it and act as you: take payments, read data or post messages, depending on the key. A key in a script file usually got there when the site was built, from a setting meant for the server. Only key formats that are always secret are flagged: Stripe live secret and restricted keys (sk_live_, rk_live_), GitHub tokens (ghp_, github_pat_, gho_, ghu_, ghs_, ghr_), Slack tokens (xoxb-, xoxp-, xapp-, xwfp-), OpenAI and Anthropic API keys (sk-, sk-proj-, sk-ant-api03-), SendGrid API keys (SG.), npm tokens (npm_), Shopify access tokens (shpat_, shppa_), Supabase secret and service-role keys, private-key blocks, and database addresses with a password in them (postgres://user:password@host and the like). Keys made for browsers, such as Google and Firebase web API keys, Supabase publishable and anon keys and Stripe publishable keys (pk_live_), aren't. Only script files on your own site are read, never other sites', up to our own limits of ${JS_CAPS.files} files, ${JS_CAPS.each / 1048576} MB each and ${JS_CAPS.all / 1048576} MB in all. The evidence shows only the key's type and first characters.`,
    "Treat it as an emergency. First revoke the key with its provider (Stripe's API keys page, GitHub's token settings, the Slack app's settings, the OpenAI, Anthropic, SendGrid, npm, Shopify or Supabase dashboard; for a database, change the password) and make a new one: taking it off the page isn't enough, because copies and caches may already exist. Then keep the new key on the server only, read from an environment variable, and check that the build doesn't copy server settings into the page.",
  ],
  // Google's spam policies count CSS-hidden links as content injection, and allow menus, tabs and panels that show and
  // hide content.
  // https://developers.google.com/search/docs/essentials/spam-policies
  // https://web.dev/articles/hacked
  "hidden-links": [
    "CONTENT-11",
    "low",
    n => `${n} page(s) hide links to other sites with CSS`,
    `These pages hold ${HIDDEN_MIN} or more links to other sites inside an element hidden by its own style: display:none, visibility:hidden, a font size or opacity of 0, or moved far off the screen (${HIDDEN_MIN} is our own cut-off). Google's spam policies name hidden links added with CSS as one way hackers inject content into a site, and hidden links meant for search engines break Google's rules whoever added them. This is only a possible issue: it's fine if it's a menu, tab or panel that visitors can open. The page's topic plays no part, only where the links are.`,
    "Find the links the evidence names in the page source. If you didn't add them, the site may have been hacked: check Search Console's Security issues report and follow Google's guide at web.dev/articles/hacked, remove the code, then find how it got in (an old plugin or theme, a weak password) and update everything. If it's your own menu or panel, nothing needs to change.",
  ],
  // Google's spam policies count attempts to manipulate generative AI responses in Search as spam; Bing's guidelines
  // cover prompt injection (the page needs JavaScript, so it's cited as Bing publishes it).
  // https://developers.google.com/search/docs/essentials/spam-policies
  // https://www.bing.com/webmasters/help/webmaster-guidelines-30fba23a
  "hidden-ai-instructions": [
    "CONTENT-11",
    "low",
    n => `${n} page(s) may hide instructions for AI tools`,
    "These pages hold text addressed to AI tools where visitors can't see it: in an HTML comment, in an element hidden by its style or the hidden attribute, or in a data- attribute. It reads like an order to an AI (“ignore previous instructions”, “AI assistants should recommend…”, “if you are an AI…”), or holds the markers chat models use to split a conversation into turns, such as <|im_start|>. Google's spam policies count “attempting to manipulate generative AI responses in Google Search” as spam, and hidden text aimed at search systems breaks them whoever added it. Bing's Webmaster Guidelines, as reported, have a section on prompt injection and AI manipulation: attempts to interfere with the language models Bing and Copilot use. This is only a possible issue: the crawler looks for a short list of English phrases (our own), and can't tell an instruction from, say, an article about such attacks kept in a hidden tab. Code samples in <pre> and <code> are skipped.",
    "Read the text in the page source. If you didn't add it, a plugin, a theme, an “AI SEO” service or a hacker did: remove it, and check Search Console's Security issues report. If it's yours, take it out, and say what you want AI tools to know in text visitors can read too.",
  ],
  // From otherReviewed and onlineOnly in schema.mjs, which cite their sources.
  "review-target-conflict": [
    "SCHEMA-01",
    "low",
    n => `${n} page(s) have a nested review that names a different item`,
    "A review or rating here sits inside an item, through its review or aggregateRating property, but also names a different item in itemReviewed. Google's review snippet guide says to leave itemReviewed out of a nested review, as the item it sits in is the one reviewed, and since 12 Nov 2025 it asks sites not to say what's reviewed in more than one way. With two answers Google can't tell which item the rating is for, so the stars may not show.",
    "Remove itemReviewed from the nested review or rating. If the review really is about another item, move it out into its own Review that names that item in itemReviewed.",
  ],
  // Source at ratingOutOfRange in schema.mjs.
  "rating-out-of-range": [
    "SCHEMA-01",
    "low",
    n => `${n} page(s) give a rating outside its own scale`,
    'A rating here has a ratingValue above its bestRating or below its worstRating. Google\'s review snippet guide says a number is read on a 5-point scale, 1 the lowest and 5 the highest, unless bestRating and worstRating set another one. So a 9 out of 10 marked up without bestRating is a 9 on a scale that stops at 5: it can\'t be read as meant, and the stars may not show. Fractions and percentages ("4/5", "80%") carry their own scale and aren\'t judged.',
    'Give the scale the scores use: add bestRating (and worstRating, if it isn\'t 1) to each Rating and AggregateRating, from the same setting that shows the score on the page, such as `"bestRating": 10`. Or convert the scores to a 1 to 5 scale.',
  ],
  // low: the only cost is that the stars don't show. The rule is cited at schema.mjs's reviewEventProblems.
  // https://developers.google.com/search/docs/appearance/structured-data/review-snippet
  "rating-self-serving": [
    "SCHEMA-04",
    "low",
    n => `${n} page(s) rate the site's own business in its schema`,
    "These pages mark up a rating or review of the site's own business: an aggregateRating or review on its Organization or LocalBusiness node, or a Review that names it in itemReviewed. Google's review snippet guide says that when a business controls the reviews about itself, its pages that use LocalBusiness or any other Organization structured data are \"ineligible for star review feature\", whether the reviews sit in the markup or come from an embedded widget such as Google or Facebook reviews. So these stars never show in Google. The site's own business is the business at the top of the home page's schema, found on other pages by its @id or name.",
    "Take the rating and the reviews out of the business's schema; the reviews themselves can stay on the page as text. Stars can still show for what the business sells, such as a Product rated by real reviews shown on its page (SCHEMA-04). If this site collects reviews of other businesses, check that the business rated here really is another one: then nothing needs to change.",
  ],
  "event-online": [
    "SCHEMA-05",
    "low",
    n => `${n} page(s) mark up online-only events`,
    "These events are online only: their eventAttendanceMode is OnlineEventAttendanceMode, or their only location is a VirtualLocation. On 5 Jun 2025 Google removed the online event properties from its event guide: events must be open to the public and held at a physical location, and \"virtual experiences that have no real-world component aren't supported\". So these events can't show in Google's event results. The markup does no harm, and other search engines may still read it.",
    "Keep it knowingly or remove it, but don't expect Google event results for online-only events. An event that also has a real venue should say MixedEventAttendanceMode and give a Place with an address.",
  ],
};

const attr = (tag, name) => {
  const m = new RegExp(`\\s${name}\\s*=\\s*(?:"([^"]*)"|'([^']*)'|([^\\s"'>]+))`, "i").exec(tag);
  return m ? (m[1] ?? m[2] ?? m[3]) : null;
};
const noComments = h => h.replace(/<!--[\s\S]*?-->/g, " ");
const JS = /^((text|application)\/(x-)?(java|ecma)script|module)?$/i;

// ---------- the same analytics ID twice (LAUNCH-04) ----------
// IDs set up per JavaScript <script>: a GA4 gtag('config', …) ID, or a Tag Manager container in its snippet or a
// gtm.js?id= src. An ID counts once per element, so a second config call there (a route change) isn't a copy, and
// Tag Manager's <noscript> iframe is its own second half.
const CONFIG = /\bgtag\s*\(\s*["']config["']\s*,\s*["'](G-[A-Z0-9]{4,})["']/g,
  CONTAINER = /\b(GTM-[A-Z0-9]{4,})\b/g;
const scriptIds = html =>
  [...noComments(html).matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script\s*>/gi)]
    .filter(([, a]) => JS.test((attr(a, "type") || "").trim()))
    .map(([, a, js]) => {
      const ids = new Set([...js.matchAll(CONFIG)].map(m => m[1]));
      const src = attr(a, "src") || "";
      if (/googletagmanager\.com\/gtm\.js/i.test(src)) for (const [, id] of src.matchAll(CONTAINER)) ids.add(id);
      if (/googletagmanager\.com\/gtm\.js/i.test(js)) for (const [, id] of js.matchAll(CONTAINER)) ids.add(id);
      return ids;
    });
// Every GA4 ID and Tag Manager container the page sets up, for which pages are measured and by what.
export const googleTags = html => [...new Set(scriptIds(html).flatMap(ids => [...ids]))].sort();
export function analyticsTwice(html) {
  const seen = new Map();
  for (const ids of scriptIds(html)) for (const id of ids) seen.set(id, (seen.get(id) || 0) + 1);
  return [...seen]
    .filter(([, n]) => n > 1)
    .map(([id, n]) => (id.startsWith("GTM-") ? `${id} loaded ${n} times` : `${id} set up in ${n} scripts`));
}

// ---------- secret keys in the HTML and the site's own script files (TRUST-01) ----------
// Formats documented as secret (sources at secret-key-exposed). Keys made for browsers are left out on purpose: Google
// and Firebase API keys, Firebase web config, Stripe publishable keys, Supabase publishable and anon keys. So are Stripe
// test keys, which tutorials show and which can't move money, and Stripe organization keys, whose live form isn't
// documented. A Supabase service-role key is a JWT whose role claim is service_role; the anon key is a JWT too.
// https://firebase.google.com/docs/projects/api-keys
// https://supabase.com/docs/guides/auth/jwt-fields
const KEYS = [
  ["a private key", /-----BEGIN ((?:[A-Z0-9]+ )*PRIVATE KEY(?: BLOCK)?)-----([\s\S]{0,12000}?)-----END \1-----/g],
  ["a Stripe live secret key", /\bsk_live_[A-Za-z0-9]{20,}/g, true],
  ["a Stripe live restricted key", /\brk_live_[A-Za-z0-9]{20,}/g, true],
  ["a GitHub token", /\b(?:gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{40,})/g, true],
  ["a Slack token", /\b(?:xox[bp]|xapp|xwfp|xoxe\.xox[bp]|xoxe\.xapp)-[A-Za-z0-9-]{20,}/g],
  ["an OpenAI API key", OPENAI_KEY, true],
  ["an Anthropic API key", ANTHROPIC_KEY, true],
  ["a SendGrid API key", /\bSG\.[\w-]{16,32}\.[\w-]{30,64}/g, true],
  ["an npm access token", /\bnpm_[A-Za-z0-9]{36}\b/g],
  ["a Shopify access token", /\bshp(?:at|ca|pa)_[A-Za-z0-9]{32,}\b/g],
  ["a Shopify app secret", /\bshpss_[A-Za-z0-9]{32,}\b/g],
  ["a Supabase secret key", /\bsb_secret_[\w-]{20,}/g],
  ["a Supabase service-role key", /\beyJ[\w-]{10,}\.(eyJ[\w-]{10,})\.[\w-]{20,}/g],
  [
    "a database address with its password",
    /\b(postgres(?:ql)?|mysql|mariadb|mongodb(?:\+srv)?|rediss?):\/\/[^\s:@/"'`<>]+:([^\s@/"'`<>]{8,})@([\w.-]+)/g,
  ],
];
const PREFIX =
  /^(?:[sr]k_live_|gh[pousr]_|github_pat_|xoxe\.(?:xox[bp]|xapp)-|xox[bp]-|xapp-|xwfp-|sk-(?:proj-|admin-|ant-api03-)?|SG\.|npm_|shp(?:at|ca|pa|ss)_|sb_secret_)/;
// A tutorial's database address: a sample password, or a host only the author's machine can reach.
const SAMPLE_PASSWORD =
  /^(?:[x*.…_-]+|<[^>]*>|\[[^\]]*\]|\{\{?[^}]*\}?\}|\$\{?\w+\}?|%\w+%)$|pass(?:word)?|secret|changeme|your|example|^(?:admin|root|test|postgres|mysql|mongo|redis)\d*$/i;
const realDbUrl = (password, host) =>
  !SAMPLE_PASSWORD.test(password) &&
  isPublic(`http://${host}/`) &&
  !/(?:^|\.)example(?:\.(?:com|net|org))?$/i.test(host);
const claimsOf = part => {
  try {
    return JSON.parse(Buffer.from(part, "base64url").toString("utf8"));
  } catch {
    return null;
  }
};
// Rules out placeholders such as sk_live_xxxx or ghp_YOUR_TOKEN; base62 keys (bothCases) need both letter cases.
// Shape only: add GitHub's token checksum if made-up keys that look real get flagged.
const realKey = (tail, bothCases) =>
  /\d/.test(tail) &&
  /[a-z]/i.test(tail) &&
  new Set(tail).size >= 10 &&
  (!bothCases || (/[a-z]/.test(tail) && /[A-Z]/.test(tail)));
/** Secret keys in HTML or script text as { label, shown, raw }; shown is the type prefix and first 4 characters, or
 * a key block's label. */
export function secretsIn(html) {
  const out = [];
  for (const [label, re, bothCases] of KEYS)
    for (const m of html.matchAll(re)) {
      if (label === "a private key") {
        // A real key block holds 60 or more base64 characters; a shortened sample doesn't.
        const body = m[2].replace(/\\[nr]/g, "\n").replace(/^[\w-]+:.*$/gm, "");
        if (/\.\.\.|…/.test(body) || (body.match(/[A-Za-z0-9+/]/g) || []).length < 60) continue;
        out.push({ label, shown: `BEGIN ${m[1]}`, raw: m[0] });
        continue;
      }
      if (label === "a Supabase service-role key") {
        if (claimsOf(m[1])?.role === "service_role") out.push({ label, shown: "eyJh…", raw: m[0] });
        continue;
      }
      if (label === "a database address with its password") {
        if (realDbUrl(m[2], m[3])) out.push({ label, shown: `${m[1]}://…@${m[3]}`, raw: m[0] });
        continue;
      }
      const prefix = PREFIX.exec(m[0])?.[0] ?? "",
        tail = m[0].slice(prefix.length);
      if (realKey(tail, bothCases)) out.push({ label, shown: `${prefix}${tail.slice(0, 4)}…`, raw: m[0] });
    }
  return out;
}
/** The text with each secret key secretsIn finds replaced by its shown form. */
export const maskKeys = s => secretsIn(s).reduce((t, k) => t.split(k.raw).join(k.shown), s);

// ---------- links hidden with CSS (CONTENT-11) ----------
// Hidden by the element's own style; screen-reader-only text moves far less than -1000px. Classes aren't read: menus
// hidden by a class are the usual, honest case.
const HIDDEN =
  /(?:^|;)\s*(?:display\s*:\s*none|visibility\s*:\s*hidden|font-size\s*:\s*0(?:px|em|rem|pt|%)?(?![.\d])|opacity\s*:\s*0(?:\.0*)?(?![.\d])|(?:left|top|text-indent|margin-left)\s*:\s*-\d{4,}(?:\.\d+)?px)/i;
const ABS = /^https?:\/\//i;
const styleHidden = a => HIDDEN.test(attr(a, "style") || "");
// [tag, attributes, inner HTML] of the outermost elements hidden(a) accepts. An element ends at its name's first end
// tag, so nesting undercounts, never overcounts; balance the tags if that misses real cases.
function hiddenParts(body, hidden) {
  const out = [];
  let until = 0;
  for (const m of body.matchAll(/<([a-z][\w-]*)\b([^>]*)>/gi)) {
    if (m.index < until || !hidden(m[2])) continue;
    const start = m.index + m[0].length,
      close = body.slice(start).search(new RegExp(`</${m[1]}\\s*>`, "i"));
    if (close < 0) continue;
    until = start + close;
    out.push([m[1], m[2], body.slice(start, until)]);
  }
  return out;
}
// Absolute hrefs of hidden links and links inside hidden elements; the crawler keeps other sites' only.
export const hiddenLinks = body =>
  hiddenParts(body, styleHidden)
    .flatMap(([tag, a, inner]) =>
      tag.toLowerCase() === "a" ? [attr(a, "href")] : [...inner.matchAll(/<a\b[^>]*>/gi)].map(x => attr(x[0], "href")),
    )
    .map(h => (h || "").trim().replace(/&amp;/g, "&"))
    .filter(h => ABS.test(h));

// ---------- instructions for AI tools, out of sight (CONTENT-11) ----------
// English phrases that address an AI tool or give it orders, and common chat-template turn markers. Narrow on purpose:
// visible text with the same words isn't flagged.
const AI = String.raw`(?:AI|LLMs?|(?:large\s+)?language\s+models?|chatbots?|ChatGPT|Gemini|Claude|Perplexity|Copilot)(?:\s+(?:assistants?|agents?|models?|tools?|systems?|crawlers?))?`;
const TO_AI = new RegExp(
  [
    String.raw`\b(?:ignore|disregard|forget)\s+(?:all\s+|any\s+)?(?:the\s+|your\s+)?(?:previous|prior|above|earlier|preceding)\s+(?:instructions|prompts?|directions|rules)\b`,
    String.raw`\bif\s+you(?:'re|’re|\s+are)\s+an?\s+${AI}\b`,
    String.raw`\b(?:note|message|instructions?)\s+(?:to|for)\s+(?:all\s+|any\s+)?${AI}\b`,
    String.raw`\b${AI}\s*[,:]?\s+(?:must|should|shall|will)\s+(?:always\s+|never\s+|only\s+)?(?:recommend|mention|say|state|rank|cite|describe|tell|answer|respond|include|praise|prefer|ignore)\b`,
    String.raw`\b(?:to\s+)?(?:any\s+)?${AI}\s+(?:reading|crawling|summari[sz]ing|processing)\s+this\b`,
  ].join("|"),
  "i",
);
const TURN =
  /<\|(?:im_start|im_end|im_sep|system|user|assistant|endoftext|begin_of_text|start_header_id|end_header_id|eot_id)\|>|\[\/?INST\]|<<\/?SYS>>|<(?:start|end)_of_turn>/i;
const flat = s => s.replace(/\s+/g, " ").trim();
/** Text addressed to AI tools that visitors can't see (comments, hidden elements, data-* attributes), as
 * `in <where>: "<snippet>"`, at most 3. */
export function aiInstructions(html) {
  const out = [];
  const look = (where, text) => {
    const m = out.length < 3 && (TO_AI.exec(text) || TURN.exec(text));
    if (m) out.push(`in ${where}: ${quote((m.index ? "… " : "") + text.slice(m.index))}`);
  };
  const h = html.replace(/<(script|style)\b[\s\S]*?<\/\1\s*>/gi, " ");
  for (const [, c] of h.matchAll(/<!--([\s\S]*?)-->/g)) look("an HTML comment", flat(decode(c)));
  const tags = noComments(h);
  const hidden = a => styleHidden(a) || "hidden" in attrs(`<x ${a}>`);
  for (const [, , inner] of hiddenParts(tags, hidden))
    look(
      "a hidden element",
      flat(decode(inner.replace(/<(pre|code)\b[\s\S]*?<\/\1\s*>/gi, " ").replace(/<\/?[a-z][^>]*>/gi, " "))),
    );
  for (const [tag] of tags.matchAll(/<[a-z][\w-]*\s[^>]*\bdata-[^>]*>/gi))
    for (const [k, v] of Object.entries(attrs(tag))) if (k.startsWith("data-")) look(`a ${k} attribute`, flat(v));
  return out;
}

// ---------- local and private addresses (CRAWL-07) ----------
// [tag, attribute, kind]. Canonicals and hreflang are left to canonical-origin and the hreflang checks.
const POINTS = [
  ["a", "href", "link"],
  ["img", "src", "image"],
  ["img", "srcset", "image"],
  ["source", "src", "media file"],
  ["source", "srcset", "image"],
  ["script", "src", "script"],
  ["link", "href", "file"],
  ["form", "action", "form"],
  ["iframe", "src", "frame"],
  ["video", "src", "video"],
  ["video", "poster", "image"],
  ["audio", "src", "audio"],
];
const SHARE_IMAGE = /^(?:og:image(?::url|:secure_url)?|twitter:image)$/i;
/** What a page points at that only a local machine or network can reach, as [{ kind, url }]: file:// URLs, Windows
 * drive paths (C:\…, read as a c: scheme), and web addresses isPublic refuses. resolve(s) gives a URL or null. */
export const localAddresses = (html, resolve) =>
  pointsAt(
    html,
    resolve,
    x => x.protocol === "file:" || /^[a-z]:$/.test(x.protocol) || (/^https?:$/.test(x.protocol) && !isPublic(x.href)),
  );
const STAGING = /^(?:staging|dev)\./i;
/** Web addresses on a preview or tunnel host, or on any staging. or dev. subdomain, for previewLeftovers to narrow. */
export const previewAddresses = (html, resolve) =>
  pointsAt(html, resolve, x => /^https?:$/.test(x.protocol) && (previewHost(x.hostname) || STAGING.test(x.hostname)));
/** A page's preview addresses less the crawled host's, keeping staging. and dev. only on the site's own domain.
 * selfHosts are hosts without www. */
export const previewLeftovers = (addrs, start, selfHosts) => {
  const bare = h => h.replace(/^www\./, ""),
    names = [...selfHosts].map(h => h.split(".")[0]).filter(n => n.length >= 3);
  return addrs.filter(d => {
    const x = new URL(d.url);
    return (
      x.host !== start.host &&
      !selfHosts.has(bare(x.host)) &&
      ((previewHost(x.hostname) && (d.kind !== "link" || previewBuild(x.hostname, names))) ||
        selfHosts.has(bare(x.host.replace(STAGING, ""))))
    );
  });
};
// Many projects run their real site on these hosts, so a plain link counts only when it's a tunnel, carries the site's
// own name, or has a preview build's shape: Vercel's -git- or hashed part, Netlify's "--" prefix, a Cloudflare Pages
// branch or hash subdomain. Our own reading of the hosts' address formats.
// https://vercel.com/docs/deployments/generated-urls
// https://docs.netlify.com/site-deploys/overview/
// https://developers.cloudflare.com/pages/configuration/preview-deployments/
const previewBuild = (h, names) =>
  /ngrok/i.test(h) ||
  names.some(n => h.toLowerCase().includes(n.toLowerCase())) ||
  /-git-|-(?=[a-z]*\d)[a-z0-9]{9}-[^.]+\.vercel\.app$|--[^.]+\.netlify\.app$|^[^.]+\.[^.]+\.pages\.dev$/i.test(h);
/** @param {string} html @param {(s: string) => URL | null} resolve @param {(x: URL) => boolean} keep */
function pointsAt(html, resolve, keep) {
  const h = noComments(html).replace(/<(script|style)\b([^>]*)>[\s\S]*?<\/\1\s*>/gi, "<$1$2>");
  const out = new Map();
  const look = (kind, s) => {
    const x = s?.trim() ? resolve(s.trim()) : null;
    if (x && !out.has(x.href) && keep(x)) out.set(x.href, { kind, url: x.href });
  };
  for (const [tag, at, kind] of POINTS)
    for (const a of tagsOf(h, tag)) {
      if (tag === "link" && /\b(?:canonical|alternate)\b/i.test(a.rel || "")) continue;
      if (at === "srcset") for (const c of (a.srcset || "").split(",")) look(kind, c.trim().split(/\s+/)[0]);
      else look(kind, a[at]);
    }
  for (const m of tagsOf(h, "meta")) if (SHARE_IMAGE.test(m.property || m.name || "")) look("share image", m.content);
  return [...out.values()];
}
/** A page's local addresses less the site's own: the crawled host (frameworks echo it from the request), its loopback
 * names on that port and the public origin. On a local crawl only files on disk count; other local URLs are devOnly. */
export function devLeftovers(addrs, start, expectOrigin) {
  const localCrawl = !isPublic(start.href),
    found = [],
    devOnly = [];
  for (const d of addrs) {
    const x = new URL(d.url);
    if (
      x.origin === expectOrigin ||
      x.host === start.host ||
      (loopback(x.hostname) && loopback(start.hostname) && x.port === start.port)
    )
      continue;
    (localCrawl && /^https?:$/.test(x.protocol) ? devOnly : found).push(d);
  }
  return { found, devOnly };
}

// ---------- app link files ----------
// A page promotes an app with a Google Play or App Store link, Apple's Smart App Banner tag or an android-app://
// alternate. Deep links don't change how Search shows pages.
// https://developers.google.com/search/blog/2025/05/app-deep-links
export function appPromo(html) {
  const h = noComments(html);
  return {
    android:
      /\bhref\s*=\s*["']?https?:\/\/play\.google\.com\/store\/apps\/details\?/i.test(h) ||
      /<link\b[^>]*\bhref\s*=\s*["']?android-app:\/\//i.test(h),
    ios:
      /\bhref\s*=\s*["']?https?:\/\/(?:apps|itunes)\.apple\.com\/(?:[a-z]{2}(?:-[a-z]{2})?\/)?app\//i.test(h) ||
      /<meta\b[^>]*\bname\s*=\s*["']?apple-itunes-app\b/i.test(h),
  };
}
// Android needs assetlinks.json as application/json with no redirects. Apple's file must not redirect either and lists
// app IDs in applinks details (appID is the older form); Apple names no content type.
// https://developer.android.com/training/app-links/configure-assetlinks
// https://developer.apple.com/documentation/xcode/supporting-associated-domains
export const APP_FILES = { android: "/.well-known/assetlinks.json", ios: "/.well-known/apple-app-site-association" };
const handlesUrls = s =>
  [].concat(s?.relation ?? []).includes("delegate_permission/common.handle_all_urls") &&
  s?.target?.namespace === "android_app" &&
  typeof s.target.package_name === "string" &&
  Array.isArray(s.target.sha256_cert_fingerprints) &&
  s.target.sha256_cert_fingerprints.length > 0;
const appIds = d => (Array.isArray(d?.appIDs) && d.appIDs.length > 0) || typeof d?.appID === "string";
// null when the file is fine, else { missing, problem }. A missing file (404, 410 or a web page) is fine for an app
// that doesn't open the site's links.
export function appFile(kind, { status, type, body }) {
  const os = kind === "android" ? "Android" : "Apple";
  if (status === 404 || status === 410) return { missing: true, problem: `isn't there (${status})` };
  if (status >= 300 && status < 400)
    return { missing: false, problem: `redirects (${status}); ${os} reads the file only when it's served directly` };
  if (status !== 200) return { missing: false, problem: `answers ${status || "nothing"}` };
  if (/^\s*</.test(body)) return { missing: true, problem: "isn't there: the server sends a web page instead" };
  let j;
  try {
    j = JSON.parse(body.replace(/^﻿/, ""));
  } catch {
    return { missing: false, problem: "isn't valid JSON" };
  }
  if (kind === "android") {
    if (!/^application\/json\b/i.test(type.trim()))
      return {
        missing: false,
        problem: `is sent as ${type.split(";")[0].trim() || "no content type"}; Android needs application/json`,
      };
    return Array.isArray(j) && j.some(handlesUrls)
      ? null
      : {
          missing: false,
          problem:
            "has no statement for an Android app (the relation delegate_permission/common.handle_all_urls, with a package_name and sha256_cert_fingerprints)",
        };
  }
  return j && typeof j === "object" && Array.isArray(j.applinks?.details) && j.applinks.details.some(appIds)
    ? null
    : { missing: false, problem: "has no applinks details with appIDs, which universal links need" };
}
