// @ts-check
// Sample pages re-fetched as Googlebot and AI bots against a phone visitor, and in two languages against each other.
import { readLight } from "../crawl/page.mjs";
import { devServer, urlOr } from "../crawl/fetch.mjs";
import { sleep } from "./crawl.mjs";
import { sampleUrls } from "./speed.mjs";
import { BOTS } from "./agents.mjs";
import { challengeOf } from "./challenge.mjs";
export { challengeOf, blockOf } from "./challenge.mjs";

// ---------- what Googlebot gets ----------
// Google's smartphone Googlebot, with a current Chrome version.
// https://developers.google.com/search/docs/crawling-indexing/google-common-crawlers
const GOOGLEBOT_UA =
  "Mozilla/5.0 (Linux; Android 6.0.1; Nexus 5X Build/MMB29P) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/157.0.8103.79 Mobile Safari/537.36 (compatible; Googlebot/2.1; +http://www.google.com/bot.html)";
// The same phone without the Googlebot token, so a site that serves phones differently serves both alike.
const PHONE_UA = GOOGLEBOT_UA.replace(/ \(compatible; Googlebot.*$/, "");
// A response as a page, or null when it isn't HTML, with the sitemap's hreflang alternates merged in as analyze()
// does. page is analyze()'s context (crawl/page.mjs).
export const readPage = (r, page) => {
  if (!(r.status === 200 && /html/.test(r.ct) && r.body)) return null;
  const p = readLight(r.body, r.finalUrl, r.headers);
  return { ...p, hreflang: [...p.hreflang, ...page.sitemapHreflang(r.finalUrl)] };
};
const noindex = p => p.robots.includes("noindex"),
  canonOf = p => p.canonical ?? "none";
// Cloudflare's JS detections load the challenge-platform script on real pages too.
const challenged = r => !!challengeOf(r);
// A 429 or 5xx is asked once more a second later, so a rate limit or flaky backend hitting one side isn't judged.
const busy = r => r.status === 429 || r.status >= 500;
// Local cut-offs.
const muchShorter = (b, v) => v.words >= 50 && b.words < v.words / 2;

// Runs last, since a firewall may ban the address that sent a fake Googlebot. Only the crawled site is asked.
// botSample is the home page and up to 9 sample pages (sampleUrls). Returns how many pages were compared.
export async function compareGooglebot(site, { page, botSample }) {
  const { add, start: START, conc: CONC, follow } = site;
  const pageOf = r => readPage(r, page),
    askAgain = async (u, ua) => {
      await sleep(1000);
      return follow(u, ua);
    };
  // A local build has no CDN or firewall in front, so a refusal there is the app's own (prerender middleware, bot
  // detection). CDN and firewall rules only show when a staging or live server is crawled.
  const NO_FIREWALL = devServer(START);
  let botCompared = 0;
  for (let i = 0; i < botSample.length; i += CONC)
    await Promise.all(
      botSample.slice(i, i + CONC).map(async u => {
        let [vr, gr] = await Promise.all([follow(u, PHONE_UA), follow(u, GOOGLEBOT_UA)]);
        if (busy(vr)) vr = await askAgain(u, PHONE_UA);
        const v = pageOf(vr),
          at = vr.finalUrl;
        if (!v) return; // the visitor didn't get the page either: nothing to compare
        if (busy(gr)) gr = await askAgain(u, GOOGLEBOT_UA);
        const g = pageOf(gr),
          challenge = challenged(gr) && !challenged(vr);
        botCompared++;
        const got = `Googlebot got ${challenge ? `a bot challenge (${gr.status})` : gr.status || `no answer (${gr.error})`}, a visitor 200`;
        // IP-verifying firewalls drop a fake Googlebot's connection (nginx 444), so no answer is the firewall's.
        if ((challenge || [403, 429, 503].includes(gr.status) || gr.status === 0) && !NO_FIREWALL)
          return add("googlebot-firewall", at, got);
        if (gr.status >= 400 || gr.status === 0 || challenge) return add("googlebot-blocked", at, got);
        if (g && noindex(g) && !noindex(v))
          return add("googlebot-blocked", at, "Googlebot gets a noindex that a visitor doesn't");
        const diffs = !g
          ? [`Googlebot got ${gr.status} ${gr.ct || "with no content type"} instead of the page`]
          : [
              gr.finalUrl !== at && `Googlebot is sent to ${gr.finalUrl}`,
              noindex(v) && !noindex(g) && "only a visitor gets noindex",
              canonOf(g) !== canonOf(v) && `canonical: ${canonOf(v)} → ${canonOf(g)}`,
              (g.title ?? "") !== (v.title ?? "") && `title: “${v.title ?? "none"}” → “${g.title ?? "none"}”`,
              muchShorter(g, v) && `${g.words} words for Googlebot, ${v.words} for a visitor`,
            ].filter(Boolean);
        if (diffs.length) add("googlebot-differs", at, diffs.join("; "));
      }),
    );
  return botCompared;
}

// Up to 3 hreflang pages asked again in two of their languages: Google advises against redirecting by a guessed
// language, and Googlebot sends no Accept-Language. x-default is left out, as Google lets it auto-redirect.
// https://developers.google.com/search/docs/specialty/international/managing-multi-regional-sites
// https://developers.google.com/search/docs/specialty/international/locale-adaptive-pages
// https://developers.google.com/search/docs/specialty/international/localized-versions
export async function compareLanguages(site, { page }) {
  const { add, pages, home, htmlPages, follow, conc: CONC, toCrawl, samePath } = site;
  const pageOf = r => readPage(r, page),
    ask = async (u, lang) => {
      const r = await follow(u, undefined, 10, lang);
      if (!busy(r)) return r;
      await sleep(1000);
      return follow(u, undefined, 10, lang);
    };
  const versions = [home, ...htmlPages].filter(
    p =>
      p?.html &&
      p.hreflang.some(h => h.lang.toLowerCase() !== "x-default") &&
      !p.hreflang.some(h => {
        const x = h.lang.toLowerCase() === "x-default" && urlOr(h.href, p.finalUrl);
        return x && samePath(toCrawl(x.href), p.url);
      }),
  );
  const sample = sampleUrls([...new Set(versions.map(p => p.url))], 3);
  for (let i = 0; i < sample.length; i += CONC)
    await Promise.all(
      sample.slice(i, i + CONC).map(async u => {
        const codes = [...new Set(pages.get(u).hreflang.map(h => h.lang.toLowerCase()))].filter(c => c !== "x-default");
        const [a] = codes,
          b = codes.find(c => c.split("-")[0] !== a.split("-")[0]) ?? codes[1];
        if (!b) return;
        const [ra, rb] = await Promise.all([ask(u, a), ask(u, b)]);
        if ([ra, rb].some(r => r.status === 0 || r.status >= 400)) return;
        if (ra.finalUrl !== rb.finalUrl)
          return add(
            "lang-redirect",
            u,
            `asked in ${a} it ${ra.finalUrl === u ? "stays on" : "goes to"} ${ra.finalUrl}, asked in ${b} it ${rb.finalUrl === u ? "stays on" : "goes to"} ${rb.finalUrl}`,
          );
        const [pa, pb] = [pageOf(ra), pageOf(rb)];
        if (pa && pb && (pa.lang !== pb.lang || pa.title !== pb.title))
          add(
            "lang-redirect",
            u,
            `the same address answers in another language: “${pa.title ?? "no title"}” (lang ${pa.lang ?? "none"}) when asked in ${a}, “${pb.title ?? "no title"}” (lang ${pb.lang ?? "none"}) in ${b}`,
          );
      }),
    );
}

// The Googlebot comparison with AI search crawlers' user agents, on the home page and up to 2 more sample pages.
// Posing as another company's crawler counts as outside contact, so it needs --outside as well as --ai-bot-probe. An
// error or challenge the visitor didn't get is a decision (MAP-06): a firewall checking the vendor's IPs is right.
export async function aiBotProbe(site, { page, botSample, aiProbe: AI_PROBE, outside: OUTSIDE }) {
  const { add, notes, extra, follow } = site;
  const pageOf = r => readPage(r, page),
    askAgain = async (u, ua) => {
      await sleep(1000);
      return follow(u, ua);
    };
  // User agents as the vendors publish them; Anthropic names only tokens, so its strings are built around them.
  // https://developers.openai.com/api/docs/bots
  // https://docs.perplexity.ai/guides/bots
  // https://support.claude.com/en/articles/8896518
  const AI_PROBE_UAS = Object.fromEntries(BOTS.filter(b => b.probeUa).map(b => [b.name, b.probeUa])); // data/ai-bots.json
  // Fetchers for users turned away are listed, not findings: OpenAI says robots.txt rules may not apply to them.
  const FOR_USERS = new Set(BOTS.filter(b => b.kind === "user").map(b => b.name));
  if (AI_PROBE && !OUTSIDE)
    notes.push(
      "--ai-bot-probe runs only with outside checks on (--outside) and the owner's own yes: it asks a few pages again as OAI-SearchBot, Claude-SearchBot and PerplexityBot, and as the ChatGPT-User and Claude-User fetchers. It didn't run.",
    );
  else if (AI_PROBE) {
    // Local patch P15 (FORK.md): the pages asked again as each crawler, so an audit can count its reads.
    extra.aiBotProbe = { asked: botSample.slice(0, 3) };
    await Promise.all(
      botSample.slice(0, 3).map(async u => {
        const uas = Object.entries(AI_PROBE_UAS);
        let [vr, ...brs] = await Promise.all([follow(u, PHONE_UA), ...uas.map(([, ua]) => follow(u, ua))]);
        if (busy(vr)) vr = await askAgain(u, PHONE_UA);
        const v = pageOf(vr);
        if (!v) return; // the visitor got no page either
        const got = [],
          forUsers = [];
        let fightMode = false;
        for (let [i, br] of brs.entries()) {
          if (busy(br)) br = await askAgain(u, uas[i][1]);
          // A 402 is Cloudflare's pay per crawl asking for payment, priced in crawler-price: paid access, not a refusal.
          // https://developers.cloudflare.com/ai-crawl-control/features/pay-per-crawl/use-pay-per-crawl-as-ai-owner/crawl-pages/
          if (br.status === 402) {
            const price = br.headers.get("crawler-price");
            (extra.aiBotPaid ??= []).push({
              url: vr.finalUrl,
              bot: uas[i][0],
              ...(price ? { price: price.slice(0, 100) } : {}),
            });
            continue;
          }
          // A Cloudflare challenge points to Bot Fight Mode, which custom firewall rules can't skip (sources at
          // ai-bot-refused in agents.mjs).
          const challenge = challenged(br) && !challenged(vr),
            cf =
              challenge &&
              (/^challenge$/i.test(br.headers.get("cf-mitigated") || "") ||
                /\/cdn-cgi\/challenge-platform\//.test(br.body || ""));
          const user = FOR_USERS.has(uas[i][0]),
            list = user ? forUsers : got;
          fightMode ||= cf && !user;
          const b = pageOf(br);
          if (challenge || br.status >= 400 || br.status === 0)
            list.push(
              `${uas[i][0]} got ${challenge ? `a ${cf ? "Cloudflare " : ""}bot challenge (${br.status})` : br.status || `no answer (${br.error})`}`,
            );
          else if (b && (b.title ?? "") !== (v.title ?? "") && muchShorter(b, v))
            list.push(
              `${uas[i][0]} got another title and under half the words (200: “${b.title ?? "no title"}”, ${b.words} words against ${v.words})`,
            );
        }
        if (got.length)
          add(
            "ai-bot-refused",
            vr.finalUrl,
            `${got.join("; ")}, a visitor 200${fightMode ? ". Cloudflare's Bot Fight Mode is a likely cause: custom firewall rules can't make an exception to it" : ""}`,
          );
        if (forUsers.length)
          (extra.aiUserRefused ??= []).push({ url: vr.finalUrl, detail: `${forUsers.join("; ")}, a visitor 200` });
      }),
    );
  }
}
