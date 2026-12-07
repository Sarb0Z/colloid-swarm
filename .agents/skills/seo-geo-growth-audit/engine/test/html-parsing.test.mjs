// @ts-check
import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { serve } from "./serve.mjs";
import { SCRIPTS, node, tmp } from "./helpers.mjs";
import { attrs, decode, refreshOf } from "../skills/seo-supervisor/scripts/lib/html.mjs";
import { analyze, readLight } from "../skills/seo-supervisor/scripts/crawl/page.mjs";
import { CHECKS } from "../skills/seo-supervisor/scripts/crawl/catalog.mjs";
import { readPage } from "../skills/seo-supervisor/scripts/checks/bots.mjs";
import { trustFeatures } from "../skills/seo-supervisor/scripts/checks/trust.mjs";
import { agentFeatures } from "../skills/seo-supervisor/scripts/checks/agents.mjs";
import { hintsOf } from "../skills/seo-supervisor/scripts/checks/media.mjs";
import { identityDrift, lateHead, ugcLinks } from "../skills/seo-supervisor/scripts/checks/page.mjs";

const ctx = {
  start: new URL("https://site.example/"),
  startOrigin: "https://site.example",
  banned: null,
  verify: null,
  toCrawl: u => u,
  sitemapHreflang: () => [],
};
const read = (html, url = "https://site.example/pricing/", headers = {}) =>
  analyze(url, html, new Headers({ "content-type": "text/html", ...headers }), null, ctx);
const page = (head, body = "") =>
  `<!doctype html><html lang="en"><head><meta charset="utf-8">${head}</head><body>${body}</body></html>`;

test("decode: numeric references, and the named ones titles use (HTML's named character references)", () => {
  assert.equal(
    decode("Pricing &ndash; Acme &mdash; it&rsquo;s &hellip; &copy; 2026 &trade;"),
    "Pricing – Acme — it’s … © 2026 ™",
  );
  assert.equal(
    decode("&Eacute;t&eacute; &agrave; Z&uuml;rich, &euro;5 &amp; &AMP; &lt;&gt; &quot;&apos;"),
    "Été à Zürich, €5 & & <> \"'",
    "names are case-sensitive; &AMP; is one too",
  );
  assert.equal(decode("&#8211; &#x2014; &#X41;"), "– — A");
  assert.equal(decode("a&nbsp;b"), "a b", "&nbsp; reads as a plain space");
  assert.equal(
    decode("&#x110000; &#99999999; &nosuch; & ;"),
    "&#x110000; &#99999999; &nosuch; & ;",
    "past U+10FFFF and unknown names stay as written, no error",
  );
});

test("a title with &ndash; is measured by its characters, not its entity text", () => {
  const rec = read(
    page(
      '<title>Pricing &ndash; Acme Plumbing &amp; Heating</title><meta name=description content="Fixed prices &mdash; no surprises">',
    ),
  );
  assert.equal(rec.title, "Pricing – Acme Plumbing & Heating");
  assert.equal(rec.title.length, 33);
  assert.equal(rec.description, "Fixed prices — no surprises");
});

test("a meta refresh's delay and target, read as browsers read the tag", () => {
  for (const [content, want] of [
    ["0;url=/about/", { delay: 0, url: "/about/" }],
    ["5; URL='https://x.example/'", { delay: 5, url: "https://x.example/" }],
    ["1.5, url=/x", { delay: 1, url: "/x" }],
    ["0 /y", { delay: 0, url: "/y" }],
    ["30", { delay: 30, url: null }],
    ["url=/z", null],
    ["", null],
  ])
    assert.deepEqual(refreshOf(content), want, content);
  const rec = read(page('<meta http-equiv="Refresh" content="3; url=/new/">'));
  assert.deepEqual([rec.refreshTo, rec.refreshDelay], ["/new/", 3]);
  const reload = read(page('<meta http-equiv="refresh" content="60">'));
  assert.deepEqual([reload.refreshTo, reload.refreshDelay], [null, null], "a reload isn't a redirect");
});

test("WordPress's shortlink is read from the head, resolved against the page", () => {
  assert.equal(read(page("<link rel='shortlink' href='/?p=12' />")).shortlink, "https://site.example/?p=12");
  assert.equal(read(page("")).shortlink, null);
  assert.equal(read(page('<link rel="shortlink">')).shortlink, null, "no href, no shortlink");
});

test("attrs: the first of two same-named attributes wins, as in browsers, and values are decoded", () => {
  assert.deepEqual(attrs('<a href="/one" HREF="/two" title="x href=/three" data-x=\'&#169;\' hidden>'), {
    href: "/one",
    title: "x href=/three",
    "data-x": "©",
    hidden: "",
  });
  assert.equal(attrs("<a constructor=yes>").constructor, "yes", "a name Object.prototype has is still read");
  assert.deepEqual(
    attrs("<a href=/blog/>"),
    { href: "/blog/" },
    "an unquoted value keeps its last slash, as in browsers",
  );
  assert.deepEqual(attrs('<img src="/a.png"/>'), { src: "/a.png" });
  assert.deepEqual(attrs("<input disabled/>"), { disabled: "" });
});

test("the page modules read attributes alike: decoded, the first one wins, a value isn't taken for an attribute", () => {
  // The trust view's links (the about page here), comment links, preload hrefs and form controls.
  const html = page(
    '<link rel="preload" as="image" href="/hero.jpg?w=1&amp;h=2">',
    `<footer><a title="x href=/nope" href="/about-us/">Who we are</a></footer>
     <div id="comments" class="comments-area"><a href="https://spam.example/?a=1&#38;b=2" href="https://other.example/">x</a></div>
     <form><input type="text" aria-label="Your&#32;name"><input type="text" title="&nbsp;"></form>`,
  );
  assert.deepEqual(trustFeatures(html, "https://site.example/").about, ["/about-us/"]);
  assert.deepEqual(ugcLinks(html), ["https://spam.example/?a=1&b=2"]);
  assert.deepEqual(hintsOf(html).preloadHrefs, ["/hero.jpg?w=1&h=2"]);
  const a = agentFeatures(html);
  assert.equal(a.controls, 2);
  assert.deepEqual(a.unnamedFields, ['<input type="text">'], "a title of only &nbsp; is no name");
});

test("readLight: the title, lang, canonical, Google's robots rules, words and hreflang, as analyze reads them", () => {
  const html = page(
    `<title>Prices &ndash; Acme</title><link rel=canonical href="/prices/"><link rel="alternate" hreflang="de" href="https://site.example/de/preise/"><meta name="googlebot" content="nofollow">`,
    `<main><h1>Prices</h1><p>Fixed prices for every repair, agreed before the work starts.</p></main><script>var x = "not words";</script>`,
  );
  const headers = {
    "x-robots-tag": "otherbot: noindex, googlebot: noarchive",
    link: '<https://site.example/fr/prix/>; rel="alternate"; hreflang="fr"',
  };
  const light = readLight(html, "https://site.example/prices/?a=1", new Headers(headers)),
    full = read(html, "https://site.example/prices/?a=1", headers);
  assert.deepEqual(light, {
    title: "Prices – Acme",
    lang: full.lang,
    canonical: "https://site.example/prices/",
    robots: ["nofollow", "noarchive"],
    words: full.words,
    hreflang: [
      { lang: "de", href: "https://site.example/de/preise/" },
      { lang: "fr", href: "https://site.example/fr/prix/" },
    ],
  });
  assert.equal(full.words, 11);
  assert.deepEqual([...full.metaRules, ...full.headerRules], light.robots);
  // readPage serves the bot comparison and hreflang on other sites; it reads only HTML pages that answered 200.
  const ctx2 = { ...ctx, sitemapHreflang: () => [{ lang: "es", href: "https://site.example/es/" }] };
  assert.deepEqual(
    readPage(
      { status: 200, ct: "text/html", body: html, finalUrl: "https://site.example/prices/", headers: new Headers() },
      ctx2,
    ).hreflang.map(h => h.lang),
    ["de", "es"],
  );
  assert.equal(
    readPage(
      { status: 404, ct: "text/html", body: html, finalUrl: "https://site.example/x/", headers: new Headers() },
      ctx2,
    ),
    null,
  );
});

test("a charset declaration that ends past the first 1,024 bytes is late, counted in bytes; one in a comment doesn't count", () => {
  const filler = n => `<script>/*${"x".repeat(n)}*/</script>`;
  const at = (html, headers) => read(html, "https://site.example/", headers).charsetLate;
  assert.equal(at(page("<title>Prices</title>")), null);
  const late = `<!doctype html><html><head>${filler(1000)}<meta charset="utf-8"><title>Prices</title></head></html>`;
  assert.deepEqual(at(late), { at: 1070, header: false });
  assert.deepEqual(at(late, { "content-type": "text/html; charset=utf-8" }), { at: 1070, header: true });
  const httpEquiv = late.replace(
    '<meta charset="utf-8">',
    '<meta http-equiv="Content-Type" content="text/html; charset=utf-8">',
  );
  assert.equal(at(httpEquiv)?.at, 1115);
  // 400 two-byte letters are 800 bytes, so the tag ends past byte 1,024 though under 1,024 characters in.
  const wide = `<!doctype html><html><head><title>${"é".repeat(400)}</title>${filler(150)}<meta charset="utf-8"></head></html>`;
  assert.deepEqual([wide.indexOf("<meta") + 22, at(wide)?.at], [635, 1035]);
  const commented = `<!doctype html><html><head><!-- <meta charset="utf-8"> -->${filler(1000)}<meta charset="utf-8"></head></html>`;
  assert.ok(at(commented)?.at > 1024, "browsers skip comments when they look for the charset");
  assert.equal(at(page(filler(2000))), null, "the first declaration is early; nothing after it counts");
  assert.deepEqual(
    [CHECKS["charset-late"].slice(0, 2), CHECKS["charset-late-has-header"].slice(0, 2)],
    [
      ["REND-09", "medium"],
      ["REND-09", "low"],
    ],
  );
});

// Google ends the head at the first element other than title, meta, link, script, style, base, noscript or template.
// https://developers.google.com/search/docs/crawling-indexing/valid-page-metadata
test("lateHead: the head ends at the first element the head can't hold, and canonical, robots and hreflang tags after it are late", () => {
  const tags =
    '<link rel="canonical" href="/x/"><meta name="robots" content="noindex"><link rel="alternate" hreflang="de" href="/de/">';
  assert.deepEqual(
    lateHead(`<html><head><title>T</title><img src="/pixel.gif">${tags}</head><body><p>x</p></body></html>`),
    ["canonical", "robots", "hreflang"],
  );
  assert.deepEqual(
    lateHead(
      `<html><head><title>T</title><iframe src="/tag"></iframe><meta name="description" content="d"></head><body></body></html>`,
    ),
    ["description"],
  );
  assert.deepEqual(
    lateHead(
      `<html><head><script>document.write("<img src=x>")</script><!-- <iframe> --><noscript><img src="/p.gif"></noscript><style>p{}</style><template><div></div></template><base href="/">${tags}</head><body></body></html>`,
    ),
    [],
    "what scripts, comments, noscript and templates hold doesn't end the head",
  );
  assert.deepEqual(
    lateHead(`<html><head><title>T</title></head><body>${tags}</body></html>`),
    ["canonical", "robots", "hreflang"],
    "after </head> too, hreflang included",
  );
  const rec = read(page(`<title>T</title><img src="/pixel.gif">${tags}`));
  assert.deepEqual(
    [rec.pageChecks.late, rec.pageChecks.lateAt],
    [["canonical", "robots", "hreflang"], '<img src="/pixel.gif">'],
    "the crawl keeps the element that ended the head",
  );
  const gtm =
    '<iframe\n  src="https://www.googletagmanager.com/ns.html?id=GTM-ABCDEFG" height="0" width="0" style="display:none;visibility:hidden">';
  assert.equal(
    read(page(`<title>T</title>${gtm}</iframe>${tags}`)).pageChecks.lateAt,
    '<iframe src="https://www.googletagmanager.com/ns.html?id=GTM-ABCDEFG" height="0…',
    "a long tag is cut to 80 characters",
  );
  assert.equal(read(page("<title>T</title>", tags)).pageChecks.lateAt, null, "a tag in the body needs no such note");
  assert.equal(
    read(`<html><head><title>T</title></head><body class="home">${tags}</body></html>`).pageChecks.lateAt,
    null,
    "nor one after a <body> with attributes",
  );
});

// The HTML parser closes the head at any character token other than tab, LF, FF, CR and space.
// https://html.spec.whatwg.org/multipage/parsing.html#parsing-main-inhead
test("lateHead: stray text in or before the head ends it too (a PHP notice, a stray character, a byte order mark)", () => {
  const tags = '<link rel="canonical" href="/x/"><meta name="robots" content="noindex">';
  const notice = "Notice: Undefined index: page in /var/www/inc/header.php on line 12";
  for (const [html, at] of [
    [`${notice}\n<!doctype html><html><head><title>T</title>${tags}</head><body></body></html>`, `"${notice}"`],
    [`<html><head><meta charset="utf-8">\uFEFF<title>T</title>${tags}</head><body></body></html>`, '"U+FEFF"'],
    [`<html><head><title>T</title>&nbsp;${tags}</head><body></body></html>`, '"&nbsp;"'],
    [`<html>x<head>${tags}</head><body></body></html>`, '"x"'],
  ]) {
    assert.ok(lateHead(html).includes("canonical"), html);
    assert.equal(read(html).pageChecks.lateAt, at, html);
  }
  assert.equal(
    read(`<html><head>${"Warning: ".repeat(20)}${tags}</head><body></body></html>`).pageChecks.lateAt,
    `"${"Warning: ".repeat(9).slice(0, 77)}…"`,
    "long text is cut",
  );
  assert.deepEqual(
    lateHead(
      `<!DOCTYPE html>\n<?xml version="1.0"?>\n<html>\n\t<head>\r\n <meta name="description" content="Fast -> cheap, 'quoted' > fine"> <!-- note --> <![if !IE]><![endif]>\n<script>var a = 1 < 2;</script><title>A & B</title>${tags}</head><body></body></html>`,
    ),
    [],
    "spaces, comments, a doctype and a > inside a quoted value don't end it",
  );
});

test("a crawl: head-tags-late names the element that ended Google's head", async () => {
  const dir = tmp(),
    out = join(tmp(), "crawl.json");
  const words = "Our engineers fix leaks, radiators and hot water faults across the city every day. ".repeat(6);
  for (const p of ["px", "bom"]) mkdirSync(join(dir, p), { recursive: true });
  writeFileSync(
    join(dir, "index.html"),
    `<!doctype html><html lang="en"><head><meta charset="utf-8"><title>Boiler repairs in Leeds</title></head><body><main><h1>Boiler repairs</h1><p>${words}</p><a href="/px/">Pixel</a> <a href="/bom/">BOM</a></main></body></html>`,
  );
  writeFileSync(
    join(dir, "px", "index.html"),
    `<!doctype html><html lang="en"><head><meta charset="utf-8"><title>Boiler servicing in Leeds</title><img src="/pixel.gif" alt=""><link rel="canonical" href="https://site.example/px/"></head><body><main><h1>Boiler servicing</h1><p>${words}</p></main></body></html>`,
  );
  writeFileSync(
    join(dir, "bom", "index.html"),
    `<!doctype html><html lang="en"><head><meta charset="utf-8">\uFEFF<title>Radiator repairs in Leeds</title><link rel="canonical" href="https://site.example/bom/"></head><body><main><h1>Radiator repairs</h1><p>${words}</p></main></body></html>`,
  );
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
  const f = JSON.parse(readFileSync(out, "utf8")).findings.find(f => f.check === "head-tags-late");
  assert.deepEqual(f?.evidence.map(e => [new URL(e.url).pathname, e.detail]).sort(), [
    [
      "/bom/",
      'in the body: title, canonical (the HTML parser ends the head at the text "U+FEFF"; inferred, as Google names only elements)',
    ],
    ["/px/", 'in the body: canonical (Google\'s head ends at <img src="/pixel.gif" alt="">)'],
  ]);
});

test("hreflang is read from the head as Google reads it: one after an <img> in the head is late, and not counted", () => {
  const de = '<link rel="alternate" hreflang="de" href="https://site.example/de/">',
    fr = '<link rel="alternate" hreflang="fr" href="https://site.example/fr/">',
    html = page(`<title>T</title>${de}<img src="/pixel.gif">${fr}`),
    rec = read(html);
  assert.deepEqual(
    rec.hreflang.map(h => h.lang),
    ["de"],
  );
  assert.deepEqual(rec.pageChecks.late, ["hreflang"]);
  assert.deepEqual(
    readLight(html, "https://site.example/pricing/").hreflang.map(h => h.lang),
    ["de"],
  );
});

test("snippet limits: the smallest max-snippet, the main text under data-nosnippet, and data-nosnippet on other elements", () => {
  const words = n => Array.from({ length: n }, (_, i) => `word${i}`).join(" ");
  const rec = read(
    page(
      '<meta name="robots" content="max-snippet:120"><meta name="googlebot" content="max-snippet: 30, max-image-preview:large">',
      `<main><p>${words(40)}</p><div data-nosnippet><div>${words(30)}</div>${words(30)}</div><p data-nosnippet>x</p></main><footer><img data-nosnippet src="/a.png"></footer>`,
    ),
  );
  assert.equal(rec.maxSnippet, 30);
  assert.equal(Math.round(rec.nosnippetShare * 101), 60, "60 of the main text's 101 words, the nested div's included");
  assert.deepEqual(rec.nosnippetOn, ["p", "img"]);
  const wrapped = read(page("", `<div data-nosnippet><main><p>${words(50)}</p></main></div>`));
  assert.equal(wrapped.nosnippetShare, 1, "a div around <main> hides all of it");
  const plain = read(page('<meta name="robots" content="max-snippet:-1, max-snippet:many">', `<p>${words(5)}</p>`));
  assert.deepEqual([plain.maxSnippet, plain.nosnippetShare, plain.nosnippetOn], [null, 0, []]);
});

test("unavailable_after is read in RFC 822, RFC 850 and ISO 8601 dates, commas and all; the earliest of Google's counts", () => {
  const rec = read(
    page(
      '<meta name="robots" content="unavailable_after: Wednesday, 03-Nov-21 15:00:00 GMT, nofollow"><meta name="googlebot" content="unavailable_after: 2026-01-01">',
    ),
    undefined,
    { "x-robots-tag": "otherbot: unavailable_after: Mon, 01 Jan 2001 00:00:00 GMT" },
  );
  assert.equal(rec.unavailableAfter, "wednesday, 03-nov-21 15:00:00 gmt");
  assert.ok(rec.nofollow, "the rule after the date is still read");
  assert.equal(read(page('<meta name="robots" content="unavailable_after: soon">')).unavailableAfter, null);
  assert.equal(
    read(page(""), undefined, { "x-robots-tag": "googlebot: unavailable_after: 25 Jun 2010 15:00:00 PST" })
      .unavailableAfter,
    "25 jun 2010 15:00:00 pst",
  );
});

// rel=canonical counts only in the head, the Link header works too, both at once is error prone, and absolute URLs are
// recommended. https://developers.google.com/search/docs/crawling-indexing/consolidate-duplicate-urls
test("canonicals: from the head as Google reads it and the HTTP Link header; one only in the body counts as missing", () => {
  const abs = '<link rel="canonical" href="https://site.example/pricing/">',
    at = "https://site.example/pricing/";
  const canon = (head, body = "", link) => {
    const r = read(page(head, body), at, link ? { link } : {});
    return [
      r.canonicals,
      r.pageChecks.relCanon,
      readLight(page(head, body), at, new Headers(link ? { link } : {})).canonical,
    ];
  };
  assert.deepEqual(canon("<title>x</title>", abs), [[], null, null], "a canonical in the body doesn't count");
  assert.deepEqual(
    canon(`<title>x</title><img src="/pixel.gif">${abs}`),
    [[], null, null],
    "nor one after the head ended at an <img>",
  );
  assert.deepEqual(
    canon("<title>x</title>", "", `<${at}>; rel="canonical"`),
    [[at], null, at],
    "the Link header's counts",
  );
  assert.deepEqual(
    canon(abs, "", "</pricing/>; rel=canonical"),
    [[at], "/pricing/", at],
    "the same URL twice is one canonical; the header's is relative",
  );
  assert.deepEqual(
    canon(
      abs,
      "",
      '<https://site.example/prices/>; rel="canonical", <https://site.example/de/>; rel="alternate"; hreflang="de"',
    )[0],
    [at, "https://site.example/prices/"],
    "a header naming another URL is a second canonical, so canonical-multiple reports the conflict",
  );
  assert.deepEqual(
    canon('<link rel="canonical" href="/pricing/">'),
    [["/pricing/"], "/pricing/", at],
    "a relative canonical is noted",
  );
  assert.deepEqual(
    canon('<link rel="canonical" href="//site.example/pricing/">')[1],
    "//site.example/pricing/",
    "no scheme is relative too",
  );
  assert.deepEqual(canon(abs), [[at], null, at]);
});

test("a crawl: canonical-relative and canonical-multiple from the Link header, canonical-missing for one only in the body", async () => {
  const dir = tmp(),
    out = join(tmp(), "crawl.json"),
    O = "https://site.example";
  const words =
    "Our engineers fix leaks, radiators and hot water faults across the city every day of the week. ".repeat(6);
  const html = (title, head = "", body = "") =>
    `<!doctype html><html lang="en"><head><meta charset="utf-8"><title>${title} at Leeds Heating Company</title><meta name="description" content="${title}: fixed prices from Leeds Heating Company, agreed before the work starts.">${head}</head><body><main><h1>${title}</h1><p>${words}</p>${body}<a href="/">Home</a> <a href="/rel/">Relative</a> <a href="/hdr/">Header</a> <a href="/both/">Both</a> <a href="/body/">Body</a></main></body></html>`;
  const pages = {
    "": html("Home", `<link rel="canonical" href="${O}/">`),
    rel: html("Relative", '<link rel="canonical" href="/rel/">'),
    hdr: html("Header"),
    both: html("Both", `<link rel="canonical" href="${O}/both/">`),
    body: html("Body", "", `<link rel="canonical" href="${O}/body/">`),
  };
  for (const [p, h] of Object.entries(pages)) {
    mkdirSync(join(dir, p), { recursive: true });
    writeFileSync(join(dir, p, "index.html"), h);
  }
  writeFileSync(join(dir, "robots.txt"), "User-agent: *\nAllow: /\n");
  const site = await serve(dir, {
    headers: {
      "/hdr/": { Link: `<${O}/hdr/>; rel="canonical"` },
      "/both/": { Link: `<${O}/other/>; rel="canonical"` },
    },
  });
  try {
    await node([join(SCRIPTS, "seo-crawl.mjs"), "--url", site.url, "--site-origin", O, "--out", out]);
  } finally {
    await site.close();
  }
  const r = JSON.parse(readFileSync(out, "utf8")),
    on = check =>
      (r.findings.find(f => f.check === check)?.evidence || []).map(e => [new URL(e.url).pathname, e.detail ?? null]);
  assert.deepEqual(on("canonical-relative"), [["/rel/", "/rel/"]]);
  assert.deepEqual(on("canonical-multiple"), [["/both/", `${O}/both/ | ${O}/other/`]]);
  assert.deepEqual(
    on("canonical-missing").map(([p]) => p),
    ["/body/"],
    "the header's canonical counts; the body's doesn't",
  );
  assert.equal(r.findings.find(f => f.check === "canonical-relative").rule, "URL-04");
});

// A JSON-LD @id is an IRI, so a relative one ("#organization") names a node of the page it's on.
test("identityDrift: a relative @id resolves against the page URL", () => {
  const o = (id, name) => ({ id, name }),
    at = (url, id) => ({ url, org: [o(id, "Acme")], site: [] });
  assert.deepEqual(
    [
      ...identityDrift([
        at("https://s/", "https://s/#org"),
        at("https://s/a/", "https://s/#org"),
        at("https://s/b/", "#org"),
      ]),
    ],
    [["https://s/b/", "Organization @id https://s/b/#org, where other pages use https://s/#org"]],
    "#org on /b/ is another node",
  );
  assert.deepEqual(
    [
      ...identityDrift([
        at("https://s/", "#org"),
        at("https://s/a/", "https://s/#org"),
        at("https://s/c/", "https://s/#org"),
      ]),
    ],
    [],
    "#org on the home page is https://s/#org",
  );
  assert.deepEqual(
    [...identityDrift([at("https://s/", "#org"), at("https://s/a/", "#org"), at("https://s/b/", "#org")])],
    [],
    "every page its own node: no @id most pages share, nothing to compare",
  );
});
