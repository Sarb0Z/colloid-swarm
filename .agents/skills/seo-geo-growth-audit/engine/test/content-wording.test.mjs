import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { serve } from "./serve.mjs";
import { SCRIPTS, node, tmp } from "./helpers.mjs";
import { CHECKS, RULES } from "../skills/seo-supervisor/scripts/crawl/catalog.mjs";
import { cutMidWord, dateProblems, pageDates, yearAhead } from "../skills/seo-supervisor/scripts/checks/content.mjs";
import { norm } from "../skills/seo-supervisor/scripts/lib/html.mjs";

async function crawlPages(pages) {
  const dir = tmp(),
    out = join(tmp(), "crawl.json");
  const links = Object.keys(pages)
    .map(p => `<a href="${p}">${p}</a>`)
    .join(" ");
  for (const [p, html] of Object.entries(pages)) {
    mkdirSync(join(dir, p), { recursive: true });
    writeFileSync(join(dir, p, "index.html"), html.replace("</main>", `</main><nav>${links}</nav>`));
  }
  writeFileSync(join(dir, "robots.txt"), "User-agent: *\nAllow: /\n");
  const site = await serve(dir);
  try {
    await node([
      join(SCRIPTS, "seo-crawl.mjs"),
      "--url",
      site.url,
      "--site-origin",
      "https://site.example",
      "--out",
      out,
    ]);
  } finally {
    await site.close();
  }
  return JSON.parse(readFileSync(out, "utf8"));
}
const COPY = "Our engineers fix leaks, radiators and hot water faults across the city every day of the week. ".repeat(
  3,
);
const doc = ({ title, h1 = title, desc = "", lang = "en", body = "", head = "" }) =>
  `<!doctype html><html lang="${lang}"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>${title}</title>${desc ? `<meta name="description" content="${desc}">` : ""}${head}</head><body><main><h1>${h1}</h1><p>${COPY}</p>${body}</main></body></html>`;
const evidenceOf = (r, check) =>
  Object.fromEntries(
    (r.findings.find(f => f.check === check)?.evidence || []).map(e => [new URL(e.url).pathname, e.detail]),
  );

async function scan(recs) {
  const dir = tmp(),
    out = join(dir, "scan.json");
  writeFileSync(join(dir, "c.json"), JSON.stringify(recs));
  await node([
    join(SCRIPTS, "content-scan.mjs"),
    ...["--in", join(dir, "c.json"), "--id", "slug", "--url", "/{slug}/", "--title", "title", "--desc", "description"],
    ...["--out", out],
  ]);
  return JSON.parse(readFileSync(out, "utf8"));
}

// ---------- length rules ----------
const EN_DESC =
  "Same-day boiler repair in Leeds for gas and oil boilers, with a 12-month guarantee on parts and labour and a fixed price.";
test("desc-length measures width, so 70 Chinese characters fit and 90 don't; its range is labelled our own", async () => {
  const r = await crawlPages({
    "/": doc({ title: "Boiler repairs in Leeds", desc: EN_DESC }),
    "/zh/": doc({ title: "北京管道维修服务中心专业团队", lang: "zh", desc: "管".repeat(70) }),
    "/zh-long/": doc({ title: "北京管道维修服务中心专业团队", lang: "zh", desc: "管".repeat(90) }),
  });
  assert.deepEqual(evidenceOf(r, "desc-length"), {
    "/zh-long/": "90 characters, about as wide as 180 Latin ones",
  });
  const f = r.findings.find(x => x.check === "desc-length");
  assert.equal(f.severity, "low");
  assert.match(f.why, /no length limit/);
  assert.match(f.why, /our own/);
});

test("META-02's title no longer promises a length, and desc-length says Google sets none", () => {
  assert.equal(RULES["META-02"][0], "Every indexable page has a unique meta description");
  assert.match(CHECKS["desc-length"][2](2), /^2 description\(s\) are outside 120–160 characters/);
  assert.match(CHECKS["desc-length"][3], /our own/);
});

test("content-scan: title-length is low and labelled ours, and descriptions are measured by width", async () => {
  const s = await scan([
    { slug: "ok", title: "Boiler repair in Leeds", description: EN_DESC },
    {
      slug: "long",
      title: "Boiler repair, servicing and installation in Leeds, Bradford and York",
      description: EN_DESC,
    },
    { slug: "zh", title: "北京管道维修服务中心专业团队", description: "管".repeat(70) },
  ]);
  const t = s.findings.find(f => f.check === "title-length");
  assert.equal(t.severity, "low");
  assert.match(t.why, /no length limit/);
  assert.match(t.why, /our own/);
  assert.deepEqual(
    t.evidence.map(e => e.url),
    ["/long/"],
  );
  assert.equal(
    s.findings.find(f => f.check === "desc-length"),
    undefined,
    "70 Chinese characters are as wide as 140 Latin ones",
  );
});

// ---------- a year the page doesn't live up to, cut titles and descriptions, dates out of order ----------
const Y = new Date().getUTCFullYear();
const article = dates => ({ "@type": "BlogPosting", headline: "A post", ...dates });
const ld = x =>
  `<script type="application/ld+json">${JSON.stringify({ "@context": "https://schema.org", ...x })}</script>`;

test("yearAhead: a title or H1 year past the page's newest date, with three months' grace before that year", () => {
  const now = Date.parse(`${Y}-06-15T12:00:00Z`),
    on = d => ({ time: Date.parse(d), date: d, from: "dateModified" });
  assert.equal(
    yearAhead([`Best boilers for ${Y}`, "Best boilers"], on(`${Y - 2}-03-01`), now),
    `“Best boilers for ${Y}” names ${Y}; the page's newest date is ${Y - 2}-03-01, from dateModified`,
  );
  assert.equal(
    yearAhead(["Best boilers", `Boiler prices in ${Y}`], on(`${Y - 1}-09-30`), now),
    `“Boiler prices in ${Y}” names ${Y}; the page's newest date is ${Y - 1}-09-30, from dateModified`,
    "the H1 counts too",
  );
  for (const [why, texts, newest] of [
    ["written in the autumn before", [`Best boilers for ${Y}`], on(`${Y - 1}-10-01`)],
    ["a past year", ["Plumbers in Leeds since 2010"], on(`${Y - 3}-01-01`)],
    ["no date on the page", [`Best boilers for ${Y}`], null],
    ["too far ahead to be a freshness claim", [`The ${Y + 4} World Cup`], on(`${Y - 1}-01-01`)],
    ["a price, not a year", ["Boilers fitted from £2025"], on(`${Y - 3}-01-01`)],
  ])
    assert.equal(yearAhead(texts, newest, now), null, why);
});

test("cutMidWord: only a cut that the page's own text carries on from, straight after a letter", () => {
  const text = norm("We find hidden leaks behind walls and under floors with thermal cameras. Coming soon to York.");
  assert.equal(cutMidWord("We find hidden leaks behind walls and under fl…", text), true);
  assert.equal(cutMidWord("We find hidden leaks behind walls and under fl...", text), true);
  for (const [why, value] of [
    ["cut between words", "We find hidden leaks behind walls and under…"],
    ["a space before the ellipsis", "We find hidden leaks behind walls and under fl …"],
    ["not on the page", "Boiler repair and servicing in Lee…"],
    ["too short to tell", "Coming so…"],
    ["no ellipsis", "We find hidden leaks behind walls and under floors"],
  ])
    assert.equal(cutMidWord(value, text), false, why);
});

test("dateProblems: dateModified before datePublished, with a day's grace", () => {
  const check = dates =>
    dateProblems(pageDates(`<body><time datetime="2026-03-01">1 March</time></body>`, [article(dates)]));
  assert.deepEqual(check({ datePublished: "2026-05-01T09:00:00Z", dateModified: "2026-03-01" }), [
    { check: "date-order", detail: "the schema's dateModified is 2026-03-01, before its datePublished 2026-05-01" },
  ]);
  assert.deepEqual(
    check({ datePublished: "2026-03-02", dateModified: "2026-03-01" }),
    [],
    "a day apart, for time zones",
  );
  assert.deepEqual(check({ datePublished: "2026-03-01", dateModified: "2026-05-01" }), []);
});

test("crawler: a year the page doesn't live up to, a title and a description cut mid-word, and dates out of order, each low", async () => {
  const r = await crawlPages({
    "/": doc({ title: "Boiler repairs in Leeds", desc: EN_DESC }),
    "/best-boilers/": doc({
      title: `The best boilers for ${Y}`,
      desc: EN_DESC,
      head: ld(article({ datePublished: `${Y - 2}-02-01`, dateModified: `${Y - 2}-03-01` })),
      body: `<p>Updated 1 March ${Y - 2}</p>`,
    }),
    "/leaks/": doc({
      title: "Leak detection with thermal cameras and acoustic sen…",
      h1: "Leak detection with thermal cameras and acoustic sensors",
      desc: "We find hidden leaks behind walls and under fl…",
      body: "<p>We find hidden leaks behind walls and under floors with thermal cameras and acoustic sensors.</p>",
    }),
    "/news/": doc({
      title: "Our new branch in York is open",
      desc: EN_DESC,
      head: ld(article({ datePublished: "2026-05-01", dateModified: "2026-03-01" })),
      body: "<p>Published 1 May 2026</p>",
    }),
  });
  assert.deepEqual(evidenceOf(r, "title-year-ahead"), {
    "/best-boilers/": `“The best boilers for ${Y}” names ${Y}; the page's newest date is ${Y - 2}-03-01, from dateModified`,
  });
  assert.deepEqual(evidenceOf(r, "title-cut"), {
    "/leaks/": "“Leak detection with thermal cameras and acoustic sen…”",
  });
  assert.deepEqual(evidenceOf(r, "desc-cut"), { "/leaks/": "“We find hidden leaks behind walls and under fl…”" });
  assert.deepEqual(Object.keys(evidenceOf(r, "date-order")), ["/news/"]);
  for (const [check, rule] of [
    ["title-year-ahead", "CONTENT-12"],
    ["title-cut", "META-01"],
    ["desc-cut", "META-02"],
    ["date-order", "CONTENT-12"],
  ]) {
    const f = r.findings.find(x => x.check === check);
    assert.deepEqual([f.rule, f.severity], [rule, "low"], check);
  }
});

test("every check's fix opens with a concrete step, never a vague verb like improve, optimise, consider or review", () => {
  // A step that says "improve" or "review" is unfinished until it names the thing to change (report-format.md).
  const VAGUE = /^(improve|optimi[sz]e|consider|ensure|make sure|review|enhance|look at)\b/i;
  const vague = Object.entries(CHECKS)
    .filter(([, v]) => VAGUE.test(String(v[4] ?? "").trim()))
    .map(([k]) => k);
  assert.ok(Object.keys(CHECKS).length > 300, "every module's checks are in the catalog");
  assert.deepEqual(vague, []);
});
